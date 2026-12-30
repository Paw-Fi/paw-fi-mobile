import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
// Test-only fake uses image_picker's existing transitive platform interface.
// ignore: depend_on_referenced_packages
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/network/ai_analysis_wake.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/widgets/ai_input_target.dart';
import 'package:moneko/features/home/presentation/widgets/home_ai_fab.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/privacy/data/ai_processing_consent_repository.dart';
import 'package:moneko/features/privacy/presentation/ai_processing_consent_dialog.dart';
import 'package:moneko/features/privacy/presentation/ai_processing_consent_provider.dart';
import 'package:moneko/l10n/app_localizations_en.dart';

import '../../helpers/fake_ai_consent.dart';
import 'ai_processing_consent_test.dart' show TestConsentAuth;

class _PendingImagePicker extends ImagePickerPlatform {
  late Completer<XFile?> result;
  int calls = 0;

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) {
    expect(source, ImageSource.gallery);
    calls++;
    result = Completer<XFile?>();
    return result.future;
  }
}

class _CountingWake extends AiAnalysisWake {
  int calls = 0;

  @override
  Future<void> wake() async => calls++;
}

void main() {
  late ImagePickerPlatform originalPicker;
  late _PendingImagePicker picker;
  setUp(() {
    originalPicker = ImagePickerPlatform.instance;
    ImagePickerPlatform.instance = picker = _PendingImagePicker();
  });
  tearDown(() {
    if (picker.calls > 0 && !picker.result.isCompleted) {
      picker.result.complete(null);
    }
    ImagePickerPlatform.instance = originalPicker;
  });

  for (final actorChanged in [true, false]) {
    testWidgets(
      actorChanged
          ? 'pending gallery result cannot process after actor A changes to B'
          : 'pending gallery result asks again after AI was turned off '
                'elsewhere, and is not processed without a yes',
      (tester) async {
        var databaseReads = 0;
        var processingReads = 0;
        var completed = false;
        final repository = FakeAiConsent(true);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authProvider.overrideWith(TestConsentAuth.new),
              aiProcessingConsentRepositoryProvider.overrideWithValue(
                repository,
              ),
              localDatabaseProvider.overrideWith((ref) async {
                databaseReads++;
                throw StateError('AI capture must not access SQLite');
              }),
              appUserContactProvider.overrideWith((ref) {
                processingReads++;
                return null;
              }),
            ],
            child: MaterialApp(
              home: Consumer(
                builder: (context, ref, _) {
                  return Scaffold(
                    body: TextButton(
                      onPressed: () async {
                        await handleAiLibraryCapture(
                          context,
                          ref,
                          inputTarget: const AiInputTarget(
                            accountType: ActiveWalletType.personal,
                            householdId: null,
                            isPortfolio: false,
                            accountId: null,
                            accountCurrency: 'USD',
                          ),
                        );
                        completed = true;
                      },
                      child: const Text('Select gallery'),
                    ),
                  );
                },
              ),
            ),
          ),
        );
        await tester.tap(find.text('Select gallery'));
        await tester.pumpAndSettle();
        expect(picker.calls, 1);
        expect(completed, isFalse);
        final container = ProviderScope.containerOf(
          tester.element(find.text('Select gallery')),
        );
        expect(container.read(aiProcessingConsentProvider).mayProcess, isTrue);
        if (actorChanged) {
          (container.read(authProvider.notifier) as TestConsentAuth).setUser(
            'B',
          );
        } else {
          // Another device turns AI off, which this one learns meanwhile.
          repository.decide(false);
        }
        await tester.pumpAndSettle();
        await container.read(aiProcessingConsentProvider.notifier).refresh();
        await tester.pumpAndSettle();
        expect(
          container.read(aiProcessingConsentProvider).mayProcess,
          actorChanged,
        );
        picker.result.complete(XFile('/unused-receipt.jpg'));
        await tester.pumpAndSettle();
        if (!actorChanged) {
          expect(completed, isFalse);
          expect(find.byType(AiProcessingConsentDialog), findsOneWidget);
          await tester.ensureVisible(find.text('Not now'));
          await tester.tap(find.text('Not now'));
          await tester.pumpAndSettle();
        }
        expect(completed, isTrue);
        expect(processingReads, 0);
        expect(databaseReads, 0);
        expect(find.text(AppLocalizationsEn().analyzingReceipt), findsNothing);
        expect(find.byType(AiProcessingConsentDialog), findsNothing);
        expect(repository.saves, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('duplicate gallery handlers approve once and launch one picker', (
    tester,
  ) async {
    final repository = FakeAiConsent();
    final actions = <Future<void>>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(TestConsentAuth.new),
          aiProcessingConsentRepositoryProvider.overrideWithValue(repository),
        ],
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) {
              return Scaffold(
                body: TextButton(
                  onPressed: () {
                    actions.add(handleAiLibraryCapture(context, ref));
                    actions.add(handleAiLibraryCapture(context, ref));
                  },
                  child: const Text('Select gallery twice'),
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.tap(find.text('Select gallery twice'));
    await tester.pumpAndSettle();
    expect(find.byType(AiProcessingConsentDialog), findsOneWidget);
    expect(picker.calls, 0);
    expect(repository.saves, isEmpty);
    await tester.ensureVisible(find.text('Allow AI processing'));
    await tester.tap(find.text('Allow AI processing'));
    await tester.pumpAndSettle();
    expect(find.byType(AiProcessingConsentDialog), findsNothing);
    expect(repository.saves, [true]);
    expect(picker.calls, 1);
    picker.result.complete(null);
    await tester.pumpAndSettle();
    await Future.wait(actions);
    expect(tester.takeException(), isNull);
  });

  testWidgets('files shared while something else asks about AI are asked about '
      'one after the other when the answer is no', (tester) async {
    final repository = FakeAiConsent();
    var finished = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(TestConsentAuth.new),
          aiProcessingConsentRepositoryProvider.overrideWithValue(repository),
        ],
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: Column(
                children: [
                  TextButton(
                    onPressed: () => askAboutAiProcessing(context, ref),
                    child: const Text('Ask'),
                  ),
                  TextButton(
                    onPressed: () async {
                      await handleSharedAiInputFiles(
                        context,
                        ref,
                        files: const [AiSharedInputFile(path: '/not-read')],
                      );
                      finished++;
                    },
                    child: const Text('Share'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final share = tester.widget<TextButton>(
      find.widgetWithText(TextButton, 'Share'),
    );
    await tester.tap(find.text('Ask'));
    await tester.pumpAndSettle();
    final dialog = find.byType(AiProcessingConsentDialog);
    expect(dialog, findsOneWidget);
    share.onPressed!();
    share.onPressed!();
    await tester.pumpAndSettle();
    expect(dialog, findsOneWidget);
    expect(finished, 0);

    final deny = find.text(AppLocalizationsEn().aiConsentDeny);
    await tester.ensureVisible(deny);
    await tester.tap(deny);
    await tester.pumpAndSettle();
    expect(repository.saves, [false]);
    for (final done in [1, 2]) {
      expect(dialog, findsOneWidget);
      await tester.ensureVisible(find.text('Not now'));
      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();
      expect(finished, done);
    }
    expect(dialog, findsNothing);
    expect(tester.takeException(), isNull);
  });

  test(
    'automatic rating entry points contain no review request or scheduling',
    () {
      for (final path in [
        'lib/features/onboarding/presentation/pages/onboarding_post_auth_flow_page.dart',
        'lib/features/home/presentation/widgets/home_ai_fab.dart',
      ]) {
        final source = File(path).readAsStringSync();
        expect(source, isNot(contains('requestReview')));
        expect(source, isNot(contains('in_app_review')));
        expect(source, isNot(contains('review_prompt')));
      }
      for (final path in [
        'lib/features/profile/presentation/pages/settings_page.dart',
        'lib/features/insights/presentation/pages/browse_page.dart',
      ]) {
        expect(File(path).readAsStringSync(), contains('requestReview'));
      }
    },
  );

  final methods = <String, Future<void> Function(BuildContext, WidgetRef)>{
    'Text / audio': (context, ref) => handleAiFreeFormText(context, ref),
    'Camera': (context, ref) => handleAiCameraCapture(context, ref),
    'Gallery': (context, ref) => handleAiLibraryCapture(context, ref),
    'File': (context, ref) => handleAiFileUpload(context, ref),
    'Files selector': (context, ref) => handleAiFileOrGallery(context, ref),
  };
  for (final entry in methods.entries) {
    testWidgets('${entry.key} asks before input and decline cancels', (
      tester,
    ) async {
      final repository = FakeAiConsent();
      final wake = _CountingWake();
      var completed = false;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith(TestConsentAuth.new),
            aiProcessingConsentRepositoryProvider.overrideWithValue(repository),
            aiAnalysisWakeProvider.overrideWithValue(wake),
          ],
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) {
                return Scaffold(
                  body: TextButton(
                    onPressed: () async {
                      await entry.value(context, ref);
                      completed = true;
                    },
                    child: const Text('Select method'),
                  ),
                );
              },
            ),
          ),
        ),
      );
      expect(find.byType(AiProcessingConsentDialog), findsNothing);
      await tester.tap(find.text('Select method'));
      await tester.pumpAndSettle();
      expect(find.byType(AiProcessingConsentDialog), findsOneWidget);
      expect(completed, isFalse);
      await tester.ensureVisible(find.text('Not now'));
      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();
      expect(completed, isTrue);
      expect(repository.saves, isEmpty);
      expect(wake.calls, 0);
      expect(tester.takeException(), isNull);
    });
  }

  for (final preview in [false, true]) {
    testWidgets(
      preview
          ? 'the guest preview never wakes the analysis'
          : 'the analysis wakes up while the photo is still being chosen',
      (tester) async {
        final repository = FakeAiConsent(true);
        final wake = _CountingWake();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authProvider.overrideWith(TestConsentAuth.new),
              aiProcessingConsentRepositoryProvider.overrideWithValue(
                repository,
              ),
              aiAnalysisWakeProvider.overrideWithValue(wake),
              previewModeProvider.overrideWith(
                (ref) => PreviewModeNotifier(initiallyActive: preview),
              ),
            ],
            child: MaterialApp(
              home: Consumer(
                builder: (context, ref, _) {
                  return Scaffold(
                    body: TextButton(
                      onPressed: () => handleAiLibraryCapture(context, ref),
                      child: const Text('Select gallery'),
                    ),
                  );
                },
              ),
            ),
          ),
        );
        expect(wake.calls, 0);
        await tester.tap(find.text('Select gallery'));
        await tester.pumpAndSettle();
        expect(picker.calls, 1);
        expect(wake.calls, preview ? 0 : 1);
        picker.result.complete(null);
        await tester.pumpAndSettle();
      },
    );
  }

  testWidgets(
    'accepting Files selection continues to its original source selector',
    (tester) async {
      final repository = FakeAiConsent();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith(TestConsentAuth.new),
            aiProcessingConsentRepositoryProvider.overrideWithValue(repository),
          ],
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) {
                return Scaffold(
                  body: TextButton(
                    onPressed: () => handleAiFileOrGallery(context, ref),
                    child: const Text('Select files'),
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.tap(find.text('Select files'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Allow AI processing'));
      await tester.tap(find.text('Allow AI processing'));
      await tester.pumpAndSettle();
      expect(find.byType(AiProcessingConsentDialog), findsNothing);
      expect(find.text('Gallery'), findsOneWidget);
      expect(repository.saves, [true]);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    },
  );
}
