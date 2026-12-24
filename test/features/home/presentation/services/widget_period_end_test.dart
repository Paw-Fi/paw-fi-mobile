import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/app_initialization_provider_v2.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/services/widget_service.dart';
import 'package:moneko/core/sync/ios_siri_transaction_defaults_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/services/widget_sync_manager.dart';
import 'package:moneko/features/home/presentation/state/budget_companion_provider.dart';
import 'package:moneko/features/home/presentation/state/spending_daily_overview_provider.dart';
import 'package:moneko/features/home/presentation/state/state.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_auth_headers_provider.dart';

class _User extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'user-1', email: 'zoe@example.test');
}

class _Ready extends AppInitializationV2 {
  @override
  AppInitializationState build() => AppInitializationState(
    state: AppInitState.initialized,
    data: InitData(user: null, timestamp: DateTime(2026, 12, 1)),
  );
}

class _NoSpaces extends StateNotifier<AsyncValue<List<Household>>>
    implements UserHouseholdsNotifier {
  _NoSpaces() : super(const AsyncData([]));
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Month extends StateNotifier<PocketsState> implements PocketsNotifier {
  _Month(PocketsScopeParams params)
    : super(
        PocketsState.initial().copyWith(
          isLoading: false,
          currency: params.currency,
          periodMonth: params.periodMonth,
          nativeBudgetByCurrency: {'EUR': 100000},
          totalBudget: 1000,
          savedTotalBudget: 1000,
          aggregateTotalSpent: 900,
        ),
      );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('the iPhone widget learns when the numbers it shows end', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    WidgetService.resetWrites();
    final storage = <String, Object?>{};
    final messenger = tester.binding.defaultBinaryMessenger;
    const channel = MethodChannel('home_widget');
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map<Object?, Object?>;
      if (call.method == 'getWidgetData') return storage[args['id']];
      if (call.method == 'saveWidgetData') {
        storage[args['id'] as String] = args['data'];
      }
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(_User.new),
          appInitializationV2Provider.overrideWith(_Ready.new),
          iosSiriTransactionDefaultsSyncProvider.overrideWithValue(null),
          userHouseholdsProvider('user-1').overrideWith((_) => _NoSpaces()),
          walletAuthHeadersProvider.overrideWithValue(null),
          financialMonthStartDayStateProvider.overrideWithValue(
            const AsyncData(25),
          ),
          selectedHomeCurrencyCodeProvider.overrideWithValue('EUR'),
          // The user's own zone decides, wherever this test or phone is.
          appPreferredTimezoneProvider.overrideWithValue('UTC+09:00'),
          pocketsProvider.overrideWith((_, params) => _Month(params)),
          homeSpendingUntilTodayProvider.overrideWith(
            (_, __) => const AsyncLoading(),
          ),
          // No entry is dated later this month.
          homeSpentUntilTodayProvider.overrideWith(
            (_, __) => const AsyncData(null),
          ),
          spendingScopedActualTransactionsProvider.overrideWith(
            (_, __) => const AsyncData([]),
          ),
          localTransactionRevisionProvider.overrideWith((_) => Stream.value(0)),
        ],
        child: const MaterialApp(home: WidgetSyncManager()),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }

    final there = DateTime.now().toUtc().add(const Duration(hours: 9));
    final nextMonthStarts = DateTime.utc(
      there.year,
      there.day < 25 ? there.month : there.month + 1,
      25,
    ).subtract(const Duration(hours: 9));
    final saved =
        jsonDecode(storage['widget_snapshot_personal_EUR'] as String)
            as Map<String, dynamic>;
    expect(saved['totalSpent'], contains('900'));
    expect(
      saved['periodEndsAt'],
      nextMonthStarts.millisecondsSinceEpoch ~/ 1000,
    );
    await tester.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });
}
