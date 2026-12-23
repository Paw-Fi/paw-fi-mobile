import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/recurring/domain/models/recurring_read_models.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_lazy_providers.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:moneko/features/recurring/presentation/widgets/bulk_confirm_past_occurrences_sheet.dart';
import 'package:moneko/features/recurring/presentation/widgets/confirm_recurring_occurrence_sheet.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'owner@example.com');
}

class _PausedDrainer extends MobileOutboxDrainer {
  _PausedDrainer() : super(() async => throw StateError('drained manually'));
  @override
  Future<int> drain({int maxMutations = 20}) async => 0;
}

class _Detail extends RecurringOccurrenceDetailNotifier {
  _Detail({required this.isLocked});

  final bool isLocked;

  @override
  Future<RecurringOccurrenceDetail> build(
    RecurringOccurrenceDetailQuery arg,
  ) async => RecurringOccurrenceDetail.fromJson({
    'occurrence': {
      'id': arg.occurrenceId,
      'recurring_id': 'series',
      'scheduled_occurrence_date': '2026-07-01',
      'status': 'confirmed',
    },
    'settlement_locked': isLocked && arg.occurrenceId == 'occurrence',
  });
}

WalletEntity _wallet(String id, String name) => WalletEntity(
  id: id,
  userId: 'owner',
  householdId: null,
  name: name,
  icon: 'wallet',
  color: '#6B7280',
  currency: 'USD',
  openingBalanceCents: 0,
  goalAmountCents: null,
  isDefault: id == 'everyday',
  isSystem: false,
  isArchived: false,
  currentBalanceCents: 0,
);

// OD19: a confirmed recurring payment is a saved transaction too. Its wallet
// can be removed; the server refuses that only once it is settled, when the
// sheet hides the whole wallet row.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'anon',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
        autoRefreshToken: false,
      ),
    );
  });

  final date = DateTime(2026, 7, 1);
  final series = RecurringTransaction(
    id: 'series',
    userId: 'owner',
    date: date,
    category: 'housing',
    amount: 100,
    currency: 'USD',
    ownerType: 'me',
    privacyScope: 'full',
    type: 'expense',
    attachments: const [],
    createdAt: date,
    accountId: 'travel',
  );
  final payment = ExpenseEntry(
    id: 'payment',
    userId: 'owner',
    date: date,
    amountCents: 10000,
    currency: 'USD',
    category: 'housing',
    createdAt: date,
    type: 'expense',
    walletId: 'travel',
    accountName: 'Travel',
    parentRecurringId: 'series',
    scheduledOccurrenceDate: date,
  );

  Future<MonekoDatabase> openSheet(
    WidgetTester tester, {
    required RecurringOccurrenceTimelineItem? occurrence,
    RecurringTransaction? transaction,
    bool hasActiveWallets = true,
    bool? isLocked = false,
    List<DateTime>? remaining,
    String? initialAccountId,
  }) async {
    tester.view.physicalSize = const Size(800, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final saved = occurrence?.actualTransaction;
    if (saved != null) await database.upsertTransactions([saved]);
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_Auth.new),
        appUserContactProvider.overrideWithValue(null),
        localDatabaseProvider.overrideWith((ref) async => database),
        mobileOutboxDrainerProvider.overrideWith((_) => _PausedDrainer()),
        walletsByCurrencyProvider.overrideWith(
          (ref, query) async => [
            if (hasActiveWallets) ...[
              _wallet('everyday', 'Everyday'),
              _wallet('travel', 'Travel'),
            ],
          ],
        ),
        recurringOccurrenceLedgerPageProvider.overrideWith((ref, _) async {
          if (isLocked == null) throw Exception('offline');
          return {
            'items': [
              {'id': 'other', 'scheduled_occurrence_date': '2026-06-01'},
              {'id': 'occurrence', 'scheduled_occurrence_date': '2026-07-01'},
            ],
          };
        }),
        recurringOccurrenceDetailProvider.overrideWith(
          () => _Detail(isLocked: isLocked == true),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => Scaffold(
              body: FilledButton(
                onPressed: () => remaining == null
                    ? showConfirmRecurringOccurrenceSheet(
                        context: context,
                        recurringTransaction: transaction ?? series,
                        scheduledOccurrenceDate: date,
                        existingOccurrence: occurrence,
                      )
                    : showBulkConfirmPastOccurrencesSheet(
                        context: context,
                        recurringTransaction: transaction ?? series,
                        occurrences: remaining,
                        initialAccountId: initialAccountId,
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

  RecurringOccurrenceTimelineItem occurrenceOf(ExpenseEntry actual) =>
      RecurringOccurrenceTimelineItem(
        occurrenceId: 'occurrence',
        scheduledOccurrenceDate: date,
        status: 'confirmed',
        amountCents: 10000,
        currency: 'USD',
        actualTransaction: actual,
      );

  Future<MonekoDatabase> open(
    WidgetTester tester, {
    required bool isEditing,
  }) async {
    final database = await openSheet(
      tester,
      occurrence: isEditing ? occurrenceOf(payment) : null,
    );
    await tester.ensureVisible(find.text('Travel'));
    await tester.tap(find.text('Travel'));
    await tester.pumpAndSettle();
    return database;
  }

  Future<void> saveChanges(WidgetTester tester) async {
    await tester.ensureVisible(find.text('Save Changes'));
    await tester.tap(find.text('Save Changes'));
    for (var turn = 0; turn < 20; turn++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
    }
  }

  testWidgets('a confirmed payment can be edited to "No wallet"', (
    tester,
  ) async {
    final database = await open(tester, isEditing: true);
    await tester.tap(find.widgetWithText(ListTile, 'No wallet'));
    await tester.pumpAndSettle();
    expect(find.text('No wallet'), findsOneWidget);
    expect(find.text('Travel'), findsNothing);

    await saveChanges(tester);

    final edit = (await database.getOutboxMutations()).single;
    final payload = jsonDecode(edit.payloadJson) as Map<String, dynamic>;
    final body = payload['requestBody'] as Map<String, dynamic>;
    expect(edit.operation, 'update_recurring_occurrence');
    // An omitted accountId keeps the wallet on the server.
    expect(body.containsKey('accountId'), isTrue);
    expect(body['accountId'], isNull);

    final stored = await database.getTransactionByIdOrClientRecordId('payment');
    expect(stored?.walletId, isNull);
    expect(stored?.accountName, isNull);
    expect(stored?.amountCents, 10000);
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a payment recorded early can be corrected before its day', (
    tester,
  ) async {
    final early = DateTime(2100, 1, 5);
    final paid = payment.copyWith(date: early);
    final database = await openSheet(
      tester,
      occurrence: RecurringOccurrenceTimelineItem(
        occurrenceId: 'occurrence',
        scheduledOccurrenceDate: date,
        status: 'confirmed',
        amountCents: 12500,
        currency: 'USD',
        paidDate: early,
        actualTransaction: paid,
      ),
    );
    await saveChanges(tester);

    expect(
      find.text('The paid date cannot be later than today.'),
      findsNothing,
    );
    final edit = (await database.getOutboxMutations()).single;
    final body = (jsonDecode(edit.payloadJson) as Map)['requestBody'] as Map;
    expect(body['paidDate'], '2100-01-05');
    expect(body['amount'], 125);
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpWidget(const SizedBox());
  });

  // Owner decision 2026-12: "No wallet" can always be chosen.
  testWidgets('confirming a payment offers the wallets and "No wallet"', (
    tester,
  ) async {
    await open(tester, isEditing: false);

    expect(find.widgetWithText(ListTile, 'Everyday'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'No wallet'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  for (final hasActiveWallets in [true, false]) {
    testWidgets('a payment in an archived wallet is corrected without asking '
        'and keeps it (other wallets: $hasActiveWallets)', (tester) async {
      final database = await openSheet(
        tester,
        occurrence: occurrenceOf(
          payment.copyWith(accountId: 'archived', accountName: 'Old card'),
        ),
        hasActiveWallets: hasActiveWallets,
      );
      expect(find.text('Old card'), findsOneWidget);
      expect(find.text('Everyday'), findsNothing);
      expect(find.text('No wallet'), findsNothing);

      await saveChanges(tester);
      final edit = (await database.getOutboxMutations()).single;
      final body = (jsonDecode(edit.payloadJson) as Map)['requestBody'] as Map;
      expect(body['accountId'], 'archived');
      final stored = await database.getTransactionByIdOrClientRecordId(
        'payment',
      );
      expect(stored?.walletId, 'archived');
      expect(stored?.accountName, 'Old card');
      await tester.pump(const Duration(seconds: 8));
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('a payment in an archived wallet can be set to "No wallet"', (
    tester,
  ) async {
    final database = await openSheet(
      tester,
      occurrence: occurrenceOf(
        payment.copyWith(accountId: 'archived', accountName: 'Old card'),
      ),
      hasActiveWallets: false,
    );
    await tester.ensureVisible(find.text('Old card'));
    await tester.tap(find.text('Old card'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'No wallet'));
    await tester.pumpAndSettle();
    await saveChanges(tester);
    final edit = (await database.getOutboxMutations()).single;
    final body = (jsonDecode(edit.payloadJson) as Map)['requestBody'] as Map;
    expect(body.containsKey('accountId'), isTrue);
    expect(body['accountId'], isNull);
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpWidget(const SizedBox());
  });

  // A new payment cannot go into the series' archived wallet: the user says
  // where it goes instead of the sheet taking the first wallet.
  Future<void> confirm(WidgetTester tester) async {
    await tester.ensureVisible(find.byIcon(Icons.check_rounded));
    await tester.tap(find.byIcon(Icons.check_rounded));
    for (var turn = 0; turn < 20; turn++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
    }
  }

  Future<List<Map<String, dynamic>>> savedBodies(
    MonekoDatabase database,
  ) async => [
    for (final saved in await database.getOutboxMutations())
      (jsonDecode(saved.payloadJson) as Map)['requestBody']
          as Map<String, dynamic>,
  ];

  final monthly = RecurringTransaction(
    id: 'series',
    userId: 'owner',
    date: date,
    category: 'housing',
    amount: 100,
    currency: 'USD',
    ownerType: 'me',
    privacyScope: 'full',
    type: 'expense',
    attachments: const [],
    createdAt: date,
    recurrenceRule: RecurrenceRule(
      frequency: 'monthly',
      anchorDate: date,
      endDate: date,
    ),
  );

  testWidgets('a payment of a series without a wallet stays without one', (
    tester,
  ) async {
    final database = await openSheet(
      tester,
      occurrence: null,
      transaction: monthly,
    );
    expect(find.text('No wallet'), findsOneWidget);
    expect(find.text('Everyday'), findsNothing);
    await confirm(tester);

    // The server saves an omitted wallet as none.
    expect((await savedBodies(database)).single['accountId'], isNull);
    final payment = await database.getTransactionsByScheduledOccurrenceRange(
      userId: 'owner',
      householdId: null,
      parentRecurringId: 'series',
      startDate: date,
      endDate: date,
    );
    expect(payment.single.walletId, isNull);
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpWidget(const SizedBox());
  });

  for (final (initial, choice, accountId) in [
    (null, null, null),
    ('travel', null, 'travel'),
    ('travel', 'No wallet', null),
    (null, 'Everyday', 'everyday'),
  ]) {
    testWidgets('the remaining payments start with the wallet of the first '
        '($initial) and it can be changed ($choice)', (tester) async {
      final database = await openSheet(
        tester,
        occurrence: null,
        transaction: monthly.copyWith(accountId: 'travel'),
        remaining: [DateTime(2026, 8, 1), DateTime(2026, 9, 1)],
        initialAccountId: initial,
      );
      final shown = initial == null ? 'No wallet' : 'Travel';
      expect(find.text(shown), findsOneWidget);
      if (choice != null) {
        await tester.tap(find.text(shown));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ListTile, choice));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byType(ElevatedButton));
      for (var turn = 0; turn < 30; turn++) {
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
      }
      expect(
        [for (final body in await savedBodies(database)) body['accountId']],
        [accountId, accountId],
      );
      await tester.pump(const Duration(seconds: 8));
      await tester.pumpWidget(const SizedBox());
    });
  }

  // A series with dated terms opens with its due occurrence.
  final due = RecurringOccurrenceTimelineItem(
    occurrenceId: 'occurrence',
    scheduledOccurrenceDate: date,
    status: 'pending',
    amountCents: 10000,
    currency: 'USD',
  );

  RecurringTransaction archivedSeries({bool hasDatedTerms = false}) =>
      series.copyWith(
        accountId: 'archived',
        recurrenceRule: RecurrenceRule(
          frequency: 'monthly',
          anchorDate: date,
          endDate: date,
          hasDatedTerms: hasDatedTerms,
        ),
      );

  for (final (choice, accountId, hasDatedTerms) in [
    ('Everyday', 'everyday', false),
    ('No wallet', null, false),
    ('Everyday', 'everyday', true),
    ('No wallet', null, true),
  ]) {
    testWidgets('confirming a payment of a series in an archived wallet asks '
        'first ($choice, dated terms: $hasDatedTerms)', (tester) async {
      final database = await openSheet(
        tester,
        occurrence: hasDatedTerms ? due : null,
        transaction: archivedSeries(hasDatedTerms: hasDatedTerms),
      );
      expect(find.text('Everyday'), findsNothing);
      expect(find.text('Choose wallet'), findsOneWidget);

      await confirm(tester);
      expect(find.text('Choose a wallet in this currency.'), findsOneWidget);
      expect(await database.getOutboxMutations(), isEmpty);

      await tester.tap(find.text('Choose wallet'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, choice));
      await tester.pumpAndSettle();
      await confirm(tester);
      final saved = (await database.getOutboxMutations()).single;
      final body = (jsonDecode(saved.payloadJson) as Map)['requestBody'] as Map;
      expect(body['accountId'], accountId);
      await tester.pump(const Duration(seconds: 8));
      await tester.pumpWidget(const SizedBox());
    });
  }

  // With no other wallet in the currency, "No wallet" is what the sheet shows
  // and the only choice there is.
  for (final hasDatedTerms in [false, true]) {
    testWidgets('a payment of a series whose only wallet is archived is '
        'confirmed without one (dated terms: $hasDatedTerms)', (tester) async {
      final database = await openSheet(
        tester,
        occurrence: hasDatedTerms ? due : null,
        transaction: archivedSeries(hasDatedTerms: hasDatedTerms),
        hasActiveWallets: false,
      );
      expect(find.text('No wallet'), findsOneWidget);
      await confirm(tester);
      final saved = (await database.getOutboxMutations()).single;
      final body = (jsonDecode(saved.payloadJson) as Map)['requestBody'] as Map;
      expect(body['accountId'], isNull);
      await tester.pump(const Duration(seconds: 8));
      await tester.pumpWidget(const SizedBox());
    });
  }

  // Opened from a list without its occurrence record, the payment carries no
  // settlement flag. The server's occurrence detail does.
  for (final (label, isLocked) in [
    ('locks', true),
    ('offers', false),
    ('offline still offers', null),
  ]) {
    testWidgets('a shared payment opened without its occurrence record $label '
        'its wallet (settled: $isLocked)', (tester) async {
      final shared = payment.copyWith(householdId: 'space', splitGroupId: 's');
      final database = await openSheet(
        tester,
        occurrence: RecurringOccurrenceTimelineItem.fromLocalEntry(shared),
        isLocked: isLocked,
      );
      final offersWallet = isLocked != true;
      expect(find.text('Travel'), offersWallet ? findsOneWidget : findsNothing);
      expect(
        find.textContaining('has settlement activity'),
        offersWallet ? findsNothing : findsOneWidget,
      );
      if (!offersWallet) {
        await saveChanges(tester);
        final edit = (await database.getOutboxMutations()).single;
        final body =
            (jsonDecode(edit.payloadJson) as Map)['requestBody'] as Map;
        // A settled payment only takes new notes.
        for (final field in ['accountId', 'paidDate', 'amount', 'merchant']) {
          expect(body.containsKey(field), isFalse, reason: field);
        }
        await tester.pump(const Duration(seconds: 8));
      }
      await tester.pumpWidget(const SizedBox());
    });
  }
}
