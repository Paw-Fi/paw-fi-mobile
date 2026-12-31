import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/sync/transaction_write_refusal.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/l10n/app_localizations.dart';

class _Owner extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'owner@example.test');
}

class _Listener extends ConsumerWidget {
  const _Listener();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    listenForAppMutationErrors(context, ref);
    return const SizedBox.expand();
  }
}

void main() {
  for (final (code, expected, feature) in [
    (settledExpenseLockedCode, 'recorded settlement', 'transaction'),
    (spaceRoleRequiredCode, 'Space admin', 'transaction'),
    (recurringHasHistoryCode, 'Stop it instead', 'transaction'),
    (
      recurringSpaceRoleRequiredCode,
      'added this recurring payment',
      'transaction',
    ),
    (recurringSharedSplitReviewCode, 'series editor', 'transaction'),
    (occurrenceNotConfirmedCode, 'already removed', 'transaction'),
    (
      walletUnavailableCode,
      'This wallet is archived. Choose another wallet.',
      'transaction',
    ),
    (
      savedNotAccessibleCode,
      'Already saved in the Space before you left',
      'transaction',
    ),
    (
      sharedBudgetExistsCode,
      'already a budget for this currency and period',
      sharedBudgetErrorFeature,
    ),
    (
      sharedBudgetNotPermittedCode,
      "don't have permission",
      sharedBudgetErrorFeature,
    ),
  ]) {
    testWidgets('a queued write refused with $code says why it was undone', (
      tester,
    ) async {
      final container = ProviderContainer(
        overrides: [authProvider.overrideWith(_Owner.new)],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: _Listener()),
          ),
        ),
      );
      container
          .read(appMutationErrorProvider.notifier)
          .state = AppMutationErrorEvent(
        id: 'delete:$code',
        feature: feature,
        code: code,
        ownerId: 'owner',
      );
      await tester.pump();
      await tester.pump();
      expect(find.textContaining(expected), findsOneWidget);
      expect(find.text('Error loading data'), findsNothing);
      expect(find.text('Save to Personal'), findsNothing);
      await tester.pump(const Duration(seconds: 8));
    });
  }
}
