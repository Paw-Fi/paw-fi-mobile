import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// The iPhone app ships with a share extension and a widget. Each target that
// writes its version into the Xcode project must carry the app's version and
// build number (pubspec.yaml); the App Store flags a bundle whose parts
// disagree, and a part left on an old build number is easy to miss.

({String name, String build}) _pubspecVersion() {
  final line = File(
    'pubspec.yaml',
  ).readAsLinesSync().firstWhere((line) => line.startsWith('version:'));
  final value = line
      .substring('version:'.length)
      .trim()
      .replaceAll('"', '')
      .replaceAll("'", '');
  final parts = value.split('+');
  return (name: parts.first, build: parts.last);
}

/// Every value the Xcode project assigns to [setting] as a literal. Targets
/// that take the value from Flutter's own build settings are left out.
Set<String> _literalSettings(String setting) {
  final values = <String>{};
  for (final raw in File(
    'ios/Runner.xcodeproj/project.pbxproj',
  ).readAsLinesSync()) {
    final line = raw.trim();
    if (!line.startsWith('$setting = ') || !line.endsWith(';')) continue;
    final value = line
        .substring('$setting = '.length, line.length - 1)
        .replaceAll('"', '');
    if (value.startsWith(r'$(')) continue;
    values.add(value);
  }
  return values;
}

void main() {
  test('every iPhone target carries the version and build of pubspec.yaml', () {
    final version = _pubspecVersion();
    // The unit-test target is never shipped and keeps Xcode's defaults.
    expect(_literalSettings('FLUTTER_BUILD_NAME'), {
      version.name,
    }, reason: 'share extension and widget');
    expect(_literalSettings('FLUTTER_BUILD_NUMBER'), {version.build});
    expect(_literalSettings('MARKETING_VERSION')..remove('1.0'), {
      version.name,
    });
    expect(_literalSettings('CURRENT_PROJECT_VERSION')..remove('1'), {
      version.build,
    });
  });

  test('this release is 6.0.5 with a build number above 286', () {
    final version = _pubspecVersion();
    expect(version.name, '6.0.5');
    expect(int.parse(version.build), greaterThan(286));
  });
}
