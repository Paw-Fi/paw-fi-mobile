"""Build a signed iOS release, or resume export/symbol upload from an archive."""

import argparse
from datetime import datetime
import fcntl
import hashlib
import os
from pathlib import Path
import plistlib
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from uuid import UUID
import zipfile


ROOT = Path(__file__).resolve().parent
OUTPUT = ROOT / "build/ios"
CHECKOUT = hashlib.sha256(os.fsencode(ROOT)).hexdigest()[:12]
LOG_ROOT = Path.home() / "Library/Logs/Moneko" / CHECKOUT
EXTENSIONS = ("MonekoWidgetExtension", "MonekoShareExtension")
VENDOR_SYMBOLS = {"LinkKit.framework": "Plaid"}
BUNDLE_ID = "com.moneko.mobile"
TRANSIENT = (
    "timed out",
    "timeout",
    "connection reset",
    "connection was lost",
    "could not resolve host",
    "network connection",
    "not connected to the internet",
    "temporarily unavailable",
    "http 429",
    "http 502",
    "http 503",
    "http 504",
)


class ReleaseError(Exception):
    def __init__(self, message, code=1):
        super().__init__(message)
        self.code = code


def release_version(source):
    lines = [
        line.partition(":")[2].partition("#")[0].strip()
        for line in source.splitlines()
        if line.startswith("version:")
    ]
    if len(lines) == 1:
        value = lines[0]
        if value and value[0] in "'\"" and value[-1] == value[0]:
            value = value[1:-1]
        name, _, number = value.partition("+")
        parts = name.split(".")
        if len(parts) == 3 and all(
            p.isascii() and p.isdecimal() for p in [*parts, number]
        ):
            if int(number) > 0:
                return name, number
    raise ReleaseError(
        "Expected exactly one pubspec.yaml version: x.y.z+build (positive build)."
    )


def stop_owned_group(process):
    # Keep the group leader unreaped until escalation so its PID cannot be reused.
    try:
        os.killpg(process.pid, signal.SIGTERM)
        time.sleep(2)
        os.killpg(process.pid, signal.SIGKILL)
    except ProcessLookupError:
        pass
    except PermissionError:
        # Darwin may return EPERM when the only group member is a zombie.
        process.wait(timeout=2)
    process.wait()


def run(logs, stage, command, *, timeout, cwd=ROOT, lock_fd=None):
    path = logs / f"{stage}.log"
    print(f"[{stage}] started (limit {timeout}s); log: {path}", flush=True)
    started = time.monotonic()
    with path.open("w") as log:
        log.write(f"$ {shlex.join(map(str, command))}\n")
        log.flush()
        process = subprocess.Popen(
            command,
            cwd=cwd,
            stdin=subprocess.DEVNULL,
            stdout=log,
            stderr=subprocess.STDOUT,
            start_new_session=True,
            pass_fds=(lock_fd,) if lock_fd is not None else (),
        )
        try:
            while True:
                remaining = timeout - (time.monotonic() - started)
                try:
                    status = process.wait(timeout=max(0, min(30, remaining)))
                    break
                except subprocess.TimeoutExpired:
                    if time.monotonic() - started >= timeout:
                        stop_owned_group(process)
                        print(f"[{stage}] timed out; inspect {path}", flush=True)
                        status = 124
                        break
                    print(
                        f"[{stage}] still running ({int(time.monotonic() - started)}s)",
                        flush=True,
                    )
        except BaseException:
            stop_owned_group(process)
            raise
        status = 128 - status if status < 0 else status
        log.write(f"\n[{stage}] exit {status}\n")
    print(f"[{stage}] exit {status} ({time.monotonic() - started:.1f}s)", flush=True)
    return status


def step(logs, stage, command, *, timeout, attempts=1, **kwargs):
    for attempt in range(1, attempts + 1):
        label = f"{stage}-{attempt}" if attempts > 1 else stage
        status = run(logs, label, command, timeout=timeout, **kwargs)
        if status == 0:
            return
        path = logs / f"{label}.log"
        with path.open("rb") as log:
            log.seek(max(0, path.stat().st_size - 32768))
            excerpt = log.read().decode(errors="replace")
        if attempt == attempts or not (
            status == 124 or any(t in excerpt.lower() for t in TRANSIENT)
        ):
            print("\n".join(excerpt.splitlines()[-12:]), file=sys.stderr)
            raise ReleaseError(f"{stage} failed (exit {status}); see {path}", status)
        delay = 5 * 2 ** (attempt - 1)
        print(f"[{stage}] transient failure; retrying in {delay}s", flush=True)
        time.sleep(delay)


def read_plist(path):
    with path.open("rb") as stream:
        return plistlib.load(stream)


def version(info):
    return info["CFBundleShortVersionString"], info["CFBundleVersion"]


def app_path(archive):
    if archive.suffix != ".xcarchive" or not (archive / "Info.plist").is_file():
        raise ReleaseError(f"Not a completed Xcode archive: {archive}")
    return archive / "Products/Applications/Runner.app"


def verify_versions(read_info, expected):
    paths = ("Info.plist", *(f"PlugIns/{name}.appex/Info.plist" for name in EXTENSIONS))
    for path in paths:
        info = read_info(path)
        if path == "Info.plist" and info["CFBundleIdentifier"] != BUNDLE_ID:
            raise ReleaseError(f"Expected the Moneko bundle ({BUNDLE_ID}).")
        if version(info) != expected:
            raise ReleaseError(f"{path}: expected {expected}, found {version(info)}")
        print(f"{info['CFBundleIdentifier']}: {expected[0]} ({expected[1]})")


def uuids(binary):
    output = subprocess.check_output(
        ["xcrun", "dwarfdump", "--uuid", binary], text=True, timeout=30
    )
    return {
        (fields[2].strip("()"), str(UUID(fields[1])))
        for line in output.splitlines()
        if (fields := line.split()) and fields[0] == "UUID:"
    }


def require_uuid_coverage(name, binary_ids, dsym_ids):
    if not binary_ids or not binary_ids <= dsym_ids:
        raise ReleaseError(
            f"Missing matching dSYM for {name}: {sorted(binary_ids - dsym_ids)}"
        )


def verify_symbols(archive):
    app = app_path(archive)
    symbols = set().union(
        *(
            uuids(p)
            for p in (archive / "dSYMs").glob("*.dSYM/Contents/Resources/DWARF/*")
            if p.is_file()
        )
    )
    bundles = [
        app,
        *(app / "PlugIns" / f"{name}.appex" for name in EXTENSIONS),
        *sorted((app / "Frameworks").glob("*.framework")),
    ]
    if not (app / "Frameworks/App.framework").is_dir():
        raise ReleaseError("Flutter application framework is not embedded.")
    for bundle in bundles:
        executable = bundle / read_plist(bundle / "Info.plist")["CFBundleExecutable"]
        binary_ids = uuids(executable)
        if bundle.name in VENDOR_SYMBOLS and binary_ids and not binary_ids <= symbols:
            print(
                f"Warning: {VENDOR_SYMBOLS[bundle.name]} did not supply matching symbols for "
                f"{bundle.name}: {sorted(binary_ids - symbols)}",
                file=sys.stderr,
            )
            continue
        require_uuid_coverage(bundle.name, binary_ids, symbols)
        print(f"dSYM verified: {bundle.name} {sorted(binary_ids)}")


def prepare(logs, expected, clean, lock_fd):
    flutter = shutil.which("flutter")
    pod = shutil.which("pod") or "/opt/homebrew/bin/pod"
    if not flutter or not os.access(pod, os.X_OK):
        raise ReleaseError("Flutter and CocoaPods must be installed and on PATH.")
    flutter = Path(flutter).resolve()
    os.environ["PATH"] = str(Path(pod).parent) + os.pathsep + os.environ["PATH"]
    if clean:
        step(logs, "clean", [flutter, "clean"], timeout=180, lock_fd=lock_fd)
    step(logs, "flutter-version", [flutter, "--version"], timeout=60, lock_fd=lock_fd)
    step(
        logs,
        "pub-get",
        [flutter, "pub", "get", "--enforce-lockfile"],
        timeout=300,
        attempts=2,
        lock_fd=lock_fd,
    )
    step(
        logs,
        "flutter-config",
        [
            flutter,
            "build",
            "ios",
            "--release",
            "--config-only",
            "--no-codesign",
            "--no-pub",
            f"--build-name={expected[0]}",
            f"--build-number={expected[1]}",
            "--dart-define=ENV=prod",
        ],
        timeout=600,
        lock_fd=lock_fd,
    )
    settings = dict(
        line.split("=", 1)
        for line in (ROOT / "ios/Flutter/Generated.xcconfig").read_text().splitlines()
        if "=" in line
    )
    if (
        settings.get("FLUTTER_BUILD_NAME"),
        settings.get("FLUTTER_BUILD_NUMBER"),
    ) != expected:
        raise ReleaseError("Generated Flutter version does not match pubspec.yaml.")
    if Path(settings["FLUTTER_ROOT"]).resolve() != flutter.parent.parent:
        raise ReleaseError("Generated Xcode settings point to a different Flutter SDK.")
    step(
        logs,
        "pod-install",
        [pod, "install", "--deployment"],
        cwd=ROOT / "ios",
        timeout=600,
        attempts=2,
        lock_fd=lock_fd,
    )
    return flutter


def export_ipa(logs, archive, expected, work, lock_fd):
    destination = work / "export"
    options = work / "ExportOptions.plist"
    options.write_bytes(
        plistlib.dumps(
            {
                "method": "app-store-connect",
                "destination": "export",
                "manageAppVersionAndBuildNumber": False,
            }
        )
    )
    step(
        logs,
        "export",
        [
            "xcodebuild",
            "-exportArchive",
            "-archivePath",
            archive,
            "-exportOptionsPlist",
            options,
            "-exportPath",
            destination,
            "-allowProvisioningUpdates",
        ],
        timeout=600,
        lock_fd=lock_fd,
    )
    ipas = list(destination.glob("*.ipa"))
    if len(ipas) != 1:
        raise ReleaseError(f"Expected exactly one exported IPA in {destination}")
    with zipfile.ZipFile(ipas[0]) as ipa:
        verify_versions(
            lambda path: plistlib.loads(ipa.read(f"Payload/Runner.app/{path}")),
            expected,
        )
    output = (
        archive.parent.parent / "ipa"
        if archive.parent == OUTPUT / "archive"
        else archive.parent
    )
    output.mkdir(parents=True, exist_ok=True)
    final = output / f"{archive.stem}.ipa"
    shutil.move(ipas[0], final)
    print(f"IPA verified: {final} (local export only)")
    return final


def upload_symbols(logs, archive, derived_data, lock_fd):
    app = app_path(archive)
    config = app / "GoogleService-Info.plist"
    firebase = read_plist(config)
    if firebase.get("BUNDLE_ID") != BUNDLE_ID or not firebase.get("GOOGLE_APP_ID"):
        raise ReleaseError(
            "The archived Firebase plist does not identify the Moneko iOS app."
        )
    pods = ROOT / "ios/Pods"
    manifest = pods / "Manifest.lock"
    uses_pods = (
        manifest.exists() and "\n  - FirebaseCrashlytics (" in manifest.read_text()
    )
    sdk = (
        pods / "FirebaseCrashlytics"
        if uses_pods
        else derived_data / "SourcePackages/checkouts/firebase-ios-sdk/Crashlytics"
    )
    uploader = sdk / "upload-symbols"
    if not os.access(uploader, os.X_OK):
        raise ReleaseError(
            f"Firebase SDK uploader not found at {uploader}; use --derived-data "
            "with the resolved Xcode DerivedData directory."
        )
    step(
        logs,
        "firebase-symbols",
        [uploader, "-gsp", config, "-p", "ios", "--debug", "--", archive / "dSYMs"],
        timeout=120,
        attempts=3,
        lock_fd=lock_fd,
    )
    print("Firebase dSYM uploader succeeded.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    actions = parser.add_mutually_exclusive_group()
    actions.add_argument("--upload-symbols", type=Path, metavar="ARCHIVE")
    actions.add_argument("--export", type=Path, metavar="ARCHIVE")
    parser.add_argument("--derived-data", type=Path, default=OUTPUT / "DerivedData")
    parser.add_argument(
        "--clean", action="store_true", help="Explicitly run flutter clean first"
    )
    parser.add_argument(
        "--ios-only", action="store_true", help="Skip Android APK and App Bundle"
    )
    parser.add_argument(
        "--android", action="store_true", help="Also build Android (default)"
    )
    parser.add_argument(
        "--no-open", action="store_true", help="Do not open the new archive in Xcode"
    )
    args = parser.parse_args()
    if (
        args.ios_only
        and args.android
        or args.clean
        and (args.upload_symbols or args.export)
    ):
        parser.error("Conflicting release options")

    os.umask(0o077)
    LOG_ROOT.mkdir(parents=True, exist_ok=True)
    with (LOG_ROOT / "release.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise ReleaseError(
                f"Another release command holds {LOG_ROOT / 'release.lock'}."
            ) from None
        with tempfile.TemporaryDirectory(prefix="ios-release-") as scratch:
            logs = Path(
                tempfile.mkdtemp(
                    prefix=datetime.now().strftime("%Y%m%d-%H%M%S-"), dir=LOG_ROOT
                )
            )
            execute(args, logs, Path(scratch), lock.fileno())


def execute(args, logs, work, lock_fd):
    archive_arg = args.upload_symbols or args.export
    derived_data = args.derived_data.resolve()
    if archive_arg:
        archive = archive_arg.resolve()
        expected = version(read_plist(app_path(archive) / "Info.plist"))
    else:
        expected = release_version((ROOT / "pubspec.yaml").read_text())
        print(f"Using pubspec.yaml version {expected[0]} ({expected[1]})")
        flutter = prepare(logs, expected, args.clean, lock_fd)
        stamp = datetime.now().strftime("%Y%m%d-%H%M%S-%f")
        archive = (
            OUTPUT / "archive" / f"Moneko-{expected[0]}-{expected[1]}-{stamp}.xcarchive"
        )
        archive.parent.mkdir(parents=True, exist_ok=True)
        step(
            logs,
            "archive",
            [
                "xcodebuild",
                "-workspace",
                "ios/Runner.xcworkspace",
                "-scheme",
                "Runner",
                "-configuration",
                "Release",
                "-destination",
                "generic/platform=iOS",
                "-derivedDataPath",
                derived_data,
                "-archivePath",
                archive,
                "-resultBundlePath",
                logs / "Archive.xcresult",
                "-allowProvisioningUpdates",
                f"FLUTTER_BUILD_NAME={expected[0]}",
                f"FLUTTER_BUILD_NUMBER={expected[1]}",
                f"MARKETING_VERSION={expected[0]}",
                f"CURRENT_PROJECT_VERSION={expected[1]}",
                "MONEKO_ARCHIVE_SYMBOL_UPLOAD=YES",
                "archive",
            ],
            timeout=1800,
            lock_fd=lock_fd,
        )
    app = app_path(archive)
    verify_versions(lambda path: read_plist(app / path), expected)
    print(f"Archive verified: {archive}")
    artifacts = {"Xcode archive": archive}
    pending = archive.with_suffix(".symbols-pending")
    if not args.export:
        pending.touch()
    if not args.upload_symbols:
        step(
            logs,
            "archive-signature",
            ["codesign", "--verify", "--deep", "--strict", app],
            timeout=60,
            lock_fd=lock_fd,
        )
        if not archive_arg and not args.no_open:
            try:
                opened = (
                    run(
                        logs,
                        "open-archive",
                        ["/usr/bin/open", "-a", "Xcode", archive],
                        timeout=15,
                        lock_fd=lock_fd,
                    )
                    == 0
                )
            except OSError:
                opened = False
            if not opened:
                print(
                    f"Warning: could not open Xcode; open the archive manually: {archive}",
                    file=sys.stderr,
                )
        try:
            artifacts["iOS IPA"] = export_ipa(logs, archive, expected, work, lock_fd)
        except (ReleaseError, OSError, KeyError, zipfile.BadZipFile, ValueError):
            print(
                f"Archive retained. Retry export: ./deploy_ios.sh --export {shlex.quote(str(archive))}",
                file=sys.stderr,
            )
            raise
    if args.export:
        return
    try:
        verify_symbols(archive)
        upload_symbols(logs, archive, derived_data, lock_fd)
    except (
        KeyError,
        OSError,
        ValueError,
        subprocess.SubprocessError,
        ReleaseError,
    ) as error:
        if isinstance(error, ReleaseError) and error.code in (129, 130, 143):
            raise
        retry = shlex.join(
            [
                "./deploy_ios.sh",
                "--upload-symbols",
                str(archive),
                "--derived-data",
                str(derived_data),
            ]
        )
        print(
            f"Firebase symbols pending: {error}\nRetry without rebuilding: {retry}",
            file=sys.stderr,
        )
        if args.upload_symbols:
            raise ReleaseError("Symbol upload not confirmed.", 3) from error
    else:
        pending.unlink()
    if not archive_arg and not args.ios_only:
        for artifact, label, relative_path in (
            ("apk", "Android APK", "flutter-apk/app-release.apk"),
            (
                "appbundle",
                "Android App Bundle (Google Play)",
                "bundle/release/app-release.aab",
            ),
        ):
            step(
                logs,
                f"android-{artifact}",
                [flutter, "build", artifact, "--release", "--dart-define=ENV=prod"],
                timeout=1800,
                lock_fd=lock_fd,
            )
            path = ROOT / "build/app/outputs" / relative_path
            if not path.is_file() or path.stat().st_size == 0:
                raise ReleaseError(
                    f"Android build did not produce the expected artifact: {path}"
                )
            artifacts[label] = path
            print(f"{label}: {path}")
    if not archive_arg:
        print(
            "\nRelease artifacts (local only; not uploaded to App Store Connect or Google Play):"
        )
        for label, path in artifacts.items():
            print(f"  {label}: {path}")
        print(f"Logs: {logs}")
    if pending.exists():
        raise ReleaseError("iOS artifacts are available; symbol upload is pending.", 3)


def interrupt(signum, _frame):
    raise ReleaseError("Release interrupted; see the last stage log.", 128 + signum)


if __name__ == "__main__":
    for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
        signal.signal(sig, interrupt)
    try:
        main()
    except (
        KeyError,
        OSError,
        ValueError,
        subprocess.SubprocessError,
        ReleaseError,
    ) as error:
        print(f"Error: {error}", file=sys.stderr)
        sys.exit(error.code if isinstance(error, ReleaseError) else 1)
