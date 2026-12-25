import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/home/presentation/state/user_categories_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/home/presentation/widgets/custom_split_sheet.dart';
import 'package:moneko/features/households/domain/entities/expense_split.dart'
    as saved;
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:moneko/features/recurring/presentation/widgets/add_recurring_sheet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_auth_headers_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/calculator_keypad.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _home = '11111111-1111-4111-8111-111111111111';
const _trip = '33333333-3333-4333-8333-333333333333';
const _series = '22222222-2222-4222-8222-222222222222';
const _group = '55555555-5555-4555-8555-555555555555';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'editor', email: 'e@example.com');
}

class _Repository extends Mock implements HouseholdRepository {}

/// The queued changes stay where they are.
class _PausedDrainer extends MobileOutboxDrainer {
  _PausedDrainer() : super(() async => throw StateError('paused'));

  @override
  Future<int> drain({int maxMutations = 20}) async => 0;
}

final _date = DateTime(2026, 10, 3, 9);

/// "Trip" splits by its own default.
final _spaces = [
  for (final (id, name) in [(_home, 'Home'), (_trip, 'Trip')])
    Household(
      id: id,
      name: name,
      ownerId: 'editor',
      currency: 'USD',
      autoSplitConfig: id == _home
          ? null
          : {
              'splitType': 'percentage',
              'memberSplits': [
                {'userId': 'editor', 'percentage': 70},
                {'userId': 'partner', 'percentage': 30},
              ],
            },
      createdAt: _date,
      updatedAt: _date,
    ),
];

HouseholdMember _member(String spaceId, String id) => HouseholdMember(
  id: 'member-$id',
  householdId: spaceId,
  userId: id,
  userName: id,
  role: HouseholdRole.member,
  joinedAt: _date,
  createdAt: _date,
  updatedAt: _date,
);

/// The split of 50.00 the server holds for a series of the Space "Home".
final _stored = saved.ExpenseSplitGroup(
  id: _group,
  householdId: _home,
  expenseId: _series,
  payerUserId: 'partner',
  splitType: saved.SplitType.amount,
  currency: 'USD',
  totalAmountCents: 5000,
  createdAt: _date,
  updatedAt: _date,
  splitLines: [
    for (final (id, cents) in [('editor', 3000), ('partner', 2000)])
      saved.ExpenseSplitLine(
        id: 'line-$id',
        splitGroupId: _group,
        userId: id,
        amountCents: cents,
        isSettled: false,
        createdAt: _date,
        updatedAt: _date,
      ),
  ],
);

/// The app from one start to the next. Only [database] is kept.
class _Session {
  _Session(this.tester, this.database, this.container);

  final WidgetTester tester;
  final MonekoDatabase database;
  final ProviderContainer container;

  AppLocalizations get l10n =>
      AppLocalizations.of(tester.element(find.byType(AddRecurringSheet)))!;

  Future<void> openSeries([String id = _series]) async {
    final row = await database.getTransactionByIdOrClientRecordId(id);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: AddRecurringSheet(
              type: row!.type!,
              existingTransaction: recurringTransactionFromExpenseEntry(row),
            ),
          ),
        ),
      ),
    );
    await settle();
  }

  Future<void> settle() async {
    for (var i = 0; i < 4; i++) {
      await tester.pumpAndSettle(const Duration(milliseconds: 400));
    }
  }

  Future<void> tap(Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await settle();
  }

  Future<void> chooseTrip() async {
    await tap(find.text('Space'));
    await tap(find.textContaining('Trip').last);
  }

  Finder get _parts => find.descendant(
    of: find.byType(CustomSplitEditor),
    matching: find.byType(TextField),
  );

  /// The values of the partner and the editor.
  List<String> get parts => [
    for (final field in tester.widgetList<TextField>(_parts))
      field.controller!.text,
  ];

  String? get payer => tester
      .widget<DropdownButton<String>>(
        find.descendant(
          of: find.byType(GroupSplitEditorSection),
          matching: find.byType(DropdownButton<String>),
        ),
      )
      .value;

  /// Whether the series can be made a reminder. The server refuses that for a
  /// split one.
  bool get offersReminder =>
      find.text(l10n.recurringReminderConversionHint).evaluate().isNotEmpty;

  Future<void> type(Finder field, String value) async {
    await tester.ensureVisible(field);
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getCenter(field));
    await tester.pumpAndSettle();
    final keypad = find.byType(CalculatorKeypad);
    for (final digit in value.split('')) {
      await tester.tap(find.descendant(of: keypad, matching: find.text(digit)));
    }
    await tester.tap(
      find.descendant(of: keypad, matching: find.byIcon(Icons.check)),
    );
    await settle();
  }

  Future<void> typePart(int index, String value) =>
      type(_parts.at(index), value);

  Future<void> save() async {
    final button = find.descendant(
      of: find.byType(MonekoSheetConfirmButton),
      matching: find.byType(IconButton),
    );
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await _letRequestsRun();
    await close();
  }

  /// Confirms a payment, of 50.00 unless said otherwise, of the series [id].
  Future<RecurringOccurrenceConfirmationResult> confirm(
    String id, {
    int amountCents = 5000,
  }) async {
    final row = await database.getTransactionByIdOrClientRecordId(id);
    final confirmed = container
        .read(recurringOccurrenceConfirmationProvider)
        .confirm(
          RecurringOccurrenceConfirmationCommand(
            userId: 'editor',
            recurringTransaction: recurringTransactionFromExpenseEntry(row!),
            scheduledOccurrenceDate: _date,
            paidDate: _date,
            amountCents: amountCents,
            accountId: null,
          ),
        );
    await _letRequestsRun();
    return confirmed;
  }

  /// Confirms a payment: the parts of the members as sent, and who paid.
  Future<Map<String, Object?>> pay({
    String id = _series,
    int amountCents = 5000,
  }) async {
    final result = await confirm(id, amountCents: amountCents);
    expect(result.isQueued, isTrue, reason: result.error);
    final sent = (await queued).last['requestBody'] as Map;
    final splits = sent['customSplits'] as Map?;
    return {
      for (final part in splits?['memberSplits'] as List? ?? const [])
        part['userId'] as String: part['amount'],
      'payer': sent['payerUserId'],
    };
  }

  /// Saves a new series of 50.00 split 45 / 5 in "Trip" and returns its ID.
  Future<String> create() async {
    final saved = container
        .read(recurringTransactionSaveProvider.notifier)
        .saveRecurringExpense(
          userId: 'editor',
          amount: 50,
          category: 'rent',
          currency: 'USD',
          startDate: _date,
          frequency: 'monthly',
          householdId: _trip,
          customSplitType: SplitType.amount,
          customSplits: [
            for (final (id, amount) in [('partner', 45.0), ('editor', 5.0)])
              MemberSplit(member: _member(_trip, id), amount: amount),
          ],
          payerUserId: 'partner',
        );
    await _letRequestsRun();
    return (await saved)!.id;
  }

  /// Changes the series as the form does: [parts] and [payer] as named.
  Future<void> change({
    required String spaceId,
    bool? isReminder,
    Map<String, double>? parts,
    String? payer,
  }) async {
    final row = await database.getTransactionByIdOrClientRecordId(_series);
    final saved = container
        .read(recurringTransactionSaveProvider.notifier)
        .updateRecurringExpense(
          originalTransaction: recurringTransactionFromExpenseEntry(row!),
          isRecurringReminder: isReminder,
          userId: 'editor',
          expenseId: _series,
          amount: 50,
          category: 'rent',
          currency: 'USD',
          startDate: _date,
          frequency: 'monthly',
          householdId: spaceId,
          previousHouseholdId: spaceId,
          customSplitType: parts == null ? null : SplitType.amount,
          customSplits: [
            for (final MapEntry(:key, :value) in (parts ?? {}).entries)
              MemberSplit(member: _member(spaceId, key), amount: value),
          ],
          payerUserId: payer,
          createSplitGroup: true,
        );
    await _letRequestsRun();
    await saved;
  }

  /// Requests are encoded outside of the test's clock.
  Future<void> _letRequestsRun() async {
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  Future<void> close() async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  }

  /// The queued requests of the series, oldest first.
  Future<List<Map<String, dynamic>>> get queued async => [
    for (final mutation in await database.getOutboxMutations())
      jsonDecode(mutation.payloadJson) as Map<String, dynamic>,
  ];
}

void main() {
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
      httpClient: MockClient((_) => throw const SocketException('offline')),
    );
  });

  Future<_Session> start(
    WidgetTester tester,
    MonekoDatabase database, {
    List<saved.ExpenseSplitGroup>? stored,
  }) async {
    tester.view.physicalSize = const Size(1000, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repository = _Repository();
    when(
      () => repository.getUserHouseholds('editor'),
    ).thenAnswer((_) async => _spaces);
    when(() => repository.getHousehold(any())).thenAnswer(
      (call) async => _spaces.firstWhere(
        (space) => space.id == call.positionalArguments.single,
      ),
    );
    when(() => repository.getHouseholdMembers(any())).thenAnswer(
      (call) async => [
        for (final id in ['partner', 'editor'])
          _member(call.positionalArguments.single as String, id),
      ],
    );
    when(
      () =>
          repository.getHouseholdSplits(householdId: any(named: 'householdId')),
    ).thenAnswer(
      (call) async => [
        for (final split in stored ?? [_stored])
          if (split.householdId == call.namedArguments[#householdId]) split,
      ],
    );
    final preferences = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_Auth.new),
        appUserContactProvider.overrideWithValue(null),
        localDatabaseProvider.overrideWith((ref) async => database),
        mobileOutboxDrainerProvider.overrideWith((_) => _PausedDrainer()),
        userCategoryListsProvider.overrideWith(
          (ref) async => const UserCategoryLists(
            expenseCategories: ['rent', 'other'],
            incomeCategories: ['income', 'other'],
          ),
        ),
        sharedPreferencesProvider.overrideWithValue(preferences),
        householdRepositoryProvider.overrideWithValue(repository),
        preloadedUserHouseholdsProvider(
          'editor',
        ).overrideWith((ref) => _spaces),
        householdScopeProvider.overrideWithValue(
          const HouseholdScope(
            viewMode: ViewMode.personal,
            selected: SelectedHouseholdState(),
            portfolioHouseholdIds: {},
          ),
        ),
        homeFilterProvider.overrideWith(
          (ref) => HomeFilterNotifier()..setSelectedCurrency('USD'),
        ),
        walletAuthHeadersProvider.overrideWith((ref) => const {}),
        walletsByHouseholdIdProvider.overrideWith((ref, _) async => []),
        walletsByCurrencyProvider.overrideWith((ref, _) async => []),
        networkReachabilityProvider.overrideWith((ref) => Stream.value(true)),
      ],
    );
    addTearDown(container.dispose);
    container.listen(networkReachabilityProvider, (_, _) {});
    await container.read(localDatabaseProvider.future);
    await tester.pump();
    return _Session(tester, database, container);
  }

  /// A device that holds a series of 50.00, in Personal, split in "Home", or
  /// not split in [unsplitIn].
  Future<MonekoDatabase> databaseWith({
    required bool isInSpace,
    String? unsplitIn,
    bool isReminder = false,
    int amountCents = 5000,
    String type = 'expense',
  }) async {
    SharedPreferences.setMockInitialValues({});
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    await database.upsertTransactions([
      ExpenseEntry(
        id: _series,
        userId: 'editor',
        householdId: unsplitIn ?? (isInSpace ? _home : null),
        splitGroupId: isInSpace ? _group : null,
        amountCents: isReminder ? 0 : amountCents,
        currency: 'USD',
        category: type == 'income' ? 'income' : 'rent',
        date: _date,
        createdAt: _date,
        type: type,
        isRecurring: true,
        recurrenceRuleJson: {
          'frequency': 'monthly',
          'anchor_date': '2026-10-03',
          'projection_enabled': !isReminder,
          if (isReminder) 'is_reminder': true,
        },
      ),
    ]);
    return database;
  }

  for (final isRestarted in [false, true]) {
    final when = isRestarted ? 'after a restart' : 'in the same session';

    testWidgets('a changed split of a series that waits is shown, $when', (
      tester,
    ) async {
      final database = await databaseWith(isInSpace: true);
      var app = await start(tester, database);
      await app.openSeries();
      expect(app.parts, ['20.00', '30.00']);
      expect(app.offersReminder, isFalse);
      await app.typePart(0, '45');
      await app.save();

      if (isRestarted) app = await start(tester, database);
      await app.openSeries();
      expect(app.parts, ['45.00', '5.00']);
      expect(app.payer, 'partner');
      expect(app.offersReminder, isFalse);
      await app.close();
    });

    for (final (origin, isInSpace, payer) in [
      ('Personal', false, 'editor'),
      ('another Space', true, 'partner'),
    ]) {
      testWidgets(
        'a series whose move from $origin waits keeps its split, $when',
        (tester) async {
          final database = await databaseWith(isInSpace: isInSpace);
          var app = await start(tester, database);
          await app.openSeries();
          expect(app.offersReminder, !isInSpace);
          await app.chooseTrip();
          await app.typePart(0, '45');
          await app.save();

          if (isRestarted) app = await start(tester, database);
          await app.openSeries();
          expect(app.parts, ['45.0', '55.0']);
          expect(app.payer, payer);
          expect(app.offersReminder, isFalse);

          // The server has a split by the time this one arrives.
          await app.typePart(0, '20');
          await app.save();
          expect((await app.queued).last['extraBody'], {
            'householdId': _trip,
            'payerUserId': payer,
            'reSplitRequested': true,
            'splitUpdate': {
              'splitType': 'percentage',
              'memberSplits': [
                {'userId': 'partner', 'percentage': 20.0},
                {'userId': 'editor', 'percentage': 80.0},
              ],
            },
          });
        },
      );
    }

    testWidgets('a moved series that waits shows its default split, $when', (
      tester,
    ) async {
      final database = await databaseWith(isInSpace: true);
      var app = await start(tester, database);
      await app.openSeries();
      await app.chooseTrip();
      await app.save();
      expect((await app.queued).single['extraBody'], {
        'householdId': _trip,
        'payerUserId': 'partner',
      });

      if (isRestarted) app = await start(tester, database);
      await app.openSeries();
      expect(app.parts, ['30.0', '70.0']);
      expect(app.payer, 'partner');
      expect(app.offersReminder, isFalse);
      await app.close();
    });

    // Without a split in the request the server books the payment unshared.
    for (final (change, isInSpace, edit, sent) in [
      (
        'another change',
        true,
        (_Session app) async {},
        {'partner': 20, 'editor': 30, 'payer': 'partner'},
      ),
      (
        'its split',
        true,
        (_Session app) => app.typePart(0, '45'),
        {'partner': 45, 'editor': 5, 'payer': 'partner'},
      ),
      (
        'its move from another Space',
        true,
        (_Session app) => app.chooseTrip(),
        {'partner': 15, 'editor': 35, 'payer': 'partner'},
      ),
      (
        'its move from Personal',
        false,
        (_Session app) => app.chooseTrip(),
        {'partner': 15, 'editor': 35, 'payer': 'editor'},
      ),
    ]) {
      testWidgets('a payment is split like its series while $change waits, '
          '$when', (tester) async {
        final database = await databaseWith(isInSpace: isInSpace);
        var app = await start(tester, database);
        await app.openSeries();
        await edit(app);
        await app.save();
        if (isRestarted) app = await start(tester, database);
        expect(await app.pay(), sent);
      });
    }

    // The server splits it with that edit.
    testWidgets('a payment is split while the first edit of an unsplit series '
        'waits, $when', (tester) async {
      final database = await databaseWith(isInSpace: false, unsplitIn: _trip);
      var app = await start(tester, database);
      await app.openSeries();
      expect(app.offersReminder, isTrue);
      await app.save();
      expect((await app.queued).single['extraBody'], {
        'householdId': _trip,
        'payerUserId': 'editor',
      });
      if (isRestarted) app = await start(tester, database);
      expect(await app.pay(), {'partner': 15, 'editor': 35, 'payer': 'editor'});
      await app.openSeries();
      expect(app.parts, ['30.0', '70.0']);
      expect(app.offersReminder, isFalse);
      await app.close();
    });

    testWidgets('a payment is split as chosen when a reminder became an '
        'expense, $when', (tester) async {
      final database = await databaseWith(
        isInSpace: false,
        unsplitIn: _trip,
        isReminder: true,
      );
      var app = await start(tester, database);
      await app.change(spaceId: _trip);
      await app.change(
        spaceId: _trip,
        isReminder: false,
        parts: {'partner': 45, 'editor': 5},
        payer: 'partner',
      );
      if (isRestarted) app = await start(tester, database);
      expect(await app.pay(), {'partner': 45, 'editor': 5, 'payer': 'partner'});
    });

    testWidgets('a payment is paid by who a waiting change names, $when', (
      tester,
    ) async {
      final database = await databaseWith(isInSpace: true);
      var app = await start(tester, database);
      await app.change(spaceId: _home, payer: 'editor');
      if (isRestarted) app = await start(tester, database);
      expect(await app.pay(), {'partner': 20, 'editor': 30, 'payer': 'editor'});
    });

    testWidgets('a payment is split like its series that waits, $when', (
      tester,
    ) async {
      final database = await databaseWith(isInSpace: false);
      var app = await start(tester, database);
      final series = await app.create();
      if (isRestarted) app = await start(tester, database);
      expect(await app.pay(id: series), {
        'partner': 45,
        'editor': 5,
        'payer': 'partner',
      });
    });
  }

  // "gone" is not in the Space any more. The server has given that part to the
  // others already; this device can still hold the split from before.
  for (final kind in ['expense', 'income']) {
    for (final type in saved.SplitType.values) {
      for (final (who, isAccountDeleted, payer) in [
        ('a member left', false, 'partner'),
        ('an account was deleted', true, 'partner'),
        ('who paid left', false, 'gone'),
      ]) {
        testWidgets('only a new amount of a series: the server scales the '
            'split it has after $who ($kind, ${type.name})', (tester) async {
          final database = await databaseWith(
            isInSpace: true,
            amountCents: 9000,
            type: kind,
          );
          final app = await start(
            tester,
            database,
            stored: [
              saved.ExpenseSplitGroup.fromJson({
                ..._stored.toJson(),
                'payer_user_id': payer,
                'split_type': type.toJson(),
                'total_amount_cents': 9000,
                'split_lines': [
                  for (final id in [
                    'editor',
                    'partner',
                    if (!isAccountDeleted) 'gone',
                  ])
                    {
                      ..._stored.splitLines!.first.toJson(),
                      'id': 'line-$id',
                      'user_id': id,
                      'amount_cents': 3000,
                      if (type == saved.SplitType.percentage)
                        'percentage': 33.33,
                      if (type == saved.SplitType.shares) 'shares': 1,
                    },
                ],
              }),
            ],
          );
          await app.openSeries();
          await app.type(find.text('90'), '120');
          final (field, value) = switch (type) {
            saved.SplitType.percentage => ('percentage', 33.33),
            saved.SplitType.shares => ('shares', 1),
            _ => ('amount', 60.0),
          };
          expect(app.parts.map(num.parse), [value, value]);
          await app.save();

          final request = (await app.queued).single;
          expect((request['updates'] as Map)['amount_cents'], 12000);
          expect(request['extraBody'], {
            'householdId': _home,
            if (payer != 'gone') 'payerUserId': payer,
            'reSplitRequested': false,
            'splitUpdate': {
              'splitType': field,
              'memberSplits': [
                {'userId': 'partner', field: value},
                {'userId': 'editor', field: value},
              ],
            },
          });
          if (kind == 'expense' && payer == 'partner') {
            expect(await app.pay(amountCents: 12000), {
              'partner': 60,
              'editor': 60,
              'payer': 'partner',
            });
          }
        });
      }
    }
  }

  testWidgets('a payment of a series just sent is not split by default', (
    tester,
  ) async {
    final database = await databaseWith(isInSpace: false);
    var app = await start(tester, database);
    final id = await app.create();
    await app.openSeries(id);
    await app.save();

    // The connection ends between the new series and its edit.
    const sent = '66666666-6666-4666-8666-666666666666';
    const group = '77777777-7777-4777-8777-777777777777';
    final row = await database.getTransactionByIdOrClientRecordId(id);
    await database.replaceOptimisticTransaction(
      optimisticId: id,
      savedEntry: row!.copyWith(id: sent, splitGroupId: group),
      clientMutationId:
          (await database.getOutboxMutations()).first.clientMutationId,
    );
    app = await start(tester, database);
    expect((await app.confirm(sent)).isQueued, isFalse);

    app = await start(
      tester,
      database,
      stored: [
        saved.ExpenseSplitGroup.fromJson({
          ..._stored.toJson(),
          'id': group,
          'household_id': _trip,
          'expense_id': sent,
          'split_lines': [
            for (final (line, cents) in [
              (_stored.splitLines!.first, 500),
              (_stored.splitLines!.last, 4500),
            ])
              {...line.toJson(), 'amount_cents': cents},
          ],
        }),
      ],
    );
    expect(await app.pay(id: sent), {
      'partner': 45,
      'editor': 5,
      'payer': 'partner',
    });
  });
}
