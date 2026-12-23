import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/intl.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/models/parsed_expense.dart';
import 'package:moneko/features/home/presentation/state/user_categories_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/home/presentation/widgets/unified_transaction_sheet.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:moneko/shared/widgets/moneko_disclosure_row.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'owner@example.com');
}

/// The saved row is what is checked; nothing is sent.
class _PausedDrainer extends MobileOutboxDrainer {
  _PausedDrainer() : super(() => throw UnimplementedError());

  @override
  Future<int> drain({int maxMutations = 20}) async => 0;
}

final _zone = StateProvider<String?>((ref) => null);

// Run under TZ=Asia/Tokyo and TZ=America/Los_Angeles: the device zone is then
// a different day or clock from the profile zones used here.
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
      httpClient: MockClient(
        (request) async => http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        ),
      ),
    );
  });

  Future<(ProviderContainer, MonekoDatabase)> open(
    WidgetTester tester, {
    String? zone,
    ExpenseEntry? existing,
  }) async {
    tester.view.physicalSize = const Size(800, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_Auth.new),
        mobileOutboxDrainerProvider.overrideWith((ref) => _PausedDrainer()),
        _zone.overrideWith((ref) => zone),
        appPreferredTimezoneProvider.overrideWith((ref) => ref.watch(_zone)),
        localDatabaseProvider.overrideWith((ref) async => database),
        userCategoryListsProvider.overrideWith(
          (ref) async => const UserCategoryLists(
            expenseCategories: ['groceries', 'other'],
            incomeCategories: ['income', 'other'],
          ),
        ),
        sharedPreferencesProvider.overrideWithValue(
          await SharedPreferences.getInstance(),
        ),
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
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showUnifiedTransactionSheet(
                  context,
                  existingExpense: existing,
                  newExpense: existing != null
                      ? null
                      : ParsedExpense(
                          amount: 12,
                          category: 'other',
                          currency: 'USD',
                          currencySymbol: r'$',
                          // As the manual-entry actions open it.
                          date: effectiveToday(
                            preferredTimezone: container.read(
                              appPreferredTimezoneProvider,
                            ),
                          ),
                        ),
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
    return (container, database);
  }

  String rowValue(WidgetTester tester, String label) => tester
      .widgetList<MonekoDisclosureRow>(find.byType(MonekoDisclosureRow))
      .singleWhere((row) => row.label == label)
      .value;

  void expectDateAndTime(WidgetTester tester, DateTime wall) {
    expect(rowValue(tester, 'Date'), DateFormat.yMMMMd('en').format(wall));
    final context = tester.element(find.byType(MonekoDisclosureRow).first);
    // The clock may tick over a minute while the test runs.
    expect(
      [0, 1].map(
        (minutes) => TimeOfDay.fromDateTime(
          wall.subtract(Duration(minutes: minutes)),
        ).format(context),
      ),
      contains(rowValue(tester, 'Time')),
    );
  }

  Future<void> confirmPicker(WidgetTester tester, String label) async {
    final row = find.byWidgetPredicate(
      (widget) => widget is MonekoDisclosureRow && widget.label == label,
    );
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
  }

  Future<ExpenseEntry> save(WidgetTester tester, MonekoDatabase db) async {
    final confirm = find.descendant(
      of: find.byType(MonekoSheetConfirmButton),
      matching: find.byType(IconButton),
    );
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    await tester.pumpAndSettle(const Duration(seconds: 1));
    for (var attempt = 0; attempt < 50; attempt++) {
      final rows = await db.getRecentTransactions(
        userId: 'owner',
        householdId: null,
      );
      if (rows.isNotEmpty) {
        // Let the saved toast run out.
        await tester.pump(const Duration(minutes: 2));
        await tester.pumpAndSettle();
        return rows.single;
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    fail('the entry was not saved');
  }

  DateTime wallIn(String? zone) => effectiveNow(preferredTimezone: zone);

  testWidgets(
    'an untouched entry follows the profile zone once the profile loads',
    (tester) async {
      final (container, _) = await open(tester);
      // Not loaded: the device's date and time.
      expectDateAndTime(tester, DateTime.now());
      // Loaded without a zone (UTC), then zones 26 hours apart: never the
      // same date.
      for (final zone in ['UTC', 'UTC+14:00', 'UTC-12:00', 'Asia/Calcutta']) {
        container.read(_zone.notifier).state = zone;
        await tester.pumpAndSettle();
        expectDateAndTime(tester, wallIn(zone));
      }
      // Nothing was typed, so nothing is unsaved.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Open').hitTestable(), findsOneWidget);
    },
  );

  for (final (label, edited) in [('time', 'Time'), ('date', 'Date')]) {
    testWidgets(
      'an edited $label keeps the entry in the zone it was edited in',
      (tester) async {
        final (container, database) = await open(tester);
        final shown = DateTime.now();
        await confirmPicker(tester, edited);
        container.read(_zone.notifier).state = 'UTC+14:00';
        await tester.pumpAndSettle();
        expectDateAndTime(tester, shown);

        if (label == 'date') await confirmPicker(tester, 'Time');
        final saved = await save(tester, database);
        // Date and time are both the device's, so together they are now.
        expect(
          [saved.date.year, saved.date.month, saved.date.day],
          [shown.year, shown.month, shown.day],
        );
        expect(saved.createdAt.difference(shown).inMinutes.abs(), lessThan(3));
      },
    );
  }

  testWidgets('a zone that loads while a picker is open waits for it', (
    tester,
  ) async {
    final (container, database) = await open(tester, zone: 'UTC-12:00');
    final time = find.byWidgetPredicate(
      (widget) => widget is MonekoDisclosureRow && widget.label == 'Time',
    );
    Future<void> openPicker() async {
      await tester.ensureVisible(time);
      await tester.tap(time);
      await tester.pumpAndSettle();
    }

    // Closed without a choice: the new zone applies then.
    await openPicker();
    container.read(_zone.notifier).state = 'UTC+13:00';
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expectDateAndTime(tester, wallIn('UTC+13:00'));

    // A time chosen stays with the date it was chosen on.
    final shown = wallIn('UTC+13:00');
    await openPicker();
    container.read(_zone.notifier).state = 'UTC-12:00';
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expectDateAndTime(tester, shown);
    final saved = await save(tester, database);
    expect(saved.date.day, shown.day);
    expect(
      saved.createdAt.difference(DateTime.now()).inMinutes.abs(),
      lessThan(3),
    );
  });

  testWidgets('a loaded zone gives the saved date and time together', (
    tester,
  ) async {
    for (final zone in ['UTC', 'UTC+14:00', 'Pacific/Pago_Pago']) {
      final (_, database) = await open(tester, zone: zone);
      final wall = wallIn(zone);
      expectDateAndTime(tester, wall);
      await confirmPicker(tester, 'Time');
      final saved = await save(tester, database);
      expect(
        [saved.date.month, saved.date.day],
        [wall.month, wall.day],
        reason: zone,
      );
      expect(
        saved.createdAt.difference(DateTime.now()).inMinutes.abs(),
        lessThan(3),
        reason: zone,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
  });

  testWidgets(
    'a saved entry shows its time in the zone that loads, unchanged',
    (tester) async {
      final createdAt = DateTime.utc(2026, 12, 1, 20, 15);
      final (container, _) = await open(
        tester,
        existing: ExpenseEntry(
          id: 'saved',
          userId: 'owner',
          type: 'expense',
          amountCents: 1200,
          currency: 'USD',
          category: 'other',
          date: DateTime(2026, 12, 1),
          createdAt: createdAt,
        ),
      );
      final context = tester.element(find.byType(MonekoDisclosureRow).first);
      String time(DateTime wall) =>
          TimeOfDay.fromDateTime(wall).format(context);
      expect(rowValue(tester, 'Time'), time(createdAt.toLocal()));
      for (final (zone, hours) in [('UTC', 0), ('Asia/Bangkok', 7)]) {
        container.read(_zone.notifier).state = zone;
        await tester.pumpAndSettle();
        expect(
          rowValue(tester, 'Time'),
          time(createdAt.add(Duration(hours: hours))),
        );
      }
      // The re-derived time is not an edit.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Open').hitTestable(), findsOneWidget);
    },
  );
}
