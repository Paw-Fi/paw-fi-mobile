import 'dart:convert';

import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/user_categories_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/home/presentation/widgets/unified_transaction_sheet.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../helpers/paywall_test_fonts.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'owner@example.com');
}

class _PausedDrainer extends MobileOutboxDrainer {
  _PausedDrainer() : super(() async => throw StateError('drained manually'));
  @override
  Future<int> drain({int maxMutations = 20}) async => 0;
}

const _id = '22222222-2222-4222-8222-222222222222';

Map<String, dynamic> _payment({
  String type = 'expense',
  String? bankAccountId = 'bank-1',
  String? analyticsClass = 'transfer_out',
  String? source = 'plaid_pfc_v2',
  bool? hasBankMatch,
  bool? isPending,
  String userId = 'owner',
}) => {
  'id': _id,
  'user_id': userId,
  'date': '2026-12-09',
  'amount_cents': 1200,
  'currency': 'USD',
  'category': 'transfers',
  'merchant': 'Blue Bottle',
  'type': type,
  'created_at': '2026-12-09T09:00:00Z',
  'updated_at': '2026-12-09T09:00:00Z',
  'bank_account_id': bankAccountId,
  'analytics_class': analyticsClass,
  'classification_source': source,
  'analytics_spending_multiplier': 0,
  'analytics_counts_toward_income': false,
  'has_bank_match': hasBankMatch,
  'provider_pending': isPending,
  'analytics_is_final': isPending != true,
};

/// What a payment of the bank is, in its details.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      publishableKey: 'fixture',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
        autoRefreshToken: false,
      ),
      httpClient: MockClient(
        (request) async => http.Response(
          '[]',
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        ),
      ),
    );
  });

  /// Opens the details from a list that knows only [listed] of the payment.
  Future<MonekoDatabase> open(
    WidgetTester tester,
    Map<String, dynamic> stored, {
    Map<String, dynamic>? listed,
    Size size = const Size(800, 1800),
    Locale locale = const Locale('en'),
    ThemeData? theme,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    await database.upsertTransactions([ExpenseEntry.fromJson(stored)]);
    final preferences = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_Auth.new),
        appUserContactProvider.overrideWithValue(null),
        localDatabaseProvider.overrideWith((ref) async => database),
        mobileOutboxDrainerProvider.overrideWith((_) => _PausedDrainer()),
        userCategoryListsProvider.overrideWith(
          (ref) async => const UserCategoryLists(
            expenseCategories: ['groceries', 'transfers'],
            incomeCategories: ['income', 'transfers'],
          ),
        ),
        sharedPreferencesProvider.overrideWithValue(preferences),
        preloadedUserHouseholdsProvider('owner').overrideWith((ref) => []),
        householdScopeProvider.overrideWithValue(
          const HouseholdScope(
            viewMode: ViewMode.personal,
            selected: SelectedHouseholdState(),
            portfolioHouseholdIds: {},
          ),
        ),
        walletsByCurrencyProvider.overrideWith((ref, query) async => []),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          locale: locale,
          theme: theme ?? AppTheme.lightTheme(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showUnifiedTransactionSheet(
                  context,
                  existingExpense: ExpenseEntry.fromJson(listed ?? stored),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    return database;
  }

  Future<void> choose(WidgetTester tester, String kind) async {
    final row = find.text('Type');
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, kind));
    await tester.pumpAndSettle();
  }

  /// Saves and returns what was queued, by operation.
  Future<Map<String, Map<String, dynamic>>> save(
    WidgetTester tester,
    MonekoDatabase database,
  ) async {
    final confirm = find.descendant(
      of: find.byType(MonekoSheetConfirmButton),
      matching: find.byType(IconButton),
    );
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    for (var turn = 0; turn < 40; turn++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
    }
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpWidget(const SizedBox());
    return {
      for (final mutation in await database.getOutboxMutations())
        mutation.operation: Map<String, dynamic>.from(
          jsonDecode(mutation.payloadJson) as Map,
        ),
    };
  }

  testWidgets('is shown with its effect, and can be changed for this one', (
    tester,
  ) async {
    final database = await open(tester, _payment());
    expect(find.text("Transfer · Doesn't count"), findsOneWidget);
    await choose(tester, 'Spending');
    // Counted is the rule: only what is left out is explained.
    expect(find.text('Spending'), findsOneWidget);

    final queued = await save(tester, database);
    expect(queued.keys, ['update_transaction']);
    expect(queued.values.single['updates'], {
      'analytics_class': 'consumer_spend',
    });
    final row = await database.getTransactionByIdOrClientRecordId(_id);
    expect(row?.analyticsClass, 'consumer_spend');
    expect(row?.classificationSource, 'user_override');
    expect(row?.spendingEffect, 12);
  });

  testWidgets('can be said for the payee at once', (tester) async {
    final database = await open(tester, _payment());
    await tester.tap(find.text('Type'));
    await tester.pumpAndSettle();
    final similar = find.text('Same for similar payments, now and later');
    expect(
      tester.widget<AdaptiveSwitch>(find.byType(AdaptiveSwitch)).value,
      isFalse,
    );
    await tester.tap(similar);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Spending'));
    await tester.pumpAndSettle();

    final queued = await save(tester, database);
    expect(queued.keys, ['update_transaction', 'batch_update_transaction']);
    expect(
      (queued['update_transaction']!['updates'] as Map)['analytics_class'],
      'consumer_spend',
    );
    expect(queued['batch_update_transaction'], {
      'userId': 'owner',
      'transactionIds': [_id],
      'householdId': null,
      'bankPaymentAnswer': {'key': _id, 'value': 'consumer_spend'},
      // The edit before it holds what the payment was.
      'originalEntries': isEmpty,
    });
  });

  testWidgets('said for a payee is taken back for the payee', (tester) async {
    final database = await open(
      tester,
      _payment(analyticsClass: 'unknown', source: 'payee_answer'),
    );
    expect(find.text("Something else · Doesn't count"), findsOneWidget);
    await tester.tap(find.text('Type'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<AdaptiveSwitch>(find.byType(AdaptiveSwitch)).value,
      isTrue,
    );
    await tester.tap(find.text('Let Moneko decide'));
    await tester.pumpAndSettle();
    expect(find.text('Let Moneko decide'), findsOneWidget);

    final queued = await save(tester, database);
    expect(queued['update_transaction']!['updates'], {'analytics_class': null});
    expect(
      queued['batch_update_transaction'],
      containsPair('bankPaymentAnswer', {'key': _id, 'value': null}),
    );
  });

  testWidgets('the bank or Moneko decided has nothing to take back', (
    tester,
  ) async {
    await open(tester, _payment());
    await tester.tap(find.text('Type'));
    await tester.pumpAndSettle();
    expect(find.text('Let Moneko decide'), findsNothing);
  });

  testWidgets('closing the choice changes nothing', (tester) async {
    final database = await open(tester, _payment());
    await tester.tap(find.text('Type'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(find.text("Transfer · Doesn't count"), findsOneWidget);
    expect(await database.getOutboxMutations(), isEmpty);
  });

  testWidgets('comes from this device where the list does not say it', (
    tester,
  ) async {
    await open(
      tester,
      _payment(source: 'user_override', analyticsClass: 'unknown'),
      listed: _payment(source: null, analyticsClass: 'unknown'),
    );
    expect(find.text("Something else · Doesn't count"), findsOneWidget);
  });

  testWidgets('of another member can be changed for this payment alone', (
    tester,
  ) async {
    final database = await open(
      tester,
      _payment(userId: 'partner', source: 'payee_answer', hasBankMatch: true),
    );
    expect(find.text('Matched with your bank'), findsNothing);
    await tester.tap(find.text('Type'));
    await tester.pumpAndSettle();
    // Their answer for the payee is not ours to change or take back.
    expect(find.text('Same for similar payments, now and later'), findsNothing);
    expect(find.text('Let Moneko decide'), findsNothing);
    await tester.tap(find.widgetWithText(ListTile, 'Spending'));
    await tester.pumpAndSettle();
    final queued = await save(tester, database);
    expect(queued.keys, ['update_transaction']);
    expect(queued.values.single['updates'], {
      'analytics_class': 'consumer_spend',
    });
  });

  testWidgets('can be changed again after its bank is gone', (tester) async {
    await open(tester, _payment(bankAccountId: null, source: 'user_override'));
    expect(find.text("Transfer · Doesn't count"), findsOneWidget);
  });

  testWidgets('is not asked of what a person has recorded', (tester) async {
    await open(
      tester,
      _payment(
        bankAccountId: null,
        analyticsClass: 'consumer_spend',
        source: 'manual',
      ),
    );
    expect(find.text('Type'), findsNothing);
  });

  testWidgets('an entry the bank reported as well can be told apart', (
    tester,
  ) async {
    await open(
      tester,
      _payment(
        bankAccountId: null,
        analyticsClass: 'consumer_spend',
        source: 'manual',
        hasBankMatch: true,
      ),
    );
    expect(find.text('Matched with your bank'), findsOneWidget);
    expect(find.text('Not the same payment'), findsOneWidget);
  });

  testWidgets('a payment that is not final yet says so', (tester) async {
    await open(tester, _payment(isPending: true));
    expect(find.text('Pending'), findsOneWidget);
  });

  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('fits a small phone in $locale', (tester) async {
      await tester.runAsync(loadPaywallTestFonts);
      await open(
        tester,
        _payment(hasBankMatch: true, source: 'payee_answer'),
        size: const Size(320, 568),
        locale: locale,
        theme: AppTheme.darkTheme(),
      );
      final l10n = lookupAppLocalizations(locale);
      final row = find.text(l10n.type).last;
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.text(l10n.bankPaymentSimilarToo), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text(l10n.bankPaymentLetMonekoDecide),
        120,
        scrollable: find.descendant(
          of: find.byKey(const ValueKey('bank-payment-kinds')),
          matching: find.byType(Scrollable),
        ),
      );
      expect(tester.takeException(), isNull);
    });
  }
}
