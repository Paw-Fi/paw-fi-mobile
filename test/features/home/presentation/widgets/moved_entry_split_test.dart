import 'dart:async';
import 'dart:convert';

import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/transaction_edit_notifier.dart';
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
const _entry = '22222222-2222-4222-8222-222222222222';
const _group = '55555555-5555-4555-8555-555555555555';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'editor', email: 'e@example.com');
}

class _Repository extends Mock implements HouseholdRepository {}

class _Edit extends TransactionEditNotifier {
  _Edit(super.ref);

  Map<String, dynamic>? updates;
  Map<String, dynamic>? extraBody;

  @override
  Future<TransactionEditResult> updateExpense(
    String expenseId,
    Map<String, dynamic> updates, {
    Map<String, dynamic>? extraBody,
    ExpenseEntry? originalExpense,
    String? optimisticMerchantDomain,
  }) async {
    this.updates = updates;
    this.extraBody = extraBody;
    return TransactionEditResult.queued;
  }
}

final _date = DateTime(2026, 10, 3, 9);

Household _space(
  String id,
  String name, {
  bool autoSplit = true,
  Map<String, dynamic>? config,
}) => Household(
  id: id,
  name: name,
  ownerId: 'editor',
  currency: 'USD',
  autoSplitEnabled: autoSplit,
  autoSplitConfig: config,
  createdAt: _date,
  updatedAt: _date,
);

List<HouseholdMember> _members(String spaceId, List<String> ids) => [
  for (final id in ids)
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

Map<String, dynamic> _percent(Map<String, num> values) => {
  'splitType': 'percentage',
  'memberSplits': [
    for (final MapEntry(:key, :value) in values.entries)
      {'userId': key, 'percentage': value},
  ],
};

/// The form of an existing entry that is moved into the shared Space "Trip".
class _Form {
  _Form(this.tester, this.container, this.edit);

  final WidgetTester tester;
  final ProviderContainer container;
  final _Edit edit;

  AppLocalizations get l10n =>
      AppLocalizations.of(tester.element(find.text('Open')))!;

  Future<void> chooseSpace(String label, {bool settle = true}) async {
    final row = find.text(l10n.space);
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tap(find.text(label).last);
    if (settle) {
      await tester.pumpAndSettle(const Duration(milliseconds: 400));
    } else {
      await tester.pump(const Duration(seconds: 1));
    }
  }

  /// What the form says each member gets, by name.
  Map<String, String> get shown => _shown('${l10n.owes} ');

  /// The same for an income, of which nobody owes a part.
  Map<String, String> get shownIncome {
    expect(find.textContaining(l10n.owes), findsNothing);
    return _shown('');
  }

  Map<String, String> _shown(String label) {
    final editor = find.byType(CustomSplitEditor);
    final texts = tester
        .widgetList<Text>(
          find.descendant(of: editor, matching: find.byType(Text)),
        )
        .map((text) => text.data ?? '')
        .toList();
    return {
      for (final (index, text) in texts.indexed)
        if (text.startsWith('$label\$'))
          texts[index - 1]: text.substring(label.length),
    };
  }

  List<String> get values => tester
      .widgetList<TextField>(
        find.descendant(
          of: find.byType(CustomSplitEditor),
          matching: find.byType(TextField),
        ),
      )
      .map((field) => field.controller!.text)
      .toList();

  String? get payer => tester
      .widget<DropdownButton<String>>(
        find.descendant(
          of: find.byType(GroupSplitEditorSection),
          matching: find.byType(DropdownButton<String>),
        ),
      )
      .value;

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

  Future<void> tap(Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
  }

  Finder member(int index) => find
      .descendant(
        of: find.byType(CustomSplitEditor),
        matching: find.byType(TextField),
      )
      .at(index);

  /// Saves; what every list shows until the server answers, in cents.
  Future<Map<String, int?>?> save() async {
    final confirm = find.descendant(
      of: find.byType(MonekoSheetConfirmButton),
      matching: find.byType(IconButton),
    );
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final group = optimistic;
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
    return group == null
        ? null
        : {for (final line in group.splitLines!) line.userId: line.amountCents};
  }

  saved.ExpenseSplitGroup? get optimistic {
    final groups = [
      for (final MapEntry(:key, :value)
          in container.read(householdOptimisticSplitsProvider).entries)
        for (final group in value)
          if (group.expenseId == _entry) (key, group),
    ];
    if (groups.isEmpty) return null;
    expect(groups.single.$1, _trip);
    return groups.single.$2;
  }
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

  /// Opens an entry of 100.01 that [creator] added, in Personal or, with
  /// [previousPayer], split in the Space "Home".
  Future<_Form> open(
    WidgetTester tester, {
    required Household trip,
    Household? listedTrip,
    List<String> tripMembers = const ['partner', 'editor'],
    String creator = 'editor',
    String? previousPayer,
    String type = 'expense',
    Future<Household?>? settings,
    Future<void>? storedSplit,
    bool isStoredSplitRefused = false,
    bool isStoredSplitMissing = false,
    bool isOffline = false,
    bool hasCachedMembers = false,
  }) async {
    tester.view.physicalSize = const Size(800, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({
      if (hasCachedMembers)
        'households:members:v1:$_trip': jsonEncode({
          'state': {
            'items': [
              for (final member in _members(_trip, tripMembers))
                member.toJson(),
            ],
          },
        }),
    });
    final preferences = await SharedPreferences.getInstance();
    final home = _space(_home, 'Home');
    final spaces = [home, listedTrip ?? trip];
    final repository = _Repository();
    when(
      () => repository.getUserHouseholds('editor'),
    ).thenAnswer((_) async => spaces);
    when(() => repository.getHousehold(_trip)).thenAnswer((_) async {
      if (isOffline) throw http.ClientException('offline');
      return settings ?? trip;
    });
    when(() => repository.getHouseholdMembers(any())).thenAnswer((call) async {
      if (isOffline) throw http.ClientException('offline');
      return call.positionalArguments.single == _home
          ? _members(_home, ['editor', 'partner', 'gone'])
          : _members(_trip, tripMembers);
    });
    final split = saved.ExpenseSplitGroup(
      id: _group,
      householdId: _home,
      expenseId: _entry,
      payerUserId: previousPayer ?? '',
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
    when(() => repository.getHouseholdSplits(householdId: _home)).thenAnswer((
      _,
    ) async {
      if (isStoredSplitRefused) throw http.ClientException('offline');
      return [if (!isStoredSplitMissing) split];
    });
    late _Edit edit;
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_Auth.new),
        sharedPreferencesProvider.overrideWithValue(preferences),
        householdRepositoryProvider.overrideWithValue(repository),
        preloadedUserHouseholdsProvider('editor').overrideWith((ref) => spaces),
        householdScopeProvider.overrideWithValue(
          const HouseholdScope(
            viewMode: ViewMode.personal,
            selected: SelectedHouseholdState(),
            portfolioHouseholdIds: {},
          ),
        ),
        walletsByCurrencyProvider.overrideWith((ref, query) async => []),
        householdSplitsProvider.overrideWith((ref, params) async* {
          await storedSplit;
          yield params.householdId == _home &&
                  !isStoredSplitRefused &&
                  !isStoredSplitMissing
              ? [split]
              : [];
        }),
        transactionEditProvider.overrideWith((ref) => edit = _Edit(ref)),
      ],
    );
    addTearDown(container.dispose);
    container.read(transactionEditProvider);
    final expense = ExpenseEntry(
      id: _entry,
      userId: creator,
      householdId: previousPayer == null ? null : _home,
      splitGroupId: previousPayer == null || isStoredSplitMissing
          ? null
          : _group,
      amountCents: 10001,
      currency: 'USD',
      category: 'coffee',
      date: _date,
      createdAt: _date,
      type: type,
    );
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
                  existingExpense: expense,
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    return _Form(tester, container, edit);
  }

  const trip = 'Trip · Shared Space';
  final uneven = _space(
    _trip,
    'Trip',
    config: _percent({'editor': 66.67, 'partner': 33.33}),
  );

  for (final type in ['expense', 'income']) {
    testWidgets('an $type moved into a Space shows its default split', (
      tester,
    ) async {
      final form = await open(tester, trip: uneven, type: type);
      await form.chooseSpace(trip);
      expect(form.values, ['33.33', '66.67']);
      expect(type == 'income' ? form.shownIncome : form.shown, {
        'partner': r'$33.33',
        'editor': r'$66.68',
      });
      expect(form.payer, 'editor');

      final optimistic = await form.save();
      expect(form.edit.updates?['household_id'], _trip);
      expect(form.edit.updates?['payer_user_id'], 'editor');
      expect(
        form.edit.extraBody?.containsKey('customSplits') ?? false,
        isFalse,
        reason: 'the server applies the default of the day it is sent',
      );
      expect(optimistic, {'editor': 6668, 'partner': 3333});
    });
  }

  testWidgets('without a saved default the current members share equally', (
    tester,
  ) async {
    final form = await open(
      tester,
      trip: _space(_trip, 'Trip'),
      tripMembers: ['partner', 'editor', 'new'],
    );
    await form.chooseSpace(trip);
    // 100.01 = 3 x 33.33 + 2 cents, which the first ID takes.
    expect(form.shown, {
      'partner': r'$33.33',
      'editor': r'$33.35',
      'new': r'$33.33',
    });
    expect(form.values, ['33.33', '33.35', '33.33']);
    expect(await form.save(), {'editor': 3335, 'partner': 3333, 'new': 3333});
    expect(form.edit.extraBody?.containsKey('customSplits') ?? false, isFalse);
  });

  testWidgets('the settings are read again, with a skeleton until then', (
    tester,
  ) async {
    final settings = Completer<Household?>();
    final form = await open(
      tester,
      trip: uneven,
      listedTrip: _space(_trip, 'Trip', config: _percent({'editor': 100})),
      settings: settings.future,
    );
    await form.chooseSpace(trip, settle: false);
    expect(find.byType(CustomSplitEditor), findsNothing);
    expect(find.bySemanticsLabel(form.l10n.loadingSavedSplit), findsOneWidget);
    settings.complete(uneven);
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    expect(form.shown, {'partner': r'$33.33', 'editor': r'$66.68'});
    await form.save();
  });

  testWidgets('a changed default split is saved as shown', (tester) async {
    final form = await open(tester, trip: uneven);
    await form.chooseSpace(trip);
    await form.type(form.member(0), '45');
    expect(form.shown, {'partner': r'$45', 'editor': r'$55.01'});
    final optimistic = await form.save();
    expect(form.edit.extraBody?['customSplits'], {
      'splitType': 'percentage',
      'memberSplits': [
        {'userId': 'partner', 'percentage': 45},
        {'userId': 'editor', 'percentage': 55},
      ],
    });
    expect(form.edit.extraBody?['payerUserId'], 'editor');
    expect(optimistic, {'editor': 5501, 'partner': 4500});
  });

  testWidgets('a member taken out right before saving owes nothing', (
    tester,
  ) async {
    final form = await open(tester, trip: uneven);
    await form.chooseSpace(trip);
    await tester.ensureVisible(form.member(0));
    await tester.pumpAndSettle();
    await tester.tap(
      find
          .descendant(
            of: find.byType(CustomSplitEditor),
            matching: find.byType(AdaptiveCheckbox),
          )
          .first,
    );
    final optimistic = await form.save();
    expect(form.edit.extraBody?['customSplits'], {
      'splitType': 'percentage',
      'memberSplits': [
        {'userId': 'partner', 'percentage': 0},
        {'userId': 'editor', 'percentage': 100},
      ],
    });
    expect(optimistic, {'editor': 10001});
  });

  testWidgets('another split type does not start the editor again', (
    tester,
  ) async {
    final form = await open(tester, trip: uneven, previousPayer: 'editor');
    final editor = find.byType(CustomSplitEditor);
    final state = tester.state(editor);
    await form.tap(find.text('Percent').last);
    expect(tester.state(editor), same(state));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('a default changed into equal parts is saved as equal', (
    tester,
  ) async {
    final form = await open(tester, trip: uneven);
    await form.chooseSpace(trip);
    await form.type(form.member(0), '50');
    expect(form.shown, {'partner': r'$50', 'editor': r'$50.01'});
    final optimistic = await form.save();
    expect(form.edit.extraBody?['customSplits'], {
      'splitType': 'equal',
      'memberSplits': [
        {'userId': 'partner'},
        {'userId': 'editor'},
      ],
    });
    expect(optimistic, {'editor': 5001, 'partner': 5000});
  });

  testWidgets('the default split follows the amount until it is changed', (
    tester,
  ) async {
    final form = await open(tester, trip: uneven);
    await form.chooseSpace(trip);
    await form.type(find.textContaining('100.01').first, '10');
    expect(form.shown, {'partner': r'$3.33', 'editor': r'$6.67'});
    await form.tap(find.text(form.l10n.amount).last);
    await form.type(form.member(0), '4');
    expect(form.shown, {'partner': r'$4', 'editor': r'$6'});
    await form.type(find.textContaining('10').first, '20');
    expect(form.shown, {'partner': r'$8', 'editor': r'$12'});
    expect(await form.save(), {'editor': 1200, 'partner': 800});
    expect(form.edit.updates?['amount_cents'], 2000);
    expect(form.edit.extraBody?['customSplits'], {
      'splitType': 'amount',
      'memberSplits': [
        {'userId': 'partner', 'amount': 8},
        {'userId': 'editor', 'amount': 12},
      ],
    });
  });

  testWidgets('a stored split that loads after the move does not replace it', (
    tester,
  ) async {
    final storedSplit = Completer<void>();
    final form = await open(
      tester,
      trip: uneven,
      previousPayer: 'partner',
      storedSplit: storedSplit.future,
    );
    await form.chooseSpace(trip);
    expect(find.byType(CustomSplitEditor), findsNothing);
    storedSplit.complete();
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    expect(form.shown, {'partner': r'$33.33', 'editor': r'$66.68'});
    expect(form.payer, 'partner');
    expect(await form.save(), {'editor': 6668, 'partner': 3333});
    expect(form.edit.extraBody?.containsKey('customSplits') ?? false, isFalse);
  });

  testWidgets('without automatic splitting it stays unsplit until asked', (
    tester,
  ) async {
    final off = _space(
      _trip,
      'Trip',
      autoSplit: false,
      config: _percent({'editor': 66.67, 'partner': 33.33}),
    );
    var form = await open(tester, trip: off, previousPayer: 'partner');
    await form.chooseSpace(trip);
    expect(find.byType(CustomSplitEditor), findsNothing);
    expect(find.text(form.l10n.createSplit), findsOneWidget);
    expect(await form.save(), isNull);
    expect(form.edit.updates?['household_id'], _trip);
    expect(form.edit.extraBody?.containsKey('customSplits') ?? false, isFalse);

    form = await open(tester, trip: off);
    await form.chooseSpace(trip);
    await form.tap(find.text(form.l10n.createSplit));
    expect(form.shown, {'partner': r'$50', 'editor': r'$50.01'});
    expect(await form.save(), {'editor': 5001, 'partner': 5000});
    expect((form.edit.extraBody?['customSplits'] as Map)['splitType'], 'equal');
  });

  for (final (name, members, payer) in [
    ('who paid before stays', ['editor', 'creator', 'partner'], 'partner'),
    ('its creator, if who paid is not there', ['editor', 'creator'], 'creator'),
    ('whoever moves it, if neither is there', ['zoe', 'editor'], 'editor'),
  ]) {
    testWidgets('Space to Space, the payer is $name', (tester) async {
      final form = await open(
        tester,
        trip: _space(_trip, 'Trip'),
        tripMembers: members,
        creator: 'creator',
        previousPayer: 'partner',
      );
      await form.chooseSpace(trip);
      expect(form.payer, payer);
      expect(form.shown.keys, members);
      await form.save();
      expect(form.edit.updates?['payer_user_id'], payer);
      expect(
        form.edit.extraBody?.containsKey('customSplits') ?? false,
        isFalse,
      );
    });
  }

  testWidgets('saved while the stored split loads, the server says who paid', (
    tester,
  ) async {
    final storedSplit = Completer<void>();
    final form = await open(
      tester,
      trip: uneven,
      tripMembers: ['editor', 'creator', 'partner'],
      creator: 'creator',
      previousPayer: 'partner',
      storedSplit: storedSplit.future,
    );
    await form.chooseSpace(trip, settle: false);
    expect(await form.save(), isNull, reason: 'no debt is made up');
    expect(form.edit.updates?['household_id'], _trip);
    expect(form.edit.updates?.containsKey('payer_user_id'), isFalse);
    expect(form.edit.updates?.containsKey('payerUserId'), isFalse);
    storedSplit.complete();
  });

  for (final change in ['nothing', 'the split', 'the payer']) {
    testWidgets(
      'the stored split cannot be read: nobody is shown as the payer, and '
      '$change is changed',
      (tester) async {
        final form = await open(
          tester,
          trip: uneven,
          tripMembers: ['editor', 'creator', 'partner'],
          creator: 'creator',
          previousPayer: 'partner',
          isStoredSplitRefused: true,
        );
        await form.chooseSpace(trip);
        expect(form.payer, isNull);
        expect(find.text(form.l10n.unknownMember), findsOneWidget);
        if (change == 'the split') await form.type(form.member(0), '45');
        if (change == 'the payer') {
          await form.tap(find.byType(DropdownButton<String>));
          await tester.tap(find.text('creator').last);
          await tester.pumpAndSettle(const Duration(milliseconds: 400));
          expect(form.payer, 'creator');
        }
        final optimistic = await form.save();
        final payer = change == 'the payer' ? 'creator' : null;
        expect(optimistic, payer == null ? isNull : isNotNull);
        expect(form.edit.updates?['payer_user_id'], payer);
        expect(form.edit.extraBody?['payerUserId'], isNull);
        expect(
          form.edit.extraBody?.containsKey('customSplits') ?? false,
          change == 'the split',
        );
      },
    );
  }

  testWidgets('an entry of a Space without a split was paid by its creator', (
    tester,
  ) async {
    final form = await open(
      tester,
      trip: uneven,
      tripMembers: ['editor', 'creator', 'partner'],
      creator: 'creator',
      previousPayer: 'partner',
      isStoredSplitMissing: true,
    );
    await form.chooseSpace(trip);
    expect(form.payer, 'creator');
    await form.save();
    expect(form.edit.updates?['payer_user_id'], 'creator');
  });

  testWidgets('back in its own Space the stored split is shown and kept', (
    tester,
  ) async {
    final form = await open(tester, trip: uneven, previousPayer: 'partner');
    final before = form.shown;
    expect(before['partner'], r'$99.91');
    await form.chooseSpace(trip);
    expect(form.shown, {'partner': r'$33.33', 'editor': r'$66.68'});
    await form.chooseSpace('Home · Shared Space');
    expect(form.shown, before);
    expect(form.payer, 'partner');
    await form.save();
    expect(form.edit.updates, isNull, reason: 'nothing changed');
  });

  for (final hasCachedMembers in [true, false]) {
    testWidgets(
      'offline, with${hasCachedMembers ? '' : 'out'} the members last read',
      (tester) async {
        final form = await open(
          tester,
          trip: uneven,
          creator: 'someone',
          isOffline: true,
          hasCachedMembers: hasCachedMembers,
        );
        await form.chooseSpace(trip);
        if (hasCachedMembers) {
          expect(form.shown, {'partner': r'$33.33', 'editor': r'$66.68'});
          expect(form.payer, 'editor');
        } else {
          expect(find.byType(CustomSplitEditor), findsNothing);
          expect(
            find.textContaining(form.l10n.errorLoadingMembers),
            findsOneWidget,
          );
        }
        final optimistic = await form.save();
        expect(
          optimistic,
          hasCachedMembers ? {'editor': 6668, 'partner': 3333} : isNull,
        );
        expect(form.edit.updates?['household_id'], _trip);
        // Unknown members: the server decides who paid.
        expect(
          form.edit.updates?['payer_user_id'],
          hasCachedMembers ? 'editor' : isNull,
        );
      },
    );
  }

  testWidgets('a saved default the server cannot read is not made up', (
    tester,
  ) async {
    final form = await open(
      tester,
      trip: _space(_trip, 'Trip', config: const {'splitType': 'percentage'}),
    );
    await form.chooseSpace(trip);
    expect(find.byType(CustomSplitEditor), findsNothing);
    expect(find.text(form.l10n.errorLoadingSplits), findsOneWidget);
    expect(await form.save(), isNull);
  });
}
