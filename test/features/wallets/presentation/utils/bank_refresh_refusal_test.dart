import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:moneko/features/subscription/presentation/widgets/plus_locked_sheet.dart';
import 'package:moneko/features/wallets/presentation/utils/bank_refresh_refusal.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));

  test('only a 409 from plaid-item-control carries a refusal reason', () {
    expect(
      bankRefreshRefusalReason(
        const FunctionException(
          status: 409,
          details: {'error': 'Not now', 'reason': 'sync_in_progress'},
        ),
      ),
      'sync_in_progress',
    );
    expect(
      bankRefreshRefusalReason(
        const FunctionException(
          status: 500,
          details: {'errorCode': 'plaid_item_control_failed'},
        ),
      ),
      isNull,
    );
    expect(bankRefreshRefusalReason(StateError('offline')), isNull);
  });

  var reconnects = 0;

  Future<void> show(WidgetTester tester, String reason) async {
    reconnects = 0;
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => Scaffold(
            body: TextButton(
              onPressed: () => showBankRefreshRefusal(
                context,
                reason,
                reconnect: () async => reconnects++,
              ),
              child: const Text('Sync'),
            ),
          ),
        ),
        GoRoute(
          path: '/plus-locked',
          builder: (context, state) =>
              Text('Plus sheet: ${state.uri.queryParameters['feature']}'),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: router,
      ),
    );
    await tester.tap(find.text('Sync'));
    await tester.pumpAndSettle();
  }

  for (final reason in ['cooldown_active', 'recent_sync', 'sync_in_progress']) {
    testWidgets('$reason explains that a refresh must wait', (tester) async {
      await show(tester, reason);
      expect(
        find.text(l10n.cannotRequestAnotherPlaidRefreshYet),
        findsOneWidget,
      );
    });
  }

  testWidgets('a trial refusal explains that refresh is for paid plans', (
    tester,
  ) async {
    await show(tester, 'trial_blocked');
    expect(find.text(l10n.manualPlaidRefreshPaidUsersOnly), findsOneWidget);
  });

  testWidgets('an expired bank login offers to reconnect', (tester) async {
    await show(tester, 'reconnect_required');
    expect(
      find.text(
        'This bank connection needs to be reconnected before Moneko can '
        'sync it.',
      ),
      findsOneWidget,
    );

    await tester.tap(find.text(l10n.bankConnectionReconnect));
    await tester.pumpAndSettle();
    expect(reconnects, 1);
  });

  testWidgets('declining the reconnect leaves the flow closed', (tester) async {
    await show(tester, 'reconnect_required');
    await tester.tap(find.text(l10n.cancel));
    await tester.pumpAndSettle();
    expect(reconnects, 0);
  });

  testWidgets('a paid-only refusal opens the Plus sheet for bank sync', (
    tester,
  ) async {
    await show(tester, 'paid_only');
    expect(
      find.text('Plus sheet: ${PlusFeature.bankSync.name}'),
      findsOneWidget,
    );
  });
}
