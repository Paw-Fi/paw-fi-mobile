import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/app_version/data/models/app_version_config.dart';
import 'package:moneko/features/app_version/data/services/version_service.dart';
import 'package:moneko/features/app_version/presentation/providers/version_provider.dart';
import 'package:moneko/features/app_version/presentation/widgets/version_check_wrapper.dart';

class _CountingVersionService extends VersionService {
  int checks = 0;

  @override
  Future<bool> isUpdateRequired() async {
    checks++;
    return false;
  }

  @override
  Future<AppVersionConfig?> getVersionConfig() async => null;
}

void main() {
  testWidgets('the required version is asked for again on every resume', (
    tester,
  ) async {
    final service = _CountingVersionService();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [versionServiceProvider.overrideWithValue(service)],
        child: const MaterialApp(
          home: VersionCheckWrapper(child: SizedBox.shrink()),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 3));
    expect(service.checks, 1);

    for (var resumes = 2; resumes <= 3; resumes++) {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump();
      expect(service.checks, resumes);
    }
  });
}
