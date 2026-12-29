import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/recurring/data/recurring_read_repository.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_lazy_providers.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:moneko/features/recurring/presentation/widgets/bulk_confirm_past_occurrences_sheet.dart';
import 'package:moneko/features/recurring/presentation/widgets/confirm_recurring_occurrence_sheet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _seriesId = '22222222-2222-4222-8222-222222222222';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'owner@example.com');
}

class _PausedDrainer extends MobileOutboxDrainer {
  _PausedDrainer() : super(() async => throw StateError('drained manually'));
  @override
  Future<int> drain({int maxMutations = 20}) async => 0;
}

/// The server's occurrence list: 40 a page, newest first.
class _Server implements RecurringReadRemoteDataSource {
  _Server(this.statusByDate, {this.linked = const {}});

  final Map<String, String> statusByDate;
  final Set<String> linked;
  bool isOffline = false;
  Completer<void>? gate;
  int pages = 0;

  @override
  Future<dynamic> invoke(
    String functionName, {
    required Map<String, dynamic> body,
  }) async {
    await gate?.future;
    if (isOffline) throw Exception('offline');
    pages++;
    final before = body['beforeScheduledDate'] as String?;
    final older =
        statusByDate.keys
            .where((date) => before == null || date.compareTo(before) < 0)
            .toList()
          ..sort((a, b) => b.compareTo(a));
    final page = older.take(40).toList();
    return {
      'success': true,
      'data': {
        'items': [
          for (final date in page)
            {
              'id': 'occurrence-$date',
              'recurring_id': _seriesId,
              'scheduled_occurrence_date': date,
              'status': statusByDate[date],
              if (statusByDate[date] == 'confirmed') ...{
                'actual_transaction_id': 'payment-$date',
                'confirmation_source': linked.contains(date)
                    ? 'linked'
                    : 'user',
              },
            },
        ],
        'has_more': older.length > 40,
        'next_cursor': older.length > 40 ? page.last : null,
      },
    };
  }
}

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

  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  // Monthly on the 1st for 70 months: every slot is due, the last one latest.
  final slots = [
    for (var month = 69; month >= 0; month--)
      DateTime(today.year, today.month - month),
  ];
  final keys = [for (final slot in slots) formatDateOnlyYmd(slot)];
  final series = RecurringTransaction(
    id: _seriesId,
    userId: 'owner',
    date: slots.first,
    category: 'housing',
    amount: 100,
    currency: 'USD',
    ownerType: 'me',
    privacyScope: 'full',
    type: 'expense',
    attachments: const [],
    createdAt: slots.first,
    recurrenceRule: RecurrenceRule(
      frequency: 'monthly',
      anchorDate: slots.first,
    ),
    serverLatestActionableOccurrenceDate: slots.last,
    serverNextOccurrenceDate: DateTime(today.year, today.month + 1),
  );
  ExpenseEntry payment(DateTime slot) => ExpenseEntry(
    id: 'local-${formatDateOnlyYmd(slot)}',
    userId: 'owner',
    date: slot,
    amountCents: 10000,
    currency: 'USD',
    category: 'housing',
    createdAt: slot,
    type: 'expense',
    parentRecurringId: _seriesId,
    scheduledOccurrenceDate: slot,
  );

  ProviderContainer containerWith(MonekoDatabase database, _Server server) {
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_Auth.new),
        appUserContactProvider.overrideWithValue(null),
        localDatabaseProvider.overrideWith((ref) async => database),
        mobileOutboxDrainerProvider.overrideWith((_) => _PausedDrainer()),
        walletsByCurrencyProvider.overrideWith((ref, query) async => []),
        recurringReadRemoteDataSourceProvider.overrideWithValue(server),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  Future<void> settle(WidgetTester tester, {int turns = 30}) async {
    for (var turn = 0; turn < turns; turn++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
    }
  }

  Future<void> openWith(
    WidgetTester tester,
    ProviderContainer container,
    void Function(BuildContext context) open,
  ) async {
    tester.view.physicalSize = const Size(800, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => Scaffold(
              body: FilledButton(
                onPressed: () => open(context),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  Future<void> confirmLatest(WidgetTester tester) async {
    final confirm = find.byIcon(Icons.check_rounded);
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    await settle(tester);
  }

  Future<List<String>> queuedSlots(MonekoDatabase database) async => [
    for (final saved in await database.getOutboxMutations())
      if (jsonDecode(saved.payloadJson) case {
        'requestBody': {
          'paidDate': _,
          'scheduledOccurrenceDate': final String date,
        },
      })
        date,
  ];

  testWidgets('after a payment, exactly the open cycles are offered', (
    tester,
  ) async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    // Paid except five; two of those are closed on this device only.
    final server = _Server({
      for (final (index, key) in keys.indexed)
        key: const {2, 5, 30, 60, 65, 69}.contains(index)
            ? 'pending'
            : index == 10
            ? 'skipped'
            : 'confirmed',
    })..gate = Completer<void>();
    await database.upsertTransactions([payment(slots[5])]);
    await database.enqueueMutation(
      clientMutationId: 'skip',
      entityType: 'expense',
      entityId: _seriesId,
      operation: 'skip_recurring_occurrence',
      payload: {
        'userId': 'owner',
        'functionName': 'skip-recurring-occurrence',
        'requestBody': {
          'recurringId': _seriesId,
          'scheduledOccurrenceDate': keys[30],
        },
      },
    );
    await openWith(
      tester,
      containerWith(database, server),
      (context) => showConfirmRecurringOccurrenceSheet(
        context: context,
        recurringTransaction: series,
        scheduledOccurrenceDate: slots.last,
      ),
    );
    await confirmLatest(tester);

    // Saved, but nothing is listed before the history is known.
    expect(await queuedSlots(database), [keys.last]);
    expect(find.text('Unconfirmed past cycles'), findsNothing);
    server.gate!.complete();
    await settle(tester);
    expect(server.pages, 2);
    expect(find.text('Unconfirmed past cycles'), findsOneWidget);

    await tester.tap(find.byType(ElevatedButton).last);
    await settle(tester);
    expect((await queuedSlots(database)).toSet(), {
      keys.last,
      keys[2],
      keys[60],
      keys[65],
    });
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('offline, every cycle not known as closed is offered', (
    tester,
  ) async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final server = _Server({
      for (final (index, key) in keys.indexed)
        key: index == 68 ? 'confirmed' : 'pending',
    });
    final container = containerWith(database, server);
    await database.upsertTransactions([payment(slots[5])]);
    // The newest history page was opened before.
    await tester.runAsync(
      () async => (await container.read(recurringReadRepositoryProvider.future))
          .fetchOccurrencePage(
            userId: 'owner',
            recurringId: _seriesId,
            limit: 30,
          ),
    );
    server.isOffline = true;
    await openWith(
      tester,
      container,
      (context) => showConfirmRecurringOccurrenceSheet(
        context: context,
        recurringTransaction: series.copyWith(
          recurrenceRule: series.recurrenceRule!.copyWith(
            excludedDates: [slots[10]],
          ),
        ),
        scheduledOccurrenceDate: slots.last,
      ),
    );
    await confirmLatest(tester);

    // 70 without the one just paid and the three known as closed.
    expect(find.textContaining('66'), findsWidgets);
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a deleted payment is offered again, unless it was made before '
      'the series', (tester) async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final server = _Server({
      for (final key in keys) key: key == keys.last ? 'pending' : 'confirmed',
    }, linked: {keys[3], keys[4]});
    final deleted = [
      for (final index in [4, 7])
        payment(slots[index]).copyWith(id: 'payment-${keys[index]}'),
    ];
    await database.upsertTransactions(deleted);
    await database.writeOptimisticTransactionDelete(
      entries: deleted,
      clientMutationId: 'delete',
      payload: const {},
    );
    await openWith(
      tester,
      containerWith(database, server),
      (context) => showConfirmRecurringOccurrenceSheet(
        context: context,
        recurringTransaction: series,
        scheduledOccurrenceDate: slots.last,
      ),
    );
    await confirmLatest(tester);

    expect(find.text('Unconfirmed past cycles'), findsOneWidget);
    await tester.tap(find.byType(ElevatedButton).last);
    await settle(tester);
    expect((await queuedSlots(database)).toSet(), {keys.last, keys[7]});
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpWidget(const SizedBox());
  });

  for (final (recorded, message) in [
    (1, 'Successfully confirmed 1 past payments.'),
    (2, 'Payment confirmation saved.'),
  ]) {
    testWidgets('payments already recorded are not counted ($recorded of 2)', (
      tester,
    ) async {
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      await database.upsertTransactions([
        for (final slot in slots.take(recorded)) payment(slot),
      ]);
      await openWith(
        tester,
        containerWith(database, _Server({})),
        (context) => showBulkConfirmPastOccurrencesSheet(
          context: context,
          recurringTransaction: series,
          occurrences: slots.take(2).toList(),
        ),
      );
      await tester.tap(find.byType(ElevatedButton).last);
      await settle(tester, turns: 10);

      expect(find.text(message), findsOneWidget);
      expect(await queuedSlots(database), keys.sublist(recorded, 2));
      await tester.pump(const Duration(seconds: 8));
      await tester.pumpWidget(const SizedBox());
    });
  }

  test('confirming an older cycle leaves the latest one due', () async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final container = containerWith(database, _Server({}));
    Future<RecurringTransaction> confirm(DateTime slot) async {
      final result = await container
          .read(recurringOccurrenceConfirmationProvider)
          .confirm(
            RecurringOccurrenceConfirmationCommand(
              userId: 'owner',
              recurringTransaction: series,
              scheduledOccurrenceDate: slot,
              paidDate: slot,
              amountCents: 10000,
              accountId: null,
            ),
          );
      expect(result.isQueued, isTrue);
      return container
          .read(recurringSeriesOptimisticProvider)[_seriesId]!
          .transaction!;
    }

    final older = await confirm(slots[3]);
    expect(older.serverLatestActionableOccurrenceDate, slots.last);
    expect(older.serverNextOccurrenceDate, series.serverNextOccurrenceDate);

    final latest = await confirm(slots.last);
    expect(latest.serverLatestActionableOccurrenceDate, isNull);
    // The caller's copy of the series still has the paid one as due.
    final afterLatest = await confirm(slots[4]);
    expect(afterLatest.serverLatestActionableOccurrenceDate, isNull);
    expect(
      afterLatest.serverNextOccurrenceDate,
      series.serverNextOccurrenceDate,
    );
  });
}
