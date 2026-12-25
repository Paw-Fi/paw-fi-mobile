import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:moneko/features/home/presentation/state/user_categories_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/home/presentation/widgets/custom_split_sheet.dart';
import 'package:moneko/features/home/presentation/widgets/unified_transaction_sheet.dart';
import 'package:moneko/features/households/domain/entities/expense_split.dart'
    as saved;
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/providers/household_optimistic_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/calculator_keypad.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _home = '11111111-1111-4111-8111-111111111111';
const _trip = '33333333-3333-4333-8333-333333333333';
const _club = '44444444-4444-4444-8444-444444444444';
const _entry = '22222222-2222-4222-8222-222222222222';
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

/// "Trip" splits by its own default, "Club" not at all.
final _spaces = [
  for (final (id, name) in [(_home, 'Home'), (_trip, 'Trip'), (_club, 'Club')])
    Household(
      id: id,
      name: name,
      ownerId: 'editor',
      currency: 'USD',
      autoSplitEnabled: id != _club,
      autoSplitConfig: id != _trip
          ? null
          : {
              'splitType': 'percentage',
              'memberSplits': [
                {'userId': 'editor', 'percentage': 66.67},
                {'userId': 'partner', 'percentage': 33.33},
              ],
            },
      createdAt: _date,
      updatedAt: _date,
    ),
];

List<HouseholdMember> _members(String spaceId) => [
  for (final id in ['partner', 'editor'])
    HouseholdMember(
      id: 'member-$id',
      householdId: spaceId,
      userId: id,
      userName: id,
      role: id == 'editor' ? HouseholdRole.owner : HouseholdRole.member,
      joinedAt: _date,
      createdAt: _date,
      updatedAt: _date,
    ),
];

/// The split of 100.01 the server holds for an entry of the Space "Home".
final _stored = saved.ExpenseSplitGroup(
  id: _group,
  householdId: _home,
  expenseId: _entry,
  payerUserId: 'partner',
  splitType: saved.SplitType.amount,
  currency: 'USD',
  totalAmountCents: 10001,
  createdAt: _date,
  updatedAt: _date,
  splitLines: [
    for (final (id, cents) in [('editor', 10), ('partner', 9991)])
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

/// The split of 90.00 in thirds the server holds for that entry. "gone" is not
/// in the Space any more; with a deleted account the server lost that part too.
saved.ExpenseSplitGroup _thirds(
  saved.SplitType type, {
  required bool isAccountDeleted,
  required String payer,
}) => saved.ExpenseSplitGroup(
  id: _group,
  householdId: _home,
  expenseId: _entry,
  payerUserId: payer,
  splitType: type,
  currency: 'USD',
  totalAmountCents: 9000,
  createdAt: _date,
  updatedAt: _date,
  splitLines: [
    for (final id in ['editor', 'partner', if (!isAccountDeleted) 'gone'])
      saved.ExpenseSplitLine(
        id: 'line-$id',
        splitGroupId: _group,
        userId: id,
        amountCents: 3000,
        percentage: type == saved.SplitType.percentage ? 33.33 : null,
        shares: type == saved.SplitType.shares ? 1 : null,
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
      AppLocalizations.of(tester.element(find.text('Open')))!;

  Future<void> openEntry([String id = _entry]) async {
    await pumpForm(id);
    await tester.tap(find.text('Open'));
    await settle();
  }

  Future<void> pumpForm([String id = _entry]) async {
    final stored = await database.getTransactionByIdOrClientRecordId(id);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showUnifiedTransactionSheet(
                  context,
                  existingExpense: stored,
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> chooseSpace(String label) async {
    final row = find.text(l10n.space);
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tap(find.text(label).last);
    await settle();
  }

  /// What the form says each member owes, by name.
  Map<String, String> get shown {
    final texts = tester
        .widgetList<Text>(
          find.descendant(
            of: find.byType(CustomSplitEditor),
            matching: find.byType(Text),
          ),
        )
        .map((text) => text.data ?? '')
        .toList();
    final label = '${l10n.owes} \$';
    return {
      for (final (index, text) in texts.indexed)
        if (text.startsWith(label))
          texts[index - 1]: text.substring(label.length),
    };
  }

  String? get payer => tester
      .widget<DropdownButton<String>>(
        find.descendant(
          of: find.byType(GroupSplitEditorSection),
          matching: find.byType(DropdownButton<String>),
        ),
      )
      .value;

  Finder part(int index) => find
      .descendant(
        of: find.byType(CustomSplitEditor),
        matching: find.byType(TextField),
      )
      .at(index);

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
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
  }

  Future<void> save() async {
    final confirm = find.descendant(
      of: find.byType(MonekoSheetConfirmButton),
      matching: find.byType(IconButton),
    );
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    await tester.pump();
    await tester.pump(const Duration(seconds: 10));
    await close();
  }

  /// The splits are read from the preferences and the database first.
  Future<void> settle() async {
    for (var i = 0; i < 4; i++) {
      await tester.pumpAndSettle(const Duration(milliseconds: 400));
    }
  }

  Future<void> close() async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  }

  /// The queued requests of the entry, oldest first.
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
      httpClient: MockClient(
        (_) async => http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        ),
      ),
    );
  });

  Future<_Session> start(
    WidgetTester tester,
    MonekoDatabase database, {
    saved.ExpenseSplitGroup? stored,
    bool isStoredSplitRefused = false,
    bool areMembersRefused = false,
    Duration splitDelay = Duration.zero,
  }) async {
    tester.view.physicalSize = const Size(800, 2200);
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
    when(() => repository.getHouseholdMembers(any())).thenAnswer((call) async {
      if (areMembersRefused) throw http.ClientException('offline');
      return _members(call.positionalArguments.single as String);
    });
    when(
      () =>
          repository.getHouseholdSplits(householdId: any(named: 'householdId')),
    ).thenAnswer((call) async {
      if (isStoredSplitRefused) throw http.ClientException('offline');
      if (splitDelay > Duration.zero) await Future<void>.delayed(splitDelay);
      return [
        if (call.namedArguments[#householdId] == _home) stored ?? _stored,
      ];
    });
    final preferences = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_Auth.new),
        appUserContactProvider.overrideWithValue(null),
        localDatabaseProvider.overrideWith((ref) async => database),
        mobileOutboxDrainerProvider.overrideWith((_) => _PausedDrainer()),
        userCategoryListsProvider.overrideWith(
          (ref) async => const UserCategoryLists(
            expenseCategories: ['coffee', 'other'],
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
        walletsByCurrencyProvider.overrideWith((ref, query) async => []),
        networkReachabilityProvider.overrideWith((ref) => Stream.value(true)),
      ],
    );
    addTearDown(container.dispose);
    // As in the app: the shell watches the connection, and what is listed
    // comes from the open database.
    container.listen(networkReachabilityProvider, (_, _) {});
    await container.read(localDatabaseProvider.future);
    await tester.pump();
    return _Session(tester, database, container);
  }

  Future<MonekoDatabase> databaseWith({
    required bool isInSpace,
    int amountCents = 10001,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    await database.upsertTransactions([
      ExpenseEntry(
        id: _entry,
        userId: 'editor',
        householdId: isInSpace ? _home : null,
        splitGroupId: isInSpace ? _group : null,
        amountCents: amountCents,
        currency: 'USD',
        category: 'coffee',
        date: _date,
        createdAt: _date,
        type: 'expense',
      ),
    ]);
    return database;
  }

  const trip = 'Trip · Shared Space';

  for (final isRestarted in [false, true]) {
    final when = isRestarted ? 'after a restart' : 'in the same session';

    for (final (origin, isInSpace, payer) in [
      ('Personal', false, 'editor'),
      ('another Space', true, 'partner'),
    ]) {
      testWidgets(
        'an entry whose move from $origin waits keeps its split, $when',
        (tester) async {
          final database = await databaseWith(isInSpace: isInSpace);
          var app = await start(tester, database);
          await app.openEntry();
          await app.chooseSpace(trip);
          await app.type(app.part(0), '45');
          await app.save();

          if (isRestarted) app = await start(tester, database);
          await app.openEntry();
          expect(app.shown, {'partner': '45', 'editor': '55.01'});
          expect(app.payer, payer);

          // The server has a split by the time this one arrives.
          await app.type(app.part(0), '20');
          await app.save();
          final request = (await app.queued).last;
          expect(request['updates'], isEmpty);
          expect(request['extraBody'], {
            'reSplitRequested': true,
            'splitUpdate': {
              'splitType': 'amount',
              'memberSplits': [
                {'userId': 'partner', 'amount': 20.0},
                {'userId': 'editor', 'amount': 80.01},
              ],
            },
          });
        },
      );
    }

    testWidgets('a move that waits shows the default split it gets, $when', (
      tester,
    ) async {
      final database = await databaseWith(isInSpace: true);
      var app = await start(tester, database);
      await app.openEntry();
      await app.chooseSpace(trip);
      await app.save();
      expect((await app.queued).single['extraBody'], isNull);

      if (isRestarted) app = await start(tester, database);
      await app.openEntry();
      expect(app.shown, {'partner': '33.33', 'editor': '66.68'});
      expect(app.payer, 'partner');
      await app.close();
    });

    testWidgets('a move that waits stays unsplit where none is made, $when', (
      tester,
    ) async {
      final database = await databaseWith(isInSpace: true);
      var app = await start(tester, database);
      await app.openEntry();
      await app.chooseSpace('Club · Shared Space');
      await app.save();

      if (isRestarted) app = await start(tester, database);
      await app.openEntry();
      expect(find.byType(CustomSplitEditor), findsNothing);
      expect(find.text(app.l10n.notYetSplitBanner), findsOneWidget);

      await tester.tap(find.text(app.l10n.createSplit));
      await app.settle();
      await app.type(app.part(0), '20');
      await app.save();
      expect((await app.queued).last['extraBody'], {
        'householdId': _club,
        'isPortfolio': false,
        'customSplits': {
          'splitType': 'amount',
          'memberSplits': [
            {'userId': 'partner', 'amount': 20.0},
            {'userId': 'editor', 'amount': 80.01},
          ],
        },
        'payerUserId': 'editor',
      });

      if (isRestarted) app = await start(tester, database);
      await app.openEntry();
      expect(app.shown, {'partner': '20', 'editor': '80.01'});
      await app.close();
    });

    testWidgets('a changed split that waits is the one shown, $when', (
      tester,
    ) async {
      final database = await databaseWith(isInSpace: true);
      var app = await start(tester, database);
      await app.openEntry();
      expect(app.shown, {'partner': '99.91', 'editor': '0.10'});
      await app.type(app.part(0), '25');
      await app.save();

      if (isRestarted) app = await start(tester, database);
      await app.openEntry();
      expect(app.shown, {'partner': '25', 'editor': '75.01'});
      expect(app.payer, 'partner');
      await app.type(find.textContaining('100.01').first, '10');
      await app.save();

      if (isRestarted) app = await start(tester, database);
      await app.openEntry();
      expect(app.shown, {'partner': '2.50', 'editor': '7.50'});
      await app.close();
    });
  }

  /// What each person owes of the entry as the app counts it, and who paid.
  Future<Map<String, Object?>> counted(_Session app) async {
    final split = await app.container.read(
      storedExpenseSplitProvider((
        householdId: _home,
        expenseId: _entry,
        splitGroupId: _group,
      )).future,
    );
    return {
      for (final line in split!.splitLines!) line.userId: line.amountCents,
      'payer': split.payerUserId,
    };
  }

  for (final type in saved.SplitType.values) {
    for (final (who, isAccountDeleted, payer) in [
      ('a member left', false, 'partner'),
      ('an account was deleted', true, 'partner'),
      ('who paid left', false, 'gone'),
    ]) {
      testWidgets('only a new amount: the server scales the split it has after '
          '$who (${type.name})', (tester) async {
        final database = await databaseWith(isInSpace: true, amountCents: 9000);
        final stored = _thirds(
          type,
          isAccountDeleted: isAccountDeleted,
          payer: payer,
        );
        var app = await start(tester, database, stored: stored);
        await app.openEntry();
        expect(app.shown, {'partner': '30', 'editor': '30'});
        await app.type(find.textContaining('90').first, '120');
        expect(app.shown, {'partner': '60', 'editor': '60'});
        expect(find.byIcon(Icons.error_outline), findsNothing);
        await app.save();

        final kept = isAccountDeleted
            ? {'editor': 6000, 'partner': 6000}
            : {'editor': 4000, 'gone': 4000, 'partner': 4000};
        final request = (await app.queued).single;
        expect(request['updates'], {'amount_cents': 12000});
        expect(request['extraBody'], {
          'reSplitRequested': false,
          'splitUpdate': {
            'splitType': 'amount',
            'memberSplits': [
              for (final MapEntry(:key, :value) in kept.entries)
                {'userId': key, 'amount': value / 100},
            ],
          },
        });
        final waiting = app.container
            .read(householdOptimisticSplitsProvider)[_home]!
            .single;
        expect(waiting.payerUserId, payer);
        expect({
          for (final line in waiting.splitLines!) line.userId: line.amountCents,
        }, kept);

        app = await start(tester, database, stored: stored);
        expect(await counted(app), {...kept, 'payer': payer});
        await app.close();
      });
    }
  }

  testWidgets('a part changed by hand after a member left is sent as shown', (
    tester,
  ) async {
    final database = await databaseWith(isInSpace: true, amountCents: 9000);
    final app = await start(
      tester,
      database,
      stored: _thirds(
        saved.SplitType.equal,
        isAccountDeleted: false,
        payer: 'partner',
      ),
    );
    await app.openEntry();
    await app.type(find.textContaining('90').first, '120');
    await app.type(app.part(0), '50');
    await app.save();
    expect((await app.queued).single['extraBody'], {
      'reSplitRequested': true,
      'splitUpdate': {
        'splitType': 'amount',
        'memberSplits': [
          {'userId': 'partner', 'amount': 50.0},
          {'userId': 'editor', 'amount': 70.0},
        ],
      },
    });
  });

  testWidgets('a new amount of an entry whose create waits is no new split', (
    tester,
  ) async {
    final database = await databaseWith(isInSpace: false);
    await database.writeOptimisticTransaction(
      entry: ExpenseEntry(
        id: 'created',
        userId: 'editor',
        householdId: _home,
        splitGroupId: 'optimistic_split_created',
        amountCents: 9000,
        currency: 'USD',
        category: 'coffee',
        date: _date,
        createdAt: _date,
        type: 'expense',
      ),
      clientMutationId: 'create',
      operation: 'create',
      payload: {
        'functionName': 'save-expense',
        'requestBody': {
          'userId': 'editor',
          'householdId': _home,
          'customSplits': {
            'splitType': 'percentage',
            'memberSplits': [
              {'userId': 'partner', 'percentage': 25},
              {'userId': 'editor', 'percentage': 75},
            ],
          },
          'payerUserId': 'partner',
        },
      },
    );
    var app = await start(tester, database);
    await app.openEntry('created');
    expect(app.shown, {'partner': '22.50', 'editor': '67.50'});
    await app.type(find.textContaining('90').first, '120');
    await app.save();
    final edit = (await app.queued).last;
    expect(edit['updates'], {'amount_cents': 12000});
    expect((edit['extraBody'] as Map)['reSplitRequested'], isFalse);

    app = await start(tester, database);
    await app.openEntry('created');
    expect(app.shown, {'partner': '30', 'editor': '90'});
    expect(app.payer, 'partner');
    await app.close();
  });

  testWidgets('a payment that waits keeps its equal parts after a restart', (
    tester,
  ) async {
    final database = await databaseWith(isInSpace: true);
    await database.writeOptimisticTransaction(
      entry: ExpenseEntry(
        id: 'payment',
        userId: 'editor',
        householdId: _home,
        splitGroupId: 'optimistic_split_payment',
        amountCents: 10002,
        currency: 'USD',
        category: 'coffee',
        date: _date,
        createdAt: _date,
        type: 'expense',
        parentRecurringId: 'series',
        scheduledOccurrenceDate: _date,
        recurringConfirmedAt: _date,
        recurringConfirmationSource: 'user',
      ),
      clientMutationId: 'confirm',
      operation: localRecurringOccurrenceConfirmationMutationOperation,
      payload: {
        'requestBody': {
          'userId': 'editor',
          'recurringId': 'series',
          'amount': 100.02,
          'customSplits': {
            'splitType': 'amount',
            'memberSplits': [
              {'userId': 'editor', 'amount': 50.01},
              {'userId': 'partner', 'amount': 50.01},
            ],
          },
          'payerUserId': 'partner',
        },
      },
    );
    final app = await start(tester, database);
    await app.openEntry('payment');
    expect(find.text(app.l10n.errorLoadingSplits), findsNothing);
    expect(app.shown, {'partner': '50.01', 'editor': '50.01'});
    expect(app.payer, 'partner');
    await app.close();
  });

  testWidgets('who pays a move that waits is not made up when unknown', (
    tester,
  ) async {
    final database = await databaseWith(isInSpace: false);
    var app = await start(tester, database, areMembersRefused: true);
    await app.openEntry();
    await app.chooseSpace(trip);
    await app.save();
    expect((await app.queued).single['updates'], {'household_id': _trip});

    app = await start(tester, database);
    await app.openEntry();
    expect(find.text(app.l10n.notYetSplitBanner), findsNothing);
    expect(find.text(app.l10n.errorLoadingSplits), findsOneWidget);
    await app.type(find.textContaining('100.01').first, '10');
    await app.save();
    expect((await app.queued).last['updates'], {'amount_cents': 1000});
    expect((await app.queued).last['extraBody'], isNull);
  });

  testWidgets('a stored split that cannot be read is not made up', (
    tester,
  ) async {
    final database = await databaseWith(isInSpace: true);
    final app = await start(tester, database, isStoredSplitRefused: true);
    await app.openEntry();
    expect(find.byType(CustomSplitEditor), findsNothing);
    expect(find.text(app.l10n.errorLoadingSplits), findsOneWidget);
    await app.save();
    expect(await app.queued, isEmpty);
  });

  testWidgets('a sync while an entry opens does not leave its split loading', (
    tester,
  ) async {
    final database = await databaseWith(isInSpace: true);
    final app = await start(
      tester,
      database,
      splitDelay: const Duration(milliseconds: 600),
    );
    await app.pumpForm();
    await tester.tap(find.text('Open'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.bySemanticsLabel(app.l10n.loadingSavedSplit), findsOneWidget);
    app.container.read(transactionsFeedRefreshSignalProvider.notifier).state++;
    await tester.pump(const Duration(seconds: 1));
    await app.settle();
    expect(app.shown, {'partner': '99.91', 'editor': '0.10'});
    await app.close();
  });
}
