import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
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
  const delayedMessage =
      "Your change hasn't synced yet. It's saved on this device, and Moneko will keep trying.";

  Future<ProviderContainer> pump(WidgetTester tester) async {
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
    return container;
  }

  testWidgets('a delayed sync is announced as a notice, not a failure', (
    tester,
  ) async {
    final container = await pump(tester);
    container
        .read(appMutationErrorProvider.notifier)
        .state = const AppMutationErrorEvent(
      id: 'edit:sync_delayed',
      feature: transactionSyncDelayedFeature,
      ownerId: 'owner',
    );
    await tester.pump();
    await tester.pump();

    expect(find.text(delayedMessage), findsOneWidget);
    expect(find.byIcon(Icons.warning_rounded), findsOneWidget);
    expect(find.text('Failed to update expense'), findsNothing);
    expect(container.read(appMutationErrorProvider), isNull);
    // Let the toast's dismissal timer finish.
    await tester.pump(const Duration(seconds: 8));
  });

  testWidgets('a plan saved without its carry-over edit says so', (
    tester,
  ) async {
    final container = await pump(tester);
    container
        .read(appMutationErrorProvider.notifier)
        .state = const AppMutationErrorEvent(
      id: 'month:carry',
      feature: pocketCarryNotSavedFeature,
      ownerId: 'owner',
    );
    await tester.pump();
    await tester.pump();

    expect(
      find.text(
        'Could not save this carry-over. Reopen the Pocket to check the '
        'latest amount.',
      ),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.warning_rounded), findsOneWidget);
    await tester.pump(const Duration(seconds: 8));
  });

  for (final (code, message) in [
    (
      'TRANSFER_FEE_SPLIT',
      "This transfer's fee is split in its Space. Change its split first.",
    ),
    (
      'SETTLED_EXPENSE_LOCKED',
      "This transfer's fee is part of a recorded settlement, so the transfer "
          "can't be changed or deleted. Contact support if that settlement "
          'needs to be reversed.',
    ),
    (
      'TRANSFER_FEE_CONFLICT',
      "This transfer's fee was changed separately, so your transfer change "
          "wasn't saved. Open the transfer and try again.",
    ),
    (
      'TRANSFER_DATE_IN_FUTURE',
      "A transfer can't be dated in the future. Choose today or an earlier "
          'date.',
    ),
  ]) {
    testWidgets('a refused transfer change explains $code', (tester) async {
      final container = await pump(tester);
      container
          .read(appMutationErrorProvider.notifier)
          .state = AppMutationErrorEvent(
        id: 'mobile:transfer_change',
        feature: transferChangeErrorFeature,
        code: code,
        ownerId: 'owner',
      );
      await tester.pump();
      await tester.pump();

      expect(find.text(message), findsOneWidget);
      await tester.pump(const Duration(seconds: 8));
    });
  }

  testWidgets('an answer about a payment that changed meanwhile says so', (
    tester,
  ) async {
    final container = await pump(tester);
    container
        .read(appMutationErrorProvider.notifier)
        .state = const AppMutationErrorEvent(
      id: 'answer:rent',
      feature: bankPaymentAnswerRefusedFeature,
      ownerId: 'owner',
    );
    await tester.pump();
    await tester.pump();

    expect(
      find.text("This payment has changed, so your answer wasn't saved."),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.warning_rounded), findsOneWidget);
    expect(container.read(appMutationErrorProvider), isNull);
    await tester.pump(const Duration(seconds: 8));
  });

  testWidgets('another account never sees the notice', (tester) async {
    final container = await pump(tester);
    container
        .read(appMutationErrorProvider.notifier)
        .state = const AppMutationErrorEvent(
      id: 'edit:sync_delayed',
      feature: transactionSyncDelayedFeature,
      ownerId: 'someone-else',
    );
    await tester.pump();
    await tester.pump();

    expect(find.text(delayedMessage), findsNothing);
  });
}
