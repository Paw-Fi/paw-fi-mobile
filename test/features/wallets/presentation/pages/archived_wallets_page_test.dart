import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/subscription/data/models/subscription.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_provider.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/pages/archived_wallets_page.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _archivedWallet = WalletEntity(
  id: 'archived',
  userId: 'user',
  householdId: null,
  name: 'Old savings',
  icon: 'wallet',
  color: '#6B7280',
  openingBalanceCents: 0,
  goalAmountCents: null,
  isDefault: false,
  isSystem: false,
  isArchived: true,
  currentBalanceCents: 1000,
);

WalletEntity _activeWallet(String id) => WalletEntity(
  id: id,
  userId: 'user',
  householdId: null,
  name: 'Wallet $id',
  icon: 'wallet',
  color: '#6B7280',
  openingBalanceCents: 0,
  goalAmountCents: null,
  isDefault: false,
  isSystem: false,
  isArchived: false,
  currentBalanceCents: 0,
);

class _Subscription extends SubscriptionNotifier {
  _Subscription(this.subscription);

  final Subscription? subscription;

  @override
  Future<Subscription?> build() async => subscription;
}

class _UnknownSubscription extends SubscriptionNotifier {
  @override
  Future<Subscription?> build() async => throw Exception('offline');
}

/// Records restore calls and replays a scripted backend outcome.
class _RestoreWalletActions extends WalletActions {
  _RestoreWalletActions(super.ref, this.failure);

  final Object? failure;
  final restoredIds = <String>[];

  @override
  Future<void> restoreAccount(String accountId) async {
    restoredIds.add(accountId);
    if (failure != null) throw failure!;
  }
}

final _plusSubscription = Subscription(
  id: 'sub',
  userId: 'user',
  plan: 'lifetime',
  status: 'active',
  createdAt: DateTime(2026),
);

const _walletLimitError = FunctionException(
  status: 403,
  details: {
    'code': 'WALLET_LIMIT_REACHED',
    'pricingUrl': 'https://moneko.app/pricing',
    'error': 'Free plan supports up to 2 wallets. Upgrade to Moneko Plus.',
  },
);

Future<_RestoreWalletActions> _pumpPage(
  WidgetTester tester, {
  SubscriptionNotifier Function() subscription = _freeSubscription,
  List<WalletEntity> activeWallets = const [],
  Object? restoreFailure,
}) async {
  late _RestoreWalletActions actions;
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (context, state) => const ArchivedWalletsPage(),
      ),
      GoRoute(
        path: '/plus-locked',
        builder: (context, state) => Scaffold(
          body: Text('plus-locked:${state.uri.queryParameters['feature']}'),
        ),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        archivedScopedAccountsProvider.overrideWith(
          (ref) async => const [_archivedWallet],
        ),
        walletScopeHouseholdIdProvider.overrideWithValue(null),
        // The wallet limit is counted on a fresh read in every currency.
        shortcutDestinationWalletsByHouseholdIdProvider.overrideWith(
          (ref, householdId) async => activeWallets,
        ),
        effectiveScopeWalletsProvider.overrideWithValue(activeWallets),
        subscriptionNotifierProvider.overrideWith(subscription),
        walletActionsProvider.overrideWith((ref) {
          return actions = _RestoreWalletActions(ref, restoreFailure);
        }),
      ],
      child: MaterialApp.router(
        routerConfig: router,
        locale: const Locale('en'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
      ),
    ),
  );
  await tester.pumpAndSettle();
  return actions;
}

SubscriptionNotifier _freeSubscription() => _Subscription(null);

void main() {
  testWidgets('archived debt wallet displays a negative balance', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          archivedScopedAccountsProvider.overrideWith(
            (ref) async => const [
              WalletEntity(
                id: 'debt',
                userId: 'user',
                householdId: null,
                name: 'Mortgage',
                icon: 'mortgage',
                color: '#6B7280',
                openingBalanceCents: -10000,
                goalAmountCents: null,
                isDefault: false,
                isSystem: false,
                isArchived: true,
                currentBalanceCents: -7500,
              ),
            ],
          ),
          subscriptionNotifierProvider.overrideWith(_freeSubscription),
        ],
        child: const MaterialApp(
          locale: Locale('en'),
          localizationsDelegates: [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          home: ArchivedWalletsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('-\$75'), findsOneWidget);
  });

  testWidgets('confirmed free user at the wallet limit sees the Plus sheet '
      'before restoring', (tester) async {
    final actions = await _pumpPage(
      tester,
      activeWallets: [_activeWallet('a'), _activeWallet('b')],
    );

    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();

    expect(find.text('plus-locked:walletCreation'), findsOneWidget);
    expect(actions.restoredIds, isEmpty);
  });

  testWidgets('backend wallet-limit refusal opens the Plus sheet', (
    tester,
  ) async {
    final actions = await _pumpPage(
      tester,
      activeWallets: [_activeWallet('a')],
      restoreFailure: _walletLimitError,
    );

    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();
    // Confirm in the restore dialog.
    await tester.tap(find.text('Restore').last);
    await tester.pumpAndSettle();

    expect(actions.restoredIds, ['archived']);
    expect(find.text('plus-locked:walletCreation'), findsOneWidget);
    expect(
      find.textContaining('Free plan supports up to 2 wallets'),
      findsNothing,
    );
  });

  testWidgets('Plus user at two wallets restores without the Plus sheet', (
    tester,
  ) async {
    final actions = await _pumpPage(
      tester,
      subscription: () => _Subscription(_plusSubscription),
      activeWallets: [_activeWallet('a'), _activeWallet('b')],
    );

    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restore').last);
    await tester.pumpAndSettle();

    expect(actions.restoredIds, ['archived']);
    expect(find.textContaining('plus-locked'), findsNothing);
    // Let the success toast dismiss itself.
    await tester.pumpAndSettle(const Duration(seconds: 6));
  });

  testWidgets('unknown entitlement is not treated as free', (tester) async {
    final actions = await _pumpPage(
      tester,
      subscription: _UnknownSubscription.new,
      activeWallets: [_activeWallet('a'), _activeWallet('b')],
    );

    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restore').last);
    await tester.pumpAndSettle();

    expect(actions.restoredIds, ['archived']);
    expect(find.textContaining('plus-locked'), findsNothing);
    // Let the success toast dismiss itself.
    await tester.pumpAndSettle(const Duration(seconds: 6));
  });
}
