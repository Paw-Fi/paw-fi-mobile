from contextlib import redirect_stdout
from io import StringIO
import plistlib
from pathlib import Path
import subprocess
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import ios_release as release


class ReleaseTests(unittest.TestCase):
    def test_release_hands_off_verified_archive_and_lists_local_artifacts(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "pubspec.yaml").write_text("version: 5.0.9+276\n")
            aab = root / "build/app/outputs/bundle/release/app-release.aab"
            ipa = root / "release.ipa"
            aab.parent.mkdir(parents=True, exist_ok=True)
            aab.write_bytes(b"artifact")
            args = SimpleNamespace(
                upload_symbols=None,
                export=None,
                derived_data=root,
                clean=False,
                ios_only=False,
                no_open=False,
            )
            stdout = StringIO()
            with (
                patch.object(release, "ROOT", root),
                patch.object(release, "OUTPUT", root / "build/ios"),
                patch.object(release, "prepare", return_value="flutter"),
                patch.object(release, "step") as step,
                patch.object(release, "run", return_value=0) as run,
                patch.object(release, "app_path", return_value=root / "Runner.app"),
                patch.object(release, "verify_versions"),
                patch.object(release, "export_ipa", return_value=ipa),
                patch.object(release, "verify_symbols"),
                patch.object(release, "upload_symbols"),
                redirect_stdout(stdout),
            ):
                release.execute(args, root, root, 1)
            archive_command = step.call_args_list[0].args[2]
            archive = archive_command[archive_command.index("-archivePath") + 1]
            self.assertEqual(
                run.call_args.args[2], ["/usr/bin/open", "-a", "Xcode", archive]
            )
            summary = stdout.getvalue().split("Release artifacts", 1)[1]
            for artifact in (archive, ipa, aab):
                self.assertIn(str(artifact), summary)
            android_commands = [
                call.args[2]
                for call in step.call_args_list
                if call.args[1].startswith("android-")
            ]
            self.assertEqual(
                android_commands,
                [
                    [
                        "flutter",
                        "build",
                        "appbundle",
                        "--release",
                        "--dart-define=ENV=prod",
                    ]
                ],
            )
            self.assertNotIn("Android APK", summary)
            self.assertIn("not uploaded", summary)

    def test_project_has_single_last_crashlytics_phase(self):
        project = release.ROOT / "ios/Runner.xcodeproj/project.pbxproj"
        objects = plistlib.loads(
            subprocess.check_output(["plutil", "-convert", "xml1", "-o", "-", project])
        )["objects"]
        runner = next(o for o in objects.values() if o.get("productName") == "Runner")
        phases = [objects[key] for key in runner["buildPhases"]]
        crashlytics = [p for p in phases if "Crashlytics" in p.get("shellScript", "")]
        self.assertEqual(crashlytics, [phases[-1]])
        self.assertEqual(len(crashlytics[0]["inputPaths"]), 5)
        self.assertIn(
            "SourcePackages/checkouts/firebase-ios-sdk", crashlytics[0]["shellScript"]
        )

    def test_version_requires_a_build_number(self):
        self.assertEqual(
            release.release_version('version: "5.0.8+275" # shipping'), ("5.0.8", "275")
        )
        with self.assertRaises(release.ReleaseError):
            release.release_version("version: 5.0.8")

    def test_timeout_and_exit_code(self):
        with tempfile.TemporaryDirectory() as directory:
            logs = Path(directory)
            self.assertEqual(
                release.run(
                    logs,
                    "slow",
                    [sys.executable, "-c", "import time; time.sleep(60)"],
                    timeout=0.1,
                ),
                124,
            )
            self.assertEqual(
                release.run(
                    logs,
                    "failed",
                    [sys.executable, "-c", "raise SystemExit(7)"],
                    timeout=5,
                ),
                7,
            )
            self.assertTrue((logs / "slow.log").is_file())

    def test_symbol_coverage_checks_all_slices(self):
        with self.assertRaises(release.ReleaseError):
            release.require_uuid_coverage(
                "Runner", {("arm64", "one"), ("arm64e", "two")}, {("arm64", "one")}
            )
        with self.assertRaises(release.ReleaseError):
            release.require_uuid_coverage("Runner", set(), set())
        release.require_uuid_coverage("Runner", {("arm64", "one")}, {("arm64", "one")})

    def test_release_stage_retries_only_transient_errors(self):
        with tempfile.TemporaryDirectory() as directory:
            logs = Path(directory)
            with patch.object(release, "time", wraps=release.time) as clock:
                sleep = clock.sleep
                sleep.side_effect = lambda _: None
                with self.assertRaises(release.ReleaseError):
                    release.step(
                        logs,
                        "offline",
                        [
                            sys.executable,
                            "-c",
                            'print("connection reset"); raise SystemExit(4)',
                        ],
                        timeout=5,
                        attempts=3,
                    )
                self.assertEqual(
                    [call.args for call in sleep.call_args_list], [(5,), (10,)]
                )
                sleep.reset_mock()
                with self.assertRaises(release.ReleaseError):
                    release.step(
                        logs,
                        "invalid",
                        [
                            sys.executable,
                            "-c",
                            'print("invalid configuration"); raise SystemExit(2)',
                        ],
                        timeout=5,
                        attempts=3,
                    )
                sleep.assert_not_called()

    def test_wrong_extension_version_fails(self):
        def metadata(path):
            return {
                "CFBundleIdentifier": release.BUNDLE_ID,
                "CFBundleShortVersionString": "5.0.9",
                "CFBundleVersion": "275" if "ShareExtension" in path else "276",
            }

        with self.assertRaisesRegex(release.ReleaseError, "MonekoShareExtension"):
            release.verify_versions(metadata, ("5.0.9", "276"))


if __name__ == "__main__":
    unittest.main()
