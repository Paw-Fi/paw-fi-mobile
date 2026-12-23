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
  for (final (code, expected) in [
    (settledExpenseLockedCode, 'recorded settlement'),
    (spaceRoleRequiredCode, 'Space admin'),
    (recurringHasHistoryCode, 'Stop it instead'),
    (recurringSpaceRoleRequiredCode, 'added this recurring payment'),
    (recurringSharedSplitReviewCode, 'series editor'),
    (occurrenceNotConfirmedCode, 'already removed'),
    (walletUnavailableCode, 'This wallet is archived. Choose another wallet.'),
    (savedNotAccessibleCode, 'Already saved in the Space before you left'),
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
        feature: 'transaction',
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
