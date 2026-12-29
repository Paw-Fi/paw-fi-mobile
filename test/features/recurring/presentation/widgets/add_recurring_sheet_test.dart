import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:moneko/features/recurring/presentation/widgets/add_recurring_sheet.dart';
import 'package:moneko/features/home/presentation/widgets/custom_split_sheet.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/domain/entities/expense_split.dart'
    as household_split;
import 'package:moneko/features/households/domain/entities/shared_budget.dart';
import 'package:moneko/features/households/domain/entities/household_summary.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/home/presentation/state/user_categories_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_auth_headers_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/calculator_keypad.dart';
import 'package:moneko/shared/widgets/moneko_disclosure_row.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:moneko/features/recurring/presentation/recurring_space_l10n.dart';

class _TestRecurringSaveNotifier extends RecurringTransactionSaveNotifier {
  _TestRecurringSaveNotifier(Ref ref) : super(ref);

  bool updateCalled = false;
  Map<String, dynamic>? lastUpdateArgs;
  final created = <(String, bool)>[];
  final createdSplitTypes = <SplitType?>[];
  final createdWallets = <(String?, bool)>[];

  @override
  Future<RecurringTransaction?> saveRecurringExpense({
    bool isRecurringReminder = false,
    int? occurrenceCount,
    required String userId,
    required double amount,
    required String category,
    required String currency,
    bool currencyIsFallback = false,
    required DateTime startDate,
    required String frequency,
    DateTime? endDate,
    String? dueTime,
    int? interval,
    String? description,
    String? merchant,
    String? merchantId,
    String? merchantDomain,
    String? merchantStructuredName,
    bool? hasReminder,
    int? reminderValue,
    String? reminderUnit,
    String ownerType = 'me',
    String privacyScope = 'full',
    String? householdId,
    SplitType? customSplitType,
    List<MemberSplit>? customSplits,
    String? payerUserId,
    String? accountId,
    bool isWalletKnown = true,
  }) async {
    created.add((currency, currencyIsFallback));
    createdWallets.add((accountId, isWalletKnown));
    createdSplitTypes.add(customSplitType);
    return null;
  }

  @override
  Future<RecurringTransaction?> updateRecurringExpense({
    RecurringTransaction? originalTransaction,
    int? occurrenceCount,
    bool? isRecurringReminder,
    required String userId,
    required String expenseId,
    required double amount,
    required String category,
    required String currency,
    required DateTime startDate,
    required String frequency,
    String? dueTime,
    DateTime? endDate,
    int? interval,
    String? description,
    String? merchant,
    String? merchantId,
    String? merchantDomain,
    String? merchantStructuredName,
    bool? hasReminder,
    int? reminderValue,
    String? reminderUnit,
    String ownerType = 'me',
    String privacyScope = 'full',
    String? householdId,
    String? previousHouseholdId,
    SplitType? customSplitType,
    List<MemberSplit>? customSplits,
    String? payerUserId,
    bool createSplitGroup = false,
    bool reSplitRequested = false,
    String? accountId,
  }) async {
    updateCalled = true;
    lastUpdateArgs = {
      'isRecurringReminder': isRecurringReminder,
      'occurrenceCount': occurrenceCount,
      'userId': userId,
      'expenseId': expenseId,
      'amount': amount,
      'category': category,
      'currency': currency,
      'startDate': startDate,
      'frequency': frequency,
      'dueTime': dueTime,
      'endDate': endDate,
      'interval': interval,
      'description': description,
      'merchant': merchant,
      'merchantId': merchantId,
      'merchantDomain': merchantDomain,
      'merchantStructuredName': merchantStructuredName,
      'hasReminder': hasReminder,
      'reminderValue': reminderValue,
      'reminderUnit': reminderUnit,
      'ownerType': ownerType,
      'privacyScope': privacyScope,
      'householdId': householdId,
      'previousHouseholdId': previousHouseholdId,
      'customSplitType': customSplitType,
      'customSplits': customSplits,
      'payerUserId': payerUserId,
      'createSplitGroup': createSplitGroup,
      'reSplitRequested': reSplitRequested,
      'accountId': accountId,
    };
    return RecurringTransaction(
      id: expenseId,
      date: startDate,
      category: category,
      description: description,
      source: null,
      amount: amount,
      currency: currency,
      ownerType: ownerType,
      privacyScope: privacyScope,
      householdId: householdId,
      payerUserId: payerUserId,
      recurrenceRule: RecurrenceRule(
        frequency: frequency,
        anchorDate: startDate,
        interval: interval,
        endDate: endDate,
        dueTime: dueTime,
      ),
      type: 'expense',
      attachments: const [],
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 2),
    );
  }
}

class _MockAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'user_1', email: 'test@example.com');
}

Future<void> _tapUpdateRecurringButton(WidgetTester tester) async {
  final button = find.byType(MonekoSheetConfirmButton);
  expect(button, findsOneWidget);
  await tester.tap(button);
}

class _TestRecurringTransactionsNotifier extends RecurringTransactionsNotifier {
  _TestRecurringTransactionsNotifier(
    super.ref,
    super.householdId,
    RecurringTransaction transaction,
  ) {
    state = state.copyWith(
      data: AsyncValue.data([transaction]),
      hasLoadedOnce: true,
    );
  }

  bool deleteCalled = false;
  bool skipCalled = false;
  String? deletedTransactionId;
  String? skippedTransactionId;
  DateTime? skippedDate;

  @override
  Future<DeleteRecurringResult> deleteRecurring(
    String userId,
    String transactionId, {
    RecurringTransaction? transaction,
  }) async {
    deleteCalled = true;
    deletedTransactionId = transactionId;
    return const DeleteRecurringResult.success();
  }

  @override
  Future<DeleteRecurringResult> skipOccurrence(
    String userId,
    String transactionId,
    DateTime dateToSkip, {
    RecurringTransaction? transaction,
  }) async {
    skipCalled = true;
    skippedTransactionId = transactionId;
    skippedDate = dateToSkip;
    return const DeleteRecurringResult.success();
  }
}

class _FakeHouseholdRepository implements HouseholdRepository {
  _FakeHouseholdRepository({
    required this.members,
    required this.splits,
    this.canReadSplits = true,
    this.readSpace,
  });

  final bool canReadSplits;
  final Future<Household?> Function()? readSpace;
  final List<HouseholdMember> members;
  final List<household_split.ExpenseSplitGroup> splits;

  @override
  Future<List<HouseholdMember>> getHouseholdMembers(String householdId) async {
    return List.of(members);
  }

  @override
  Future<List<household_split.ExpenseSplitGroup>> getHouseholdSplits({
    required String householdId,
    String? startDate,
    String? endDate,
  }) async {
    if (!canReadSplits) throw StateError('offline');
    return splits;
  }

  @override
  Future<List<Household>> getUserHouseholds(String userId) async => [
    Household(
      id: 'h1',
      name: 'Test Household',
      ownerId: userId,
      currency: 'USD',
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
    ),
  ];

  @override
  Future<Household?> getHousehold(String householdId) async =>
      readSpace?.call();

  @override
  Future<Household> createHousehold({
    required String name,
    required String currency,
    String? coverImageUrl,
    String? themeColor,
    bool isPortfolio = false,
    bool? autoSplitEnabled,
  }) => throw UnimplementedError();

  @override
  Future<Household> updateHousehold({
    required String householdId,
    String? name,
    String? coverImageUrl,
    String? themeColor,
    bool? isPortfolio,
    bool? autoSplitEnabled,
    Map<String, dynamic>? autoSplitConfig,
    bool updateAutoSplitConfig = false,
  }) => throw UnimplementedError();

  @override
  Future<void> deleteHousehold(String householdId) =>
      throw UnimplementedError();

  @override
  Future<void> removeMember(String memberId) => throw UnimplementedError();

  @override
  Future<void> updateMemberRole(String memberId, HouseholdRole role) =>
      throw UnimplementedError();

  @override
  Future<void> leaveHousehold(String householdId) => throw UnimplementedError();

  @override
  Future<List<HouseholdInvite>> getHouseholdInvites(String householdId) async =>
      const [];

  @override
  Future<String> createInvite({
    required String householdId,
    String? invitedEmail,
    String? personalMessage,
    String? inviterName,
    String? householdName,
    int expiresInDays = 7,
    bool isReusable = false,
    HouseholdRole invitedRole = HouseholdRole.admin,
  }) => throw UnimplementedError();

  @override
  Future<Map<String, dynamic>> validateInvite(String token) =>
      throw UnimplementedError();

  @override
  Future<Map<String, dynamic>> acceptInvite(String token) =>
      throw UnimplementedError();

  @override
  Future<void> revokeInvite({String? inviteId, String? token}) =>
      throw UnimplementedError();

  @override
  Future<Map<String, dynamic>> computeSplit(
    household_split.SplitRequest request,
  ) => throw UnimplementedError();

  @override
  Future<List<SharedBudget>> getHouseholdBudgets(String householdId) async =>
      const [];

  @override
  Future<SharedBudget> createBudget({
    required String householdId,
    required String name,
    required String period,
    required String currency,
    required int amountCents,
    double? warnThreshold,
    double? alertThreshold,
    String? budgetType,
    bool? countSplitPortionOnly,
  }) => throw UnimplementedError();

  @override
  Future<SharedBudget> updateBudget({
    required String budgetId,
    String? name,
    int? amountCents,
    double? warnThreshold,
    double? alertThreshold,
    bool? isActive,
  }) => throw UnimplementedError();

  @override
  Future<void> deleteBudget(String budgetId) => throw UnimplementedError();

  @override
  Future<SharingPreferences?> getSharingPreferences({
    required String userId,
    required String householdId,
  }) => throw UnimplementedError();

  @override
  Future<SharingPreferences> updateSharingPreferences({
    required String userId,
    required String householdId,
    ShareScope? defaultTransactionShareScope,
    ShareScope? defaultAccountShareScope,
    Map<String, String>? perCategoryOverrides,
    bool? enableNudges,
    String? nudgeQuietHoursStart,
    String? nudgeQuietHoursEnd,
  }) => throw UnimplementedError();

  @override
  Future<HouseholdSummary> getHouseholdSummary({
    required String householdId,
    required String currency,
    String? startDate,
    String? endDate,
  }) => throw UnimplementedError();

  @override
  Stream<List<HouseholdMember>>? watchHouseholdMembers(String householdId) =>
      null;

  @override
  Stream<List<HouseholdInvite>>? watchHouseholdInvites(String householdId) =>
      null;

  @override
  Stream<List<SharedBudget>>? watchHouseholdBudgets(String householdId) => null;
}

HouseholdMember _member(
  String userId,
  String name, {
  HouseholdRole role = HouseholdRole.member,
}) {
  final now = DateTime(2025, 1, 1);
  return HouseholdMember(
    id: 'm_$userId',
    householdId: 'h1',
    userId: userId,
    role: role,
    joinedAt: now,
    createdAt: now,
    updatedAt: now,
    userEmail: '$name@example.com',
    userName: name,
    avatarUrl: null,
  );
}

WalletEntity _wallet({
  required String id,
  required String name,
  String? householdId,
  String currency = 'USD',
  bool isDefault = false,
}) {
  return WalletEntity(
    id: id,
    userId: 'user_1',
    householdId: householdId,
    name: name,
    icon: 'wallet',
    color: '#000000',
    currency: currency,
    openingBalanceCents: 0,
    goalAmountCents: null,
    isDefault: isDefault,
    isSystem: false,
    isArchived: false,
    currentBalanceCents: 0,
  );
}

List<Override> _defaultWalletOverrides({
  List<WalletEntity>? personal,
  bool isPersonalUnavailable = false,
}) => [
  walletAuthHeadersProvider.overrideWith(
    (ref) => const {'Authorization': 'Bearer test'},
  ),
  walletsByHouseholdIdProvider(null).overrideWith(
    (ref) async => [
      _wallet(id: 'w_personal', name: 'Personal Wallet', isDefault: true),
    ],
  ),
  walletsByHouseholdIdProvider('h1').overrideWith(
    (ref) async => [
      _wallet(
        id: 'w_household',
        name: 'Household Wallet',
        householdId: 'h1',
        isDefault: true,
      ),
    ],
  ),
  walletsByCurrencyProvider(
    const WalletsCurrencyQuery(householdId: null, currency: 'USD'),
  ).overrideWith(
    (ref) async => isPersonalUnavailable
        ? throw Exception('offline')
        : personal ??
              [
                _wallet(
                  id: 'w_personal',
                  name: 'Personal Wallet',
                  isDefault: true,
                ),
              ],
  ),
  walletsByCurrencyProvider(
    const WalletsCurrencyQuery(householdId: 'h1', currency: 'USD'),
  ).overrideWith(
    (ref) async => [
      _wallet(
        id: 'w_household',
        name: 'Household Wallet',
        householdId: 'h1',
        isDefault: true,
      ),
    ],
  ),
];

RecurringTransaction _recurringExpense({
  required String id,
  String? householdId,
  String? accountId,
  String description = 'Test',
  String category = 'rent',
  double amount = 50.0,
  String currency = 'USD',
  String type = 'expense',
  RecurrenceRule? recurrenceRule,
}) {
  return RecurringTransaction(
    id: id,
    date: DateTime(2026, 1, 1),
    category: category,
    description: description,
    source: null,
    amount: amount,
    currency: currency,
    ownerType: 'me',
    privacyScope: 'full',
    householdId: householdId,
    payerUserId: 'user_1',
    accountId: accountId,
    recurrenceRule:
        recurrenceRule ??
        RecurrenceRule(frequency: 'monthly', anchorDate: DateTime(2026, 1, 1)),
    type: type,
    attachments: const [],
    createdAt: DateTime(2026, 1, 1),
    updatedAt: DateTime(2026, 1, 1),
  );
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    try {
      await Supabase.initialize(
        url: 'http://localhost',
        anonKey: 'anon',
        authOptions: const FlutterAuthClientOptions(
          localStorage: EmptyLocalStorage(),
        ),
      );
    } catch (_) {}
  });

  for (final type in ['expense', 'income']) {
    for (final isEditing in [false, true]) {
      testWidgets(
        '${isEditing ? 'Edit' : 'Add'} $type accepts and reopens a ten-year end date',
        (tester) async {
          tester.view.physicalSize = const Size(1000, 2600);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          final prefs = await SharedPreferences.getInstance();
          final repository = _FakeHouseholdRepository(
            members: const [],
            splits: const [],
          );
          final targetDate = DateTime(2036, 1, 1);
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                authProvider.overrideWith(() => _MockAuth()),
                sharedPreferencesProvider.overrideWithValue(prefs),
                householdRepositoryProvider.overrideWithValue(repository),
                userHouseholdsProvider('user_1').overrideWith(
                  (ref) => UserHouseholdsNotifier(
                    repository,
                    'user_1',
                    ref,
                    initialHouseholds: const [],
                  ),
                ),
                ..._defaultWalletOverrides(),
                householdScopeProvider.overrideWith(
                  (ref) => HouseholdScope(
                    viewMode: ViewMode.personal,
                    selected: ref.watch(selectedHouseholdProvider),
                    portfolioHouseholdIds: const {},
                  ),
                ),
                selectedHouseholdProvider.overrideWith(
                  (ref) => SelectedHouseholdNotifier(ref, prefs, 'user_1'),
                ),
                homeFilterProvider.overrideWith(
                  (ref) => HomeFilterNotifier()..setSelectedCurrency('USD'),
                ),
              ],
              child: MaterialApp(
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: Scaffold(
                  body: AddRecurringSheet(
                    type: type,
                    existingTransaction: isEditing
                        ? _recurringExpense(
                            id: 'ten-year-policy',
                            recurrenceRule: RecurrenceRule(
                              frequency: 'monthly',
                              anchorDate: DateTime(2026, 1, 1),
                              endDate: targetDate,
                            ),
                          ).copyWith(type: type)
                        : null,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          if (!isEditing) {
            // Ends is a picker row; its options live in a bottom sheet.
            final endsRow = find.byKey(const ValueKey('recurring-termination'));
            await tester.ensureVisible(endsRow);
            await tester.tap(endsRow);
            await tester.pumpAndSettle();
            await tester.tap(
              find.descendant(
                of: find.byKey(const ValueKey('recurring-options')),
                matching: find.text('On a date'),
              ),
            );
            await tester.pumpAndSettle();
          }

          final endDateRow = find.text('End Date');
          await tester.ensureVisible(endDateRow);
          await tester.tap(endDateRow);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          final picker = tester.widget<DatePickerDialog>(
            find.byType(DatePickerDialog),
          );
          expect(picker.lastDate, DateTime(2100, 12, 31));
          expect(picker.lastDate.isBefore(targetDate), isFalse);
          if (isEditing) {
            expect(picker.initialDate, targetDate);
            expect(picker.firstDate, DateTime(2026, 1, 1));
          }

          await tester.tap(find.byIcon(Icons.edit_outlined));
          await tester.pumpAndSettle();
          await tester.enterText(find.byType(TextFormField), '01/01/2036');
          await tester.tap(find.text('OK'));
          await tester.pumpAndSettle();
          expect(find.byType(DatePickerDialog), findsNothing);

          await tester.ensureVisible(endDateRow);
          await tester.tap(endDateRow);
          await tester.pumpAndSettle();
          expect(
            tester
                .widget<DatePickerDialog>(find.byType(DatePickerDialog))
                .initialDate,
            targetDate,
          );
          await tester.tap(find.text('Cancel'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'Add mode only offers wallets matching the primary transaction currency',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final prefs = await SharedPreferences.getInstance();
      final householdRepository = _FakeHouseholdRepository(
        members: const [],
        splits: const [],
      );
      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(() => _MockAuth()),
          sharedPreferencesProvider.overrideWithValue(prefs),
          householdRepositoryProvider.overrideWithValue(householdRepository),
          userHouseholdsProvider('user_1').overrideWith(
            (ref) => UserHouseholdsNotifier(
              householdRepository,
              'user_1',
              ref,
              initialHouseholds: const [],
            ),
          ),
          walletsByHouseholdIdProvider(null).overrideWith(
            (ref) async => [
              _wallet(
                id: 'eur-default',
                name: 'EUR Spending',
                currency: 'EUR',
                isDefault: true,
              ),
              _wallet(
                id: 'usd-default',
                name: 'USD Spending',
                currency: 'USD',
                isDefault: true,
              ),
            ],
          ),
          walletsByCurrencyProvider(
            const WalletsCurrencyQuery(householdId: null, currency: 'USD'),
          ).overrideWith(
            (ref) async => [
              _wallet(
                id: 'usd-default',
                name: 'USD Spending',
                currency: 'USD',
                isDefault: true,
              ),
            ],
          ),
          householdScopeProvider.overrideWith((ref) {
            final viewMode = ref.watch(viewModeProvider).mode;
            final selected = ref.watch(selectedHouseholdProvider);
            return HouseholdScope(
              viewMode: viewMode,
              selected: selected,
              portfolioHouseholdIds: const {},
            );
          }),
          selectedHouseholdProvider.overrideWith(
            (ref) => SelectedHouseholdNotifier(ref, prefs, 'user_1'),
          ),
          viewModeProvider.overrideWith(
            (ref) => ViewModeNotifier()..setMode(ViewMode.personal),
          ),
          homeFilterProvider.overrideWith(
            (ref) => HomeFilterNotifier()
              ..setSelectedCurrency('USD')
              ..setSelectedCurrencies(const ['USD', 'EUR']),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: AddRecurringSheet(type: 'expense')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('USD Spending'), findsOneWidget);
      expect(find.text('EUR Spending'), findsNothing);
    },
  );

  testWidgets('an untouched start date follows the profile zone that loads', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final prefs = await SharedPreferences.getInstance();
    final zone = StateProvider<String?>((ref) => null);
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(() => _MockAuth()),
        sharedPreferencesProvider.overrideWithValue(prefs),
        appPreferredTimezoneProvider.overrideWith((ref) => ref.watch(zone)),
        householdRepositoryProvider.overrideWithValue(
          _FakeHouseholdRepository(members: const [], splits: const []),
        ),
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
        child: const MaterialApp(
          locale: Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: AddRecurringSheet(type: 'expense')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Finder day(String? timezone) => find.text(
      DateFormat.yMMMd(
        'en',
      ).format(effectiveToday(preferredTimezone: timezone)),
    );
    expect(day(null), findsWidgets);
    // 26 hours apart: never the same date.
    for (final timezone in ['UTC+14:00', 'UTC-12:00']) {
      container.read(zone.notifier).state = timezone;
      await tester.pumpAndSettle();
      expect(day(timezone), findsWidgets);
    }
    await tester.ensureVisible(day('UTC-12:00').first);
    await tester.tap(day('UTC-12:00').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    container.read(zone.notifier).state = 'UTC+14:00';
    await tester.pumpAndSettle();
    expect(day('UTC-12:00'), findsWidgets, reason: 'the user chose it');
  });

  testWidgets('Add mode disables the wallet row when no wallet exists', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final prefs = await SharedPreferences.getInstance();
    final householdRepository = _FakeHouseholdRepository(
      members: const [],
      splits: const [],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(() => _MockAuth()),
          sharedPreferencesProvider.overrideWithValue(prefs),
          householdRepositoryProvider.overrideWithValue(householdRepository),
          userHouseholdsProvider('user_1').overrideWith(
            (ref) => UserHouseholdsNotifier(
              householdRepository,
              'user_1',
              ref,
              initialHouseholds: const [],
            ),
          ),
          walletsByCurrencyProvider(
            const WalletsCurrencyQuery(householdId: null, currency: 'USD'),
          ).overrideWith((ref) async => []),
          householdScopeProvider.overrideWith((ref) {
            final viewMode = ref.watch(viewModeProvider).mode;
            final selected = ref.watch(selectedHouseholdProvider);
            return HouseholdScope(
              viewMode: viewMode,
              selected: selected,
              portfolioHouseholdIds: const {},
            );
          }),
          selectedHouseholdProvider.overrideWith(
            (ref) => SelectedHouseholdNotifier(ref, prefs, 'user_1'),
          ),
          viewModeProvider.overrideWith(
            (ref) => ViewModeNotifier()..setMode(ViewMode.personal),
          ),
          homeFilterProvider.overrideWith(
            (ref) => HomeFilterNotifier()..setSelectedCurrency('USD'),
          ),
        ],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: AddRecurringSheet(type: 'expense')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final walletRow = find.ancestor(
      of: find.text('No wallet'),
      matching: find.byType(MonekoDisclosureRow),
    );
    expect(walletRow, findsOneWidget);
    expect(
      find.descendant(
        of: walletRow,
        matching: find.byIcon(Icons.chevron_right),
      ),
      findsNothing,
    );
    expect(
      tester
          .widget<InkWell>(
            find.descendant(of: walletRow, matching: find.byType(InkWell)),
          )
          .onTap,
      isNull,
    );
  });

  testWidgets(
    'Save keeps the wallet in the unchanged primary currency when multiple currencies are selected',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      _TestRecurringSaveNotifier? saveNotifier;
      final prefs = await SharedPreferences.getInstance();
      final householdRepository = _FakeHouseholdRepository(
        members: const [],
        splits: const [],
      );
      final container = ProviderContainer(
        overrides: [
          recurringTransactionSaveProvider.overrideWith((ref) {
            saveNotifier = _TestRecurringSaveNotifier(ref);
            return saveNotifier!;
          }),
          authProvider.overrideWith(() => _MockAuth()),
          sharedPreferencesProvider.overrideWithValue(prefs),
          householdRepositoryProvider.overrideWithValue(householdRepository),
          userHouseholdsProvider('user_1').overrideWith(
            (ref) => UserHouseholdsNotifier(
              householdRepository,
              'user_1',
              ref,
              initialHouseholds: const [],
            ),
          ),
          walletsByHouseholdIdProvider(null).overrideWith(
            (ref) async => [
              _wallet(
                id: 'eur-default',
                name: 'EUR Spending',
                currency: 'EUR',
                isDefault: true,
              ),
              _wallet(
                id: 'usd-default',
                name: 'USD Spending',
                currency: 'USD',
                isDefault: true,
              ),
            ],
          ),
          walletsByCurrencyProvider(
            const WalletsCurrencyQuery(householdId: null, currency: 'USD'),
          ).overrideWith(
            (ref) async => [
              _wallet(
                id: 'usd-default',
                name: 'USD Spending',
                currency: 'USD',
                isDefault: true,
              ),
            ],
          ),
          householdScopeProvider.overrideWith((ref) {
            final viewMode = ref.watch(viewModeProvider).mode;
            final selected = ref.watch(selectedHouseholdProvider);
            return HouseholdScope(
              viewMode: viewMode,
              selected: selected,
              portfolioHouseholdIds: const {},
            );
          }),
          selectedHouseholdProvider.overrideWith(
            (ref) => SelectedHouseholdNotifier(ref, prefs, 'user_1'),
          ),
          viewModeProvider.overrideWith(
            (ref) => ViewModeNotifier()..setMode(ViewMode.personal),
          ),
          homeFilterProvider.overrideWith(
            (ref) => HomeFilterNotifier()
              ..setSelectedCurrency('USD')
              ..setSelectedCurrencies(const ['USD', 'EUR']),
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
            home: Scaffold(
              body: AddRecurringSheet(
                type: 'expense',
                existingTransaction: _recurringExpense(
                  id: 'exp_usd',
                  accountId: 'usd-default',
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await _tapUpdateRecurringButton(tester);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));

      expect(saveNotifier, isNotNull);
      expect(saveNotifier!.updateCalled, isTrue);
      expect(saveNotifier!.lastUpdateArgs?['currency'], 'USD');
      expect(saveNotifier!.lastUpdateArgs?['accountId'], 'usd-default');
      await tester.pump(const Duration(seconds: 5));
    },
  );

  testWidgets('Edit save blocks when split totals do not match amount', (
    tester,
  ) async {
    const householdId = '00000000-0000-0000-0000-000000000001';
    final members = <HouseholdMember>[
      _member('user_1', 'Alice'),
      _member('user_2', 'Bob'),
    ];

    final splitGroup = household_split.ExpenseSplitGroup(
      id: 'sg1',
      expenseId: 'exp_1',
      householdId: householdId,
      payerUserId: 'user_1',
      splitType: household_split.SplitType.amount,
      totalAmountCents: 4000,
      currency: 'USD',
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
      splitLines: [
        household_split.ExpenseSplitLine(
          id: 'l1',
          splitGroupId: 'sg1',
          userId: 'user_1',
          amountCents: 3000,
          percentage: null,
          shares: null,
          isSettled: false,
          settledAt: null,
          settledByUserId: null,
          createdAt: DateTime(2026, 1, 1),
          updatedAt: DateTime(2026, 1, 1),
        ),
        household_split.ExpenseSplitLine(
          id: 'l2',
          splitGroupId: 'sg1',
          userId: 'user_2',
          amountCents: 1000,
          percentage: null,
          shares: null,
          isSettled: false,
          settledAt: null,
          settledByUserId: null,
          createdAt: DateTime(2026, 1, 1),
          updatedAt: DateTime(2026, 1, 1),
        ),
      ],
    );

    _TestRecurringSaveNotifier? saveNotifier;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('selected_household_id:user_1', householdId);

    final householdRepository = _FakeHouseholdRepository(
      members: members,
      splits: [splitGroup],
    );

    final container = ProviderContainer(
      overrides: [
        recurringTransactionSaveProvider.overrideWith((ref) {
          saveNotifier = _TestRecurringSaveNotifier(ref);
          return saveNotifier!;
        }),
        sharedPreferencesProvider.overrideWithValue(prefs),
        authProvider.overrideWith(() => _MockAuth()),
        ..._defaultWalletOverrides(),
        householdRepositoryProvider.overrideWithValue(householdRepository),
        userHouseholdsProvider('user_1').overrideWith(
          (ref) => UserHouseholdsNotifier(
            householdRepository,
            'user_1',
            ref,
            initialHouseholds: [
              Household(
                id: householdId,
                name: 'Test Household',
                ownerId: 'user_1',
                currency: 'USD',
                createdAt: DateTime(2026, 1, 1),
                updatedAt: DateTime(2026, 1, 1),
              ),
            ],
          ),
        ),
        householdMembersProvider(householdId).overrideWith(
          (ref) => HouseholdMembersNotifier(householdRepository, householdId),
        ),
        householdSplitsProvider(
          const HouseholdSplitsParams(householdId: householdId),
        ).overrideWith((ref) async* {
          await Future<void>.delayed(const Duration(milliseconds: 150));
          yield [splitGroup];
        }),
        householdScopeProvider.overrideWith((ref) {
          final viewMode = ref.watch(viewModeProvider).mode;
          final selected = ref.watch(selectedHouseholdProvider);
          return HouseholdScope(
            viewMode: viewMode,
            selected: selected,
            portfolioHouseholdIds: const {},
          );
        }),
        selectedHouseholdProvider.overrideWith(
          (ref) => SelectedHouseholdNotifier(ref, prefs, 'user_1'),
        ),
        viewModeProvider.overrideWith(
          (ref) => ViewModeNotifier()..setMode(ViewMode.household),
        ),
        homeFilterProvider.overrideWith(
          (ref) => HomeFilterNotifier()..setSelectedCurrency('USD'),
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
              body: AddRecurringSheet(
                type: 'expense',
                existingTransaction: _recurringExpense(
                  id: 'exp_1',
                  householdId: householdId,
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    // Ensure provider is constructed.
    container.read(recurringTransactionSaveProvider);

    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();

    final splitEditor = find.byType(CustomSplitEditor);
    expect(splitEditor, findsOneWidget);
    final splitInputs = find.descendant(
      of: splitEditor,
      matching: find.byType(TextField),
    );
    expect(splitInputs, findsNWidgets(2));

    final firstSplitInputTapTarget = find
        .ancestor(of: splitInputs.first, matching: find.byType(GestureDetector))
        .first;
    await tester.ensureVisible(firstSplitInputTapTarget);
    await tester.pumpAndSettle();
    await tester.tap(firstSplitInputTapTarget);
    await tester.pumpAndSettle();
    final keypad = find.byType(CalculatorKeypad);
    expect(keypad, findsOneWidget);
    await tester.tap(find.descendant(of: keypad, matching: find.text('6')));
    await tester.tap(find.descendant(of: keypad, matching: find.text('0')));
    await tester.tap(
      find.descendant(
        of: find.byType(CalculatorKeypad),
        matching: find.byIcon(Icons.check),
      ),
    );
    await tester.pumpAndSettle();

    await _tapUpdateRecurringButton(tester);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 8));

    expect(saveNotifier, isNotNull);
    expect(saveNotifier!.updateCalled, isFalse);
  });

  /// As on a device: an answer arrives between two frames.
  Future<void> pumpFrames(WidgetTester tester, int count) async {
    for (var frame = 0; frame < count; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  // A made-up ID has no members to load.
  const splitSpace = '00000000-0000-0000-0000-000000000001';

  /// Opens a series of 50.00 that is split 30 / 20 in its Space. [readSplit]
  /// is how its stored split arrives.
  Future<(ProviderContainer, _TestRecurringSaveNotifier)> openSplitSeries(
    WidgetTester tester, {
    required String storedPayer,
    String householdId = splitSpace,
    household_split.SplitType storedType = household_split.SplitType.amount,
    List<HouseholdMember> laterMembers = const [],
    bool canReadServer = true,
    Stream<List<household_split.ExpenseSplitGroup>> Function(
      household_split.ExpenseSplitGroup stored,
    )?
    readSplit,
  }) async {
    final members = <HouseholdMember>[
      _member('user_1', 'Alice'),
      _member('user_2', 'Bob'),
      ...laterMembers,
    ];
    ({double? percentage, int? shares}) part(double percentage, int shares) => (
      percentage: storedType == household_split.SplitType.percentage
          ? percentage
          : null,
      shares: storedType == household_split.SplitType.shares ? shares : null,
    );

    final splitGroup = household_split.ExpenseSplitGroup(
      id: 'sg2',
      expenseId: 'exp_2',
      householdId: householdId,
      payerUserId: storedPayer,
      splitType: storedType,
      totalAmountCents: 5000,
      currency: 'USD',
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
      splitLines: [
        household_split.ExpenseSplitLine(
          id: 'l3',
          splitGroupId: 'sg2',
          userId: 'user_1',
          amountCents: 3000,
          percentage: part(60, 3).percentage,
          shares: part(60, 3).shares,
          isSettled: false,
          settledAt: null,
          settledByUserId: null,
          createdAt: DateTime(2026, 1, 1),
          updatedAt: DateTime(2026, 1, 1),
        ),
        household_split.ExpenseSplitLine(
          id: 'l4',
          splitGroupId: 'sg2',
          userId: 'user_2',
          amountCents: 2000,
          percentage: part(40, 2).percentage,
          shares: part(40, 2).shares,
          isSettled: false,
          settledAt: null,
          settledByUserId: null,
          createdAt: DateTime(2026, 1, 1),
          updatedAt: DateTime(2026, 1, 1),
        ),
      ],
    );

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('selected_household_id:user_1', householdId);

    final householdRepository = _FakeHouseholdRepository(
      members: members,
      splits: [splitGroup],
      canReadSplits: canReadServer,
    );

    _TestRecurringSaveNotifier? saveNotifier;

    final container = ProviderContainer(
      overrides: [
        recurringTransactionSaveProvider.overrideWith((ref) {
          saveNotifier = _TestRecurringSaveNotifier(ref);
          return saveNotifier!;
        }),
        sharedPreferencesProvider.overrideWithValue(prefs),
        authProvider.overrideWith(() => _MockAuth()),
        ..._defaultWalletOverrides(),
        householdRepositoryProvider.overrideWithValue(householdRepository),
        userHouseholdsProvider('user_1').overrideWith(
          (ref) => UserHouseholdsNotifier(
            householdRepository,
            'user_1',
            ref,
            initialHouseholds: [
              Household(
                id: householdId,
                name: 'Test Household',
                ownerId: 'user_1',
                currency: 'USD',
                createdAt: DateTime(2026, 1, 1),
                updatedAt: DateTime(2026, 1, 1),
              ),
            ],
          ),
        ),
        householdMembersProvider(householdId).overrideWith(
          (ref) => HouseholdMembersNotifier(householdRepository, householdId),
        ),
        householdSplitsProvider(
          HouseholdSplitsParams(householdId: householdId),
        ).overrideWith((ref) async* {
          if (readSplit != null) {
            yield* readSplit(splitGroup);
            return;
          }
          await Future<void>.delayed(const Duration(milliseconds: 150));
          // Every read makes its own objects.
          yield [
            household_split.ExpenseSplitGroup.fromJson(splitGroup.toJson()),
          ];
        }),
        householdScopeProvider.overrideWith((ref) {
          final viewMode = ref.watch(viewModeProvider).mode;
          final selected = ref.watch(selectedHouseholdProvider);
          return HouseholdScope(
            viewMode: viewMode,
            selected: selected,
            portfolioHouseholdIds: const {},
          );
        }),
        selectedHouseholdProvider.overrideWith(
          (ref) => SelectedHouseholdNotifier(ref, prefs, 'user_1'),
        ),
        viewModeProvider.overrideWith(
          (ref) => ViewModeNotifier()..setMode(ViewMode.household),
        ),
        homeFilterProvider.overrideWith(
          (ref) => HomeFilterNotifier()..setSelectedCurrency('USD'),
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
              body: AddRecurringSheet(
                type: 'expense',
                // The list the server sends names no payer.
                existingTransaction: RecurringTransaction.fromJson({
                  ..._recurringExpense(
                    id: 'exp_2',
                    householdId: householdId,
                  ).toJson(),
                  'payerUserId': null,
                  'split_group_id': 'sg2',
                }),
              ),
            ),
          ),
        ),
      ),
    );

    // Ensure provider is constructed.
    container.read(recurringTransactionSaveProvider);
    await pumpFrames(tester, 100);
    return (container, saveNotifier!);
  }

  Future<void> saveSeries(WidgetTester tester) async {
    await _tapUpdateRecurringButton(tester);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 10));
  }

  Future<void> typeFirstPart(WidgetTester tester, String value) async {
    final field = find.descendant(
      of: find.byType(CustomSplitEditor),
      matching: find.byType(TextField),
    );
    await tester.ensureVisible(field.first);
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getCenter(field.first));
    await tester.pumpAndSettle();
    final keypad = find.byType(CalculatorKeypad);
    for (final digit in value.split('')) {
      await tester.tap(find.descendant(of: keypad, matching: find.text(digit)));
    }
    await tester.tap(
      find.descendant(of: keypad, matching: find.byIcon(Icons.check)),
    );
    await tester.pumpAndSettle();
  }

  Future<void> typeFirstPercentage(WidgetTester tester, String value) async {
    final percent = find.text('Percent');
    await tester.ensureVisible(percent);
    await tester.pumpAndSettle();
    await tester.tap(percent);
    await tester.pumpAndSettle();
    await typeFirstPart(tester, value);
  }

  final seriesPayer = find.descendant(
    of: find.byType(GroupSplitEditorSection),
    matching: find.byType(DropdownButton<String>),
  );
  List<String> seriesParts(WidgetTester tester) => [
    for (final field in tester.widgetList<TextField>(
      find.descendant(
        of: find.byType(CustomSplitEditor),
        matching: find.byType(TextField),
      ),
    ))
      field.controller!.text,
  ];

  for (final (type, parts) in [
    (household_split.SplitType.equal, ['30.00', '20.00']),
    (household_split.SplitType.amount, ['30.00', '20.00']),
    (household_split.SplitType.percentage, ['60.0', '40.0']),
    (household_split.SplitType.shares, ['3', '2']),
  ]) {
    for (final delay in [0, 150, 800]) {
      testWidgets('a series keeps its split and payer when neither is touched '
          '(${type.name}, read after $delay ms)', (tester) async {
        final (_, notifier) = await openSplitSeries(
          tester,
          storedPayer: 'user_2',
          storedType: type,
          readSplit: (stored) => Stream.fromFuture(
            Future.delayed(Duration(milliseconds: delay), () => [stored]),
          ),
        );
        expect(
          tester.widget<DropdownButton<String>>(seriesPayer).value,
          'user_2',
        );
        expect(seriesParts(tester), parts);
        await saveSeries(tester);
        expect(notifier.lastUpdateArgs!['payerUserId'], 'user_2');
        expect(notifier.lastUpdateArgs!['reSplitRequested'], isFalse);
        expect(notifier.lastUpdateArgs!['customSplits'], isNull);
      });
    }
  }

  testWidgets('a series names no split or payer while they are read', (
    tester,
  ) async {
    final (_, notifier) = await openSplitSeries(
      tester,
      storedPayer: 'user_2',
      readSplit: (stored) => Stream.fromFuture(
        Future.delayed(const Duration(seconds: 5), () => [stored]),
      ),
    );
    expect(find.byType(GroupSplitEditorSection), findsNothing);
    await saveSeries(tester);
    expect(notifier.lastUpdateArgs!['payerUserId'], isNull);
    expect(notifier.lastUpdateArgs!['customSplits'], isNull);
    expect(notifier.lastUpdateArgs!['reSplitRequested'], isFalse);
  });

  testWidgets('a split this device does not have yet is asked for', (
    tester,
  ) async {
    await openSplitSeries(
      tester,
      storedPayer: 'user_2',
      readSplit: (_) => Stream.value([]),
    );
    expect(tester.widget<DropdownButton<String>>(seriesPayer).value, 'user_2');
    expect(seriesParts(tester), ['30.00', '20.00']);
  });

  testWidgets('a split that cannot be read is not made up', (tester) async {
    final (_, notifier) = await openSplitSeries(
      tester,
      storedPayer: 'user_2',
      readSplit: (_) => Stream.value([]),
      canReadServer: false,
    );
    expect(find.byType(GroupSplitEditorSection), findsNothing);
    expect(find.text('Error loading splits'), findsOneWidget);
    await saveSeries(tester);
    expect(notifier.lastUpdateArgs!['payerUserId'], isNull);
    expect(notifier.lastUpdateArgs!['customSplits'], isNull);
    expect(notifier.lastUpdateArgs!['createSplitGroup'], isFalse);
  });

  testWidgets('a member who joined later has no part in a series', (
    tester,
  ) async {
    final (_, notifier) = await openSplitSeries(
      tester,
      storedPayer: 'user_1',
      laterMembers: [_member('user_3', 'Cara')],
    );
    expect(seriesParts(tester), ['30.00', '20.00', '0.00']);
    await saveSeries(tester);
    expect(notifier.updateCalled, isTrue);
    expect(notifier.lastUpdateArgs!['reSplitRequested'], isFalse);
  });

  testWidgets('a changed split survives a refresh of the Space', (
    tester,
  ) async {
    final (container, notifier) = await openSplitSeries(
      tester,
      storedPayer: 'user_1',
    );
    await typeFirstPercentage(tester, '70');
    await container.read(householdMembersProvider(splitSpace).notifier).load();
    container.invalidate(
      householdSplitsProvider(
        const HouseholdSplitsParams(householdId: splitSpace),
      ),
    );
    await pumpFrames(tester, 50);
    expect(seriesParts(tester).map(double.parse), [70, 30]);
    await saveSeries(tester);
    expect(notifier.lastUpdateArgs!['customSplitType'], SplitType.percentage);
    expect(
      (notifier.lastUpdateArgs!['customSplits'] as List<MemberSplit>).map(
        (split) => split.percentage,
      ),
      [70, 30],
    );
    expect(notifier.lastUpdateArgs!['reSplitRequested'], isTrue);
  });

  Future<Map<String, dynamic>> saveValidSplitEdit(
    WidgetTester tester, {
    required String storedPayer,
    String? firstPercentage,
  }) async {
    final (_, saveNotifier) = await openSplitSeries(
      tester,
      storedPayer: storedPayer,
    );
    if (firstPercentage != null) {
      await typeFirstPercentage(tester, firstPercentage);
    }
    await _tapUpdateRecurringButton(tester);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));

    if (firstPercentage != null && !saveNotifier.updateCalled) {
      return const {};
    }
    expect(saveNotifier.updateCalled, isTrue);
    expect(saveNotifier.lastUpdateArgs?['createSplitGroup'], isFalse);
    await tester.pump(const Duration(seconds: 5));
    return saveNotifier.lastUpdateArgs!;
  }

  for (final (typed, isSent) in [('60', true), ('120', false)]) {
    testWidgets('percentages are sent only when they add up: $typed', (
      tester,
    ) async {
      final sent = await saveValidSplitEdit(
        tester,
        storedPayer: 'user_1',
        firstPercentage: typed,
      );
      expect(sent['customSplitType'], isSent ? SplitType.percentage : isNull);
      await tester.pump(const Duration(seconds: 8));
    });
  }

  testWidgets('Edit save triggers update when splits are valid', (
    tester,
  ) async {
    final sent = await saveValidSplitEdit(tester, storedPayer: 'user_1');
    expect(sent['reSplitRequested'], isFalse);
    expect(sent['payerUserId'], 'user_1');
  });

  testWidgets(
    'Editing a series whose payer left does not make the editor its payer',
    (tester) async {
      final (_, notifier) = await openSplitSeries(tester, storedPayer: '');
      expect(seriesParts(tester), ['30.00', '20.00']);
      await saveSeries(tester);
      expect(notifier.lastUpdateArgs!['payerUserId'], isNull);
      expect(notifier.lastUpdateArgs!['reSplitRequested'], isFalse);
    },
  );

  // The save notifier is created on first use, when the sheet saves.
  Future<_TestRecurringSaveNotifier Function()> pumpPersonalEditor(
    WidgetTester tester,
    RecurringTransaction? series, {
    String type = 'expense',
    List<WalletEntity>? wallets,
    bool walletsFail = false,
    bool isCurrencyChosen = true,
    List<Household> households = const [],
    List<HouseholdMember> members = const [],
    List<household_split.ExpenseSplitGroup> storedSplits = const [],
    Future<Household?> Function()? readSpace,
  }) async {
    tester.view.physicalSize = const Size(1000, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final prefs = await SharedPreferences.getInstance();
    final repository = _FakeHouseholdRepository(
      members: members,
      splits: storedSplits,
      readSpace: readSpace,
    );
    _TestRecurringSaveNotifier? saveNotifier;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          recurringTransactionSaveProvider.overrideWith((ref) {
            return saveNotifier = _TestRecurringSaveNotifier(ref);
          }),
          authProvider.overrideWith(() => _MockAuth()),
          sharedPreferencesProvider.overrideWithValue(prefs),
          householdRepositoryProvider.overrideWithValue(repository),
          userHouseholdsProvider('user_1').overrideWith(
            (ref) => UserHouseholdsNotifier(
              repository,
              'user_1',
              ref,
              initialHouseholds: households,
            ),
          ),
          if (members.isNotEmpty)
            householdMembersProvider('h1').overrideWith(
              (ref) =>
                  HouseholdMembersNotifier(repository, 'h1')
                    ..state = AsyncValue.data(members),
            ),
          ..._defaultWalletOverrides(
            personal: wallets,
            isPersonalUnavailable: walletsFail,
          ),
          householdScopeProvider.overrideWith(
            (ref) => HouseholdScope(
              viewMode: ViewMode.personal,
              selected: ref.watch(selectedHouseholdProvider),
              portfolioHouseholdIds: const {},
            ),
          ),
          selectedHouseholdProvider.overrideWith(
            (ref) => SelectedHouseholdNotifier(ref, prefs, 'user_1'),
          ),
          homeFilterProvider.overrideWith(
            (ref) => isCurrencyChosen
                ? (HomeFilterNotifier()..setSelectedCurrency('USD'))
                : (HomeFilterNotifier()..bootstrapSelectedCurrency('USD')),
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: AddRecurringSheet(type: type, existingTransaction: series),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return () => saveNotifier!;
  }

  final typeRow = find.byKey(const ValueKey('recurring-type'));
  final endsRow = find.byKey(const ValueKey('recurring-termination'));

  Finder menuOption(String label, {bool? selected}) => find.descendant(
    of: find.descendant(
      of: find.byKey(const ValueKey('recurring-options')),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is ListTile &&
            (selected == null || widget.selected == selected),
      ),
    ),
    matching: find.text(label),
  );

  Future<void> openDropdown(WidgetTester tester, Finder row) async {
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
  }

  for (final isNew in [true, false]) {
    for (final isEdited in [true, false]) {
      testWidgets('equal amounts are the split only if the user entered them '
          '(new series: $isNew, edited: $isEdited) (B-04)', (tester) async {
        final notifier = await pumpPersonalEditor(
          tester,
          isNew ? null : _recurringExpense(id: 'exp_1'),
          households: [
            Household(
              id: 'h1',
              name: 'Test Household',
              ownerId: 'user_1',
              currency: 'USD',
              createdAt: DateTime(2026, 1, 1),
              updatedAt: DateTime(2026, 1, 1),
            ),
          ],
          members: [_member('user_1', 'Alice'), _member('user_2', 'Bob')],
        );
        await openDropdown(tester, find.text('Space'));
        await tester.tap(find.textContaining('Test Household').last);
        await tester.pumpAndSettle();
        if (isNew) {
          await openDropdown(tester, find.text('Category'));
          await tester.tap(find.text('Groceries').last);
          await tester.pumpAndSettle();
          await openDropdown(tester, find.text('0.00'));
          final keypad = find.byType(CalculatorKeypad);
          await tester.tap(
            find.descendant(of: keypad, matching: find.text('6')),
          );
          await tester.tap(
            find.descendant(of: keypad, matching: find.byIcon(Icons.check)),
          );
          await tester.pumpAndSettle();
        }
        final amounts = find.descendant(
          of: find.byType(CustomSplitEditor),
          matching: find.text('Amount'),
        );
        expect(amounts, findsOneWidget);
        if (isEdited) {
          await tester.ensureVisible(amounts);
          await tester.tap(amounts);
        }
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.byType(MonekoSheetConfirmButton));
        await tester.pump(const Duration(seconds: 1));

        // The server keeps "equal"; without a split it uses the Space's
        // default.
        expect(
          isNew
              ? notifier().createdSplitTypes.single
              : notifier().lastUpdateArgs!['customSplitType'],
          isEdited ? SplitType.equal : isNull,
        );
        await tester.pump(const Duration(seconds: 10));
      });
    }
  }

  Household trip({
    bool autoSplit = true,
    Map<String, num>? percent = const {'user_1': 70, 'user_2': 30},
  }) => Household(
    id: 'h1',
    name: 'Trip',
    ownerId: 'user_1',
    currency: 'USD',
    autoSplitEnabled: autoSplit,
    autoSplitConfig: percent == null
        ? null
        : {
            'splitType': 'percentage',
            'memberSplits': [
              for (final MapEntry(:key, :value) in percent.entries)
                {'userId': key, 'percentage': value},
            ],
          },
    createdAt: DateTime(2026, 1, 1),
    updatedAt: DateTime(2026, 1, 1),
  );
  final tripMembers = [_member('user_1', 'Alice'), _member('user_2', 'Bob')];

  Future<void> chooseTrip(WidgetTester tester) async {
    await openDropdown(tester, find.text('Space'));
    await tester.tap(find.textContaining('Trip').last);
    await tester.pumpAndSettle();
  }

  Future<void> typeAmount(
    WidgetTester tester,
    String from,
    String digit,
  ) async {
    await openDropdown(tester, find.text(from));
    final keypad = find.byType(CalculatorKeypad);
    await tester.tap(find.descendant(of: keypad, matching: find.text(digit)));
    await tester.tap(
      find.descendant(of: keypad, matching: find.byIcon(Icons.check)),
    );
    await tester.pumpAndSettle();
  }

  void expectNothingChosen(Map<String, dynamic> sent) {
    expect(sent['householdId'], 'h1');
    expect(sent['customSplitType'], isNull);
    expect(sent['customSplits'], isNull);
    expect(sent['createSplitGroup'], isFalse);
  }

  for (final origin in [null, 'other', 'h1']) {
    testWidgets(
      'a series ${origin == 'h1' ? 'not split yet' : 'moved from '
                '${origin ?? 'Personal'}'} shows the default split it gets',
      (tester) async {
        final notifier = await pumpPersonalEditor(
          tester,
          _recurringExpense(id: 'exp_1', householdId: origin),
          households: [trip()],
          members: tripMembers,
        );
        if (origin != 'h1') await chooseTrip(tester);
        expect(seriesParts(tester), ['70.0', '30.0']);
        expect(
          tester.widget<DropdownButton<String>>(seriesPayer).value,
          'user_1',
        );
        await saveSeries(tester);
        expectNothingChosen(notifier().lastUpdateArgs!);
      },
    );
  }

  testWidgets('an income series moved into a Space shows its default split', (
    tester,
  ) async {
    await pumpPersonalEditor(
      tester,
      _recurringExpense(id: 'inc_1', type: 'income', category: 'salary'),
      type: 'income',
      households: [trip()],
      members: tripMembers,
    );
    await chooseTrip(tester);
    expect(seriesParts(tester), ['70.0', '30.0']);
  });

  testWidgets('a changed default split of a series is saved as shown', (
    tester,
  ) async {
    final notifier = await pumpPersonalEditor(
      tester,
      _recurringExpense(id: 'exp_1'),
      households: [trip()],
      members: tripMembers,
    );
    await chooseTrip(tester);
    await typeFirstPercentage(tester, '60');
    expect(seriesParts(tester).map(double.parse), [60, 40]);
    await saveSeries(tester);
    final sent = notifier().lastUpdateArgs!;
    expect(sent['customSplitType'], SplitType.percentage);
    expect(
      (sent['customSplits'] as List<MemberSplit>).map((s) => s.percentage),
      [60, 40],
    );
    expect(sent['createSplitGroup'], isTrue);
  });

  for (final (percent, typed, before, after) in [
    ({'user_1': 70, 'user_2': 30}, '60', ['70.0', '30.0'], ['60.0', '40.0']),
    (null, '4', ['3.00', '3.00'], ['6.00', '3.00']),
  ]) {
    testWidgets('a new series keeps a changed split when its amount changes: '
        '${percent == null ? 'amounts' : 'percentages'}', (tester) async {
      final notifier = await pumpPersonalEditor(
        tester,
        null,
        households: [trip(percent: percent)],
        members: tripMembers,
      );
      await chooseTrip(tester);
      await openDropdown(tester, find.text('Category'));
      await tester.tap(find.text('Groceries').last);
      await tester.pumpAndSettle();
      await typeAmount(tester, '0.00', '6');
      expect(seriesParts(tester), before);
      await typeFirstPart(tester, typed);
      await typeAmount(tester, '6', '9');
      expect(seriesParts(tester), after);
      await saveSeries(tester);
      expect(
        notifier().createdSplitTypes.single,
        percent == null ? SplitType.amount : SplitType.percentage,
      );
    });
  }

  testWidgets(
    'without automatic splitting a series stays unsplit until asked',
    (tester) async {
      final notifier = await pumpPersonalEditor(
        tester,
        _recurringExpense(id: 'exp_1'),
        households: [trip(autoSplit: false)],
        members: tripMembers,
      );
      await chooseTrip(tester);
      expect(find.byType(CustomSplitEditor), findsNothing);
      expect(
        find.text(
          'This expense is not yet split. Configure how to split it below.',
        ),
        findsOneWidget,
      );
      await saveSeries(tester);
      expectNothingChosen(notifier().lastUpdateArgs!);
    },
  );

  testWidgets('a split created for an unsplit series is saved as equal', (
    tester,
  ) async {
    final notifier = await pumpPersonalEditor(
      tester,
      _recurringExpense(id: 'exp_1'),
      households: [trip(autoSplit: false)],
      members: tripMembers,
    );
    await chooseTrip(tester);
    await openDropdown(tester, find.text('Create Split'));
    expect(seriesParts(tester), ['25.00', '25.00']);
    await saveSeries(tester);
    final sent = notifier().lastUpdateArgs!;
    expect(sent['customSplitType'], SplitType.equal);
    expect(sent['customSplits'], hasLength(2));
    expect(sent['createSplitGroup'], isTrue);
  });

  for (final (name, creator, isPayerThere, payer) in [
    ('who paid before stays', 'user_1', true, 'user_2'),
    ('its creator, if who paid is not there', 'user_2', false, 'user_2'),
    ('whoever moves it, if neither is there', 'user_9', false, 'user_1'),
  ]) {
    testWidgets('a series moved between Spaces, the payer: $name', (
      tester,
    ) async {
      final date = DateTime(2026, 1, 1);
      final notifier = await pumpPersonalEditor(
        tester,
        RecurringTransaction.fromJson({
          ..._recurringExpense(id: 'exp_1', householdId: 'other').toJson(),
          'userId': creator,
          'payerUserId': null,
          'split_group_id': 'split',
        }),
        households: [
          trip().copyWith(id: 'other', name: 'Home'),
          trip(),
        ],
        // The first member is nobody this series knows.
        members: [_member('user_3', 'Cara'), ...tripMembers],
        storedSplits: [
          household_split.ExpenseSplitGroup(
            id: 'split',
            expenseId: 'exp_1',
            householdId: 'other',
            payerUserId: isPayerThere ? 'user_2' : 'user_8',
            splitType: household_split.SplitType.equal,
            totalAmountCents: 5000,
            currency: 'USD',
            createdAt: date,
            updatedAt: date,
            splitLines: [
              household_split.ExpenseSplitLine(
                id: 'line',
                splitGroupId: 'split',
                userId: 'user_1',
                amountCents: 5000,
                isSettled: false,
                createdAt: date,
                updatedAt: date,
              ),
            ],
          ),
        ],
      );
      await chooseTrip(tester);
      expect(find.text('Trip'), findsOneWidget);
      expect(seriesParts(tester), ['0.0', '70.0', '30.0']);
      expect(tester.widget<DropdownButton<String>>(seriesPayer).value, payer);
      await saveSeries(tester);
      expect(notifier().lastUpdateArgs!['householdId'], 'h1');
      expect(notifier().lastUpdateArgs!['payerUserId'], payer);
    });
  }

  testWidgets('the split settings of the Space are read again', (tester) async {
    final settings = Completer<Household?>();
    await pumpPersonalEditor(
      tester,
      _recurringExpense(id: 'exp_1'),
      households: [trip()],
      members: tripMembers,
      readSpace: () => settings.future,
    );
    await openDropdown(tester, find.text('Space'));
    await tester.tap(find.textContaining('Trip').last);
    await pumpFrames(tester, 60);
    expect(find.byType(GroupSplitEditorSection), findsNothing);

    settings.complete(trip(percent: {'user_1': 40, 'user_2': 60}));
    await tester.pumpAndSettle();
    expect(seriesParts(tester), ['40.0', '60.0']);
  });

  testWidgets('offline the last read split settings are shown', (tester) async {
    await pumpPersonalEditor(
      tester,
      _recurringExpense(id: 'exp_1'),
      households: [trip()],
      members: tripMembers,
      readSpace: () => throw StateError('offline'),
    );
    await chooseTrip(tester);
    expect(seriesParts(tester), ['70.0', '30.0']);
  });

  testWidgets('a default split that cannot be read is not made up', (
    tester,
  ) async {
    final notifier = await pumpPersonalEditor(
      tester,
      _recurringExpense(id: 'exp_1'),
      households: [trip(percent: const {})],
      members: tripMembers,
    );
    await chooseTrip(tester);
    expect(find.byType(GroupSplitEditorSection), findsNothing);
    expect(find.text('Error loading splits'), findsOneWidget);
    await saveSeries(tester);
    expectNothingChosen(notifier().lastUpdateArgs!);
  });

  for (final (isChosen, isPicked) in [
    (true, false),
    (false, false),
    (false, true),
  ]) {
    testWidgets('a new series says whether its currency is a guess (chosen: '
        '$isChosen, picked in the form: $isPicked)', (tester) async {
      final notifier = await pumpPersonalEditor(
        tester,
        null,
        isCurrencyChosen: isChosen,
      );
      if (isPicked) {
        await openDropdown(tester, find.text('Currency'));
        final option = find.widgetWithText(ListTile, r'USD  $');
        await tester.scrollUntilVisible(
          option,
          300,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.pumpAndSettle();
        await tester.tap(option);
        await tester.pumpAndSettle();
      }
      await openDropdown(tester, find.text('Category'));
      await tester.tap(find.text('Groceries').last);
      await tester.pumpAndSettle();
      await openDropdown(tester, find.text('0.00'));
      final keypad = find.byType(CalculatorKeypad);
      await tester.tap(find.descendant(of: keypad, matching: find.text('6')));
      await tester.tap(
        find.descendant(of: keypad, matching: find.byIcon(Icons.check)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(MonekoSheetConfirmButton));
      await tester.pump(const Duration(seconds: 1));

      expect(notifier().created, [('USD', !isChosen && !isPicked)]);
      await tester.pump(const Duration(seconds: 10));
    });
  }

  for (final (walletsFail, saved) in [
    (true, (null, false)),
    (false, ('w_personal', true)),
  ]) {
    testWidgets('a new series leaves the wallet to the server only while the '
        'wallet list is not loaded (not loaded: $walletsFail)', (tester) async {
      final notifier = await pumpPersonalEditor(
        tester,
        null,
        walletsFail: walletsFail,
      );
      await openDropdown(tester, find.text('Category'));
      await tester.tap(find.text('Groceries').last);
      await tester.pumpAndSettle();
      await openDropdown(tester, find.text('0.00'));
      final keypad = find.byType(CalculatorKeypad);
      await tester.tap(find.descendant(of: keypad, matching: find.text('6')));
      await tester.tap(
        find.descendant(of: keypad, matching: find.byIcon(Icons.check)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(MonekoSheetConfirmButton));
      await tester.pump(const Duration(seconds: 1));

      expect(notifier().createdWallets, [saved]);
      await tester.pump(const Duration(seconds: 10));
    });
  }

  testWidgets('dismissing the picker leaves the recurring form editable', (
    tester,
  ) async {
    await pumpPersonalEditor(tester, null);
    await openDropdown(tester, typeRow);
    expect(menuOption('Bills & subscriptions', selected: true), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('recurring-options')), findsNothing);
    expect(
      find.descendant(
        of: typeRow,
        matching: find.text('Bills & subscriptions'),
      ),
      findsOneWidget,
    );

    await openDropdown(tester, endsRow);
    expect(menuOption('Never', selected: true), findsOneWidget);
  });

  testWidgets('Type and Ends remain selectable at large text sizes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpPersonalEditor(tester, null);

    await openDropdown(tester, typeRow);
    await tester.tap(menuOption('Reminder', selected: false));
    await tester.pumpAndSettle();
    await openDropdown(tester, endsRow);
    await tester.tap(menuOption('After occurrences', selected: false));
    await tester.pumpAndSettle();

    expect(find.text('After 12 times'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('converting to a reminder saves through the normal update', (
    tester,
  ) async {
    final saveNotifier = await pumpPersonalEditor(
      tester,
      _recurringExpense(id: 'exp_reminder', accountId: 'wallet_usd'),
    );
    final reminder = menuOption('Reminder', selected: false);
    await openDropdown(tester, typeRow);
    await tester.tap(reminder);
    await tester.pumpAndSettle();
    // A reminder has no wallet or category to choose.
    expect(find.text('Wallet'), findsNothing);
    await _tapUpdateRecurringButton(tester);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));

    expect(saveNotifier().updateCalled, isTrue);
    expect(saveNotifier().lastUpdateArgs?['isRecurringReminder'], isTrue);
    expect(saveNotifier().lastUpdateArgs?['amount'], 0);
    expect(saveNotifier().lastUpdateArgs?['accountId'], isNull);
  });

  testWidgets('a series every 15 days without a time is not given one', (
    tester,
  ) async {
    final saveNotifier = await pumpPersonalEditor(
      tester,
      _recurringExpense(
        id: 'exp_15_days',
        accountId: 'wallet_usd',
        recurrenceRule: RecurrenceRule.fromJson({
          'frequency': 'semi_monthly',
          'anchor_date': '2026-01-01',
        }),
      ),
    );
    expect(find.text('Every 15 days'), findsOneWidget);
    expect(find.text('Time'), findsNothing);
    // Opening the schedule and leaving it as it is changes nothing.
    await tester.tap(find.text('Frequency'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Time'), findsNothing);
    await _tapUpdateRecurringButton(tester);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));

    final saved = saveNotifier().lastUpdateArgs!;
    expect(
      (saved['frequency'], saved['interval'], saved['dueTime']),
      ('daily', 15, null),
    );
  });

  // The wallet list only holds active wallets.
  for (final hasActiveWallets in [true, false]) {
    testWidgets('editing a series in an archived wallet keeps that wallet '
        '(other wallets: $hasActiveWallets)', (tester) async {
      final saveNotifier = await pumpPersonalEditor(
        tester,
        _recurringExpense(id: 'exp_archived', accountId: 'w_archived'),
        wallets: hasActiveWallets ? null : const [],
      );
      expect(find.text('Personal Wallet'), findsNothing);
      expect(find.text('No wallet'), findsNothing);
      await _tapUpdateRecurringButton(tester);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 5));

      expect(saveNotifier().lastUpdateArgs?['accountId'], 'w_archived');
    });
  }

  testWidgets('a series in an archived wallet can move to another wallet', (
    tester,
  ) async {
    final saveNotifier = await pumpPersonalEditor(
      tester,
      _recurringExpense(id: 'exp_archived', accountId: 'w_archived'),
    );
    await tester.ensureVisible(find.text('Wallet').first);
    await tester.tap(find.text('Wallet').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Personal Wallet'));
    await tester.pumpAndSettle();
    await _tapUpdateRecurringButton(tester);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));

    expect(saveNotifier().lastUpdateArgs?['accountId'], 'w_personal');
  });

  for (final (hasHistory, canDelete, offersDelete) in [
    (false, true, true),
    (true, false, false),
    // Its history is only payments that existed before it.
    (true, true, true),
  ]) {
    testWidgets('a series with history=$hasHistory, deletable=$canDelete can '
        '${offersDelete ? '' : 'not '}be deleted', (tester) async {
      await pumpPersonalEditor(
        tester,
        _recurringExpense(
          id: 'exp_history',
        ).copyWith(hasHistory: hasHistory, canDelete: canDelete),
      );
      expect(
        find.text('Delete Recurring Transaction', skipOffstage: false),
        offersDelete ? findsOneWidget : findsNothing,
      );
    });
  }

  testWidgets('a series saved while the wallets are unavailable keeps its '
      'wallet', (tester) async {
    final saveNotifier = await pumpPersonalEditor(
      tester,
      _recurringExpense(id: 'exp_offline', accountId: 'w_personal'),
      walletsFail: true,
    );
    await _tapUpdateRecurringButton(tester);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));

    expect(saveNotifier().lastUpdateArgs?['accountId'], 'w_personal');
  });

  testWidgets('editing a series without a wallet does not give it the default '
      'one', (tester) async {
    final saveNotifier = await pumpPersonalEditor(
      tester,
      _recurringExpense(id: 'exp_unassigned'),
    );
    expect(find.text('No wallet'), findsOneWidget);
    expect(find.text('Personal Wallet'), findsNothing);
    await _tapUpdateRecurringButton(tester);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));

    expect(saveNotifier().updateCalled, isTrue);
    expect(saveNotifier().lastUpdateArgs?['accountId'], isNull);
  });

  for (final (from, to, stored) in [
    ('Personal Wallet', 'No wallet', null),
    ('No wallet', 'Personal Wallet', 'w_personal'),
  ]) {
    testWidgets('a series can change from "$from" to "$to"', (tester) async {
      final saveNotifier = await pumpPersonalEditor(
        tester,
        _recurringExpense(
          id: 'exp_wallet',
          accountId: stored == null ? 'w_personal' : null,
        ),
      );
      expect(find.text(from), findsOneWidget);
      await tester.ensureVisible(find.text('Wallet').first);
      await tester.tap(find.text('Wallet').first);
      await tester.pumpAndSettle();
      // Both are offered, and what the series has is the one marked.
      expect(
        tester
            .widgetList<ListTile>(find.byType(ListTile))
            .map((tile) => (tile.title as Text?)?.data),
        ['No wallet', 'Personal Wallet'],
      );
      await tester.tap(find.widgetWithText(ListTile, to));
      await tester.pumpAndSettle();
      expect(find.text(to), findsOneWidget);
      expect(find.text(from), findsNothing);
      await _tapUpdateRecurringButton(tester);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 5));

      expect(saveNotifier().updateCalled, isTrue);
      expect(saveNotifier().lastUpdateArgs?['accountId'], stored);
    });
  }

  group('recurring item kind', () {
    Finder kind(String name) => menuOption(switch (name) {
      'bills' => 'Bills & subscriptions',
      'income' => 'Income',
      _ => 'Reminder',
    });

    testWidgets('a new item offers bills, income and reminder', (tester) async {
      await pumpPersonalEditor(tester, null);
      expect(find.text('Wallet'), findsOneWidget);
      await openDropdown(tester, typeRow);
      expect(
        menuOption('Bills & subscriptions', selected: true),
        findsOneWidget,
      );
      expect(kind('income'), findsOneWidget);
      expect(kind('reminder'), findsOneWidget);

      await tester.tap(kind('reminder'));
      await tester.pumpAndSettle();
      // A reminder hides its financial fields and explains itself.
      expect(find.text('Wallet'), findsNothing);
      expect(
        find.text(
          "Reminders don't create transactions or affect balances, budgets or reports.",
        ),
        findsOneWidget,
      );

      await openDropdown(tester, typeRow);
      await tester.tap(kind('bills'));
      await tester.pumpAndSettle();
      expect(find.text('Wallet'), findsOneWidget);
    });

    testWidgets('the reminder type starts a new item as a reminder', (
      tester,
    ) async {
      await pumpPersonalEditor(tester, null, type: 'reminder');
      expect(find.text('Wallet'), findsNothing);
      await openDropdown(tester, typeRow);
      expect(menuOption('Reminder', selected: true), findsOneWidget);
    });

    testWidgets('an existing expense cannot become income', (tester) async {
      await pumpPersonalEditor(tester, _recurringExpense(id: 'exp_kind'));
      await openDropdown(tester, typeRow);
      expect(
        menuOption('Bills & subscriptions', selected: true),
        findsOneWidget,
      );
      expect(kind('income'), findsNothing);
      expect(kind('reminder'), findsOneWidget);
    });

    testWidgets('an existing income cannot become an expense', (tester) async {
      await pumpPersonalEditor(
        tester,
        _recurringExpense(id: 'inc_kind', type: 'income', category: 'salary'),
        type: 'income',
      );
      await openDropdown(tester, typeRow);
      expect(kind('bills'), findsNothing);
      expect(menuOption('Income', selected: true), findsOneWidget);
      expect(kind('reminder'), findsOneWidget);
    });

    testWidgets('a reminder converts back only to its own type', (
      tester,
    ) async {
      await pumpPersonalEditor(
        tester,
        _recurringExpense(
          id: 'rem_kind',
          amount: 0,
          type: 'income',
          recurrenceRule: RecurrenceRule(
            frequency: 'monthly',
            anchorDate: DateTime(2026, 1, 1),
            isReminder: true,
          ),
        ),
        type: 'income',
      );
      await openDropdown(tester, typeRow);
      expect(kind('bills'), findsNothing);
      expect(kind('income'), findsOneWidget);
      expect(find.text('Wallet'), findsNothing);

      await tester.tap(kind('income'));
      await tester.pumpAndSettle();
      expect(find.text('Wallet'), findsOneWidget);
    });

    testWidgets('a stopped reminder explains why it cannot convert', (
      tester,
    ) async {
      await pumpPersonalEditor(
        tester,
        _recurringExpense(
          id: 'rem_stopped',
          amount: 0,
          recurrenceRule: RecurrenceRule(
            frequency: 'monthly',
            anchorDate: DateTime(2026, 1, 1),
            endDate: DateTime(2026, 3, 1),
            stoppedAt: DateTime(2026, 3, 2),
            isReminder: true,
          ),
        ),
      );
      await openDropdown(tester, typeRow);
      expect(kind('bills'), findsNothing);
      expect(menuOption('Reminder', selected: true), findsNothing);
      expect(
        find.descendant(of: typeRow, matching: find.text('Reminder')),
        findsOneWidget,
      );
      expect(
        find.text(
          "Split, bank-detected and stopped schedules can't switch between reminder and transaction.",
        ),
        findsOneWidget,
      );
    });
  });

  testWidgets('an occurrence limit saves with its derived final date', (
    tester,
  ) async {
    final saveNotifier = await pumpPersonalEditor(
      tester,
      _recurringExpense(id: 'exp_count'),
    );
    await openDropdown(tester, endsRow);
    final afterCount = menuOption('After occurrences', selected: false);
    await tester.tap(afterCount);
    await tester.pumpAndSettle();
    final countField = find.byKey(const ValueKey('recurring-occurrence-count'));
    await tester.enterText(countField, '6');
    await tester.pumpAndSettle();
    expect(find.textContaining('of 6 due'), findsOneWidget);
    expect(find.text('After 6 times'), findsOneWidget);
    await _tapUpdateRecurringButton(tester);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));

    expect(saveNotifier().lastUpdateArgs?['occurrenceCount'], 6);
    expect(saveNotifier().lastUpdateArgs?['endDate'], DateTime(2026, 6, 1));
    // The type was not touched, so the save leaves it to the server.
    expect(saveNotifier().lastUpdateArgs?['isRecurringReminder'], isNull);
  });

  testWidgets('Ends swaps the date and count fields and hides both on Never', (
    tester,
  ) async {
    await pumpPersonalEditor(tester, null);
    final count = find.byKey(const ValueKey('recurring-occurrence-count'));
    final date = find.text('End Date');
    for (final (option, hasCount, hasDate) in [
      ('After occurrences', true, false),
      ('On a date', false, true),
      ('Never', false, false),
    ]) {
      await openDropdown(tester, endsRow);
      await tester.tap(menuOption(option, selected: false));
      await tester.pumpAndSettle();
      expect(count, hasCount ? findsOneWidget : findsNothing);
      expect(date, hasDate ? findsOneWidget : findsNothing);
    }
  });

  testWidgets('Delete button confirms and deletes the series', (tester) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final prefs = await SharedPreferences.getInstance();
    final householdRepository = _FakeHouseholdRepository(
      members: const [],
      splits: const [],
    );

    _TestRecurringTransactionsNotifier? recurringNotifier;
    final transaction = _recurringExpense(id: 'exp_delete', householdId: 'h1');

    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(() => _MockAuth()),
        ..._defaultWalletOverrides(),
        sharedPreferencesProvider.overrideWithValue(prefs),
        householdRepositoryProvider.overrideWithValue(householdRepository),
        userHouseholdsProvider('user_1').overrideWith(
          (ref) =>
              UserHouseholdsNotifier(householdRepository, 'user_1', ref)
                ..state = AsyncValue.data([
                  Household(
                    id: 'h1',
                    name: 'Test Household',
                    ownerId: 'user_1',
                    currency: 'USD',
                    createdAt: DateTime(2026, 1, 1),
                    updatedAt: DateTime(2026, 1, 1),
                  ),
                ]),
        ),
        recurringTransactionsProvider('h1').overrideWith((ref) {
          recurringNotifier = _TestRecurringTransactionsNotifier(
            ref,
            'h1',
            transaction,
          );
          return recurringNotifier!;
        }),
        householdScopeProvider.overrideWith((ref) {
          final viewMode = ref.watch(viewModeProvider).mode;
          final selected = ref.watch(selectedHouseholdProvider);
          return HouseholdScope(
            viewMode: viewMode,
            selected: selected,
            portfolioHouseholdIds: const {},
          );
        }),
        selectedHouseholdProvider.overrideWith(
          (ref) => SelectedHouseholdNotifier(ref, prefs, 'user_1'),
        ),
        viewModeProvider.overrideWith(
          (ref) => ViewModeNotifier()..setMode(ViewMode.personal),
        ),
        homeFilterProvider.overrideWith(
          (ref) => HomeFilterNotifier()..setSelectedCurrency('USD'),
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
          home: Scaffold(
            body: AddRecurringSheet(
              type: 'expense',
              existingTransaction: transaction,
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    final context = tester.element(find.byType(AddRecurringSheet));
    final l10n = AppLocalizations.of(context)!;
    final deleteButton = find.text(l10n.deleteRecurringTransaction);

    await tester.ensureVisible(deleteButton);
    await tester.pumpAndSettle();
    await tester.tap(deleteButton);
    await tester.pumpAndSettle();

    expect(find.text(l10n.delete), findsOneWidget);
    expect(find.text(l10n.skipNextOccurrence), findsNothing);

    await tester.tap(find.text(l10n.delete));
    await tester.pump();
    await tester.pumpAndSettle();

    expect(recurringNotifier, isNotNull);
    expect(recurringNotifier!.deleteCalled, isTrue);
    expect(recurringNotifier!.deletedTransactionId, transaction.id);
    expect(recurringNotifier!.skipCalled, isFalse);
    await tester.pump(const Duration(seconds: 6));
  });

  // Owner decision 2026-12-22: only its creator, the Space owner or a Space
  // admin saves, stops, replaces or deletes another member's series.
  for (final role in [HouseholdRole.member, HouseholdRole.admin]) {
    final allowed = role == HouseholdRole.admin;
    testWidgets(
      "another member's series is ${allowed ? 'managed by an admin' : 'read-only for a member'}",
      (tester) async {
        tester.view.physicalSize = const Size(800, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final prefs = await SharedPreferences.getInstance();
        final householdRepository = _FakeHouseholdRepository(
          members: [
            _member('user_1', 'Me', role: role),
            _member('user_2', 'Other'),
          ],
          splits: const [],
        );
        final transaction = _recurringExpense(
          id: 'exp_other',
          householdId: 'h1',
        ).copyWith(userId: 'user_2');

        final container = ProviderContainer(
          overrides: [
            authProvider.overrideWith(() => _MockAuth()),
            ..._defaultWalletOverrides(),
            sharedPreferencesProvider.overrideWithValue(prefs),
            householdRepositoryProvider.overrideWithValue(householdRepository),
            householdMembersProvider('h1').overrideWith(
              (ref) =>
                  HouseholdMembersNotifier(householdRepository, 'h1')
                    ..state = AsyncValue.data(householdRepository.members),
            ),
            recurringTransactionsProvider('h1').overrideWith(
              (ref) =>
                  _TestRecurringTransactionsNotifier(ref, 'h1', transaction),
            ),
            householdScopeProvider.overrideWith((ref) {
              final viewMode = ref.watch(viewModeProvider).mode;
              final selected = ref.watch(selectedHouseholdProvider);
              return HouseholdScope(
                viewMode: viewMode,
                selected: selected,
                portfolioHouseholdIds: const {},
              );
            }),
            selectedHouseholdProvider.overrideWith(
              (ref) => SelectedHouseholdNotifier(ref, prefs, 'user_1'),
            ),
            viewModeProvider.overrideWith(
              (ref) => ViewModeNotifier()..setMode(ViewMode.personal),
            ),
            homeFilterProvider.overrideWith(
              (ref) => HomeFilterNotifier()..setSelectedCurrency('USD'),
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
              home: Scaffold(
                body: AddRecurringSheet(
                  type: 'expense',
                  existingTransaction: transaction,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final context = tester.element(find.byType(AddRecurringSheet));
        final l10n = AppLocalizations.of(context)!;
        final matcher = allowed ? findsOneWidget : findsNothing;
        expect(find.byType(MonekoSheetConfirmButton), matcher);
        expect(find.byKey(const ValueKey('recurring-stop-schedule')), matcher);
        expect(find.text(l10n.deleteRecurringTransaction), matcher);
        // A member is told why the series is read-only.
        expect(
          find.text(l10n.recurringSpaceManageRestricted),
          allowed ? findsNothing : findsOneWidget,
        );
        await tester.pump(const Duration(seconds: 6));
      },
    );
  }

  testWidgets('Delete dialog cancellation leaves the series unchanged', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final prefs = await SharedPreferences.getInstance();
    final householdRepository = _FakeHouseholdRepository(
      members: const [],
      splits: const [],
    );

    _TestRecurringTransactionsNotifier? recurringNotifier;
    final transaction = _recurringExpense(id: 'exp_skip', householdId: 'h1');

    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(() => _MockAuth()),
        ..._defaultWalletOverrides(),
        sharedPreferencesProvider.overrideWithValue(prefs),
        householdRepositoryProvider.overrideWithValue(householdRepository),
        userHouseholdsProvider('user_1').overrideWith(
          (ref) =>
              UserHouseholdsNotifier(householdRepository, 'user_1', ref)
                ..state = AsyncValue.data([
                  Household(
                    id: 'h1',
                    name: 'Test Household',
                    ownerId: 'user_1',
                    currency: 'USD',
                    createdAt: DateTime(2026, 1, 1),
                    updatedAt: DateTime(2026, 1, 1),
                  ),
                ]),
        ),
        recurringTransactionsProvider('h1').overrideWith((ref) {
          recurringNotifier = _TestRecurringTransactionsNotifier(
            ref,
            'h1',
            transaction,
          );
          return recurringNotifier!;
        }),
        householdScopeProvider.overrideWith((ref) {
          final viewMode = ref.watch(viewModeProvider).mode;
          final selected = ref.watch(selectedHouseholdProvider);
          return HouseholdScope(
            viewMode: viewMode,
            selected: selected,
            portfolioHouseholdIds: const {},
          );
        }),
        selectedHouseholdProvider.overrideWith(
          (ref) => SelectedHouseholdNotifier(ref, prefs, 'user_1'),
        ),
        viewModeProvider.overrideWith(
          (ref) => ViewModeNotifier()..setMode(ViewMode.personal),
        ),
        homeFilterProvider.overrideWith(
          (ref) => HomeFilterNotifier()..setSelectedCurrency('USD'),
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
          home: Scaffold(
            body: AddRecurringSheet(
              type: 'expense',
              existingTransaction: transaction,
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    final context = tester.element(find.byType(AddRecurringSheet));
    final l10n = AppLocalizations.of(context)!;
    final deleteButton = find.text(l10n.deleteRecurringTransaction);

    await tester.ensureVisible(deleteButton);
    await tester.pumpAndSettle();
    await tester.tap(deleteButton);
    await tester.pumpAndSettle();

    await tester.tap(find.text(l10n.cancel));
    await tester.pump();
    await tester.pumpAndSettle();

    expect(recurringNotifier, isNull);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets(
    'Edit in personal view exposes space selection and saves moved scope with the chosen wallet',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final householdRepository = _FakeHouseholdRepository(
        members: <HouseholdMember>[
          _member('user_1', 'Alice'),
          _member('user_2', 'Bob'),
        ],
        splits: const [],
      );

      final households = <Household>[
        Household(
          id: 'h1',
          name: 'Test Household',
          ownerId: 'user_1',
          currency: 'USD',
          createdAt: DateTime(2026, 1, 1),
          updatedAt: DateTime(2026, 1, 1),
        ),
        Household(
          id: 'p1',
          name: 'Private Space',
          ownerId: 'user_1',
          currency: 'USD',
          isPortfolio: true,
          createdAt: DateTime(2026, 1, 1),
          updatedAt: DateTime(2026, 1, 1),
        ),
      ];
      final personalWallets = <WalletEntity>[
        _wallet(id: 'w_personal_default', name: 'Cash', isDefault: true),
        _wallet(id: 'w_personal_alt', name: 'Main Card'),
      ];
      final householdWallets = <WalletEntity>[
        _wallet(
          id: 'w_household_default',
          name: 'Shared Wallet',
          householdId: 'h1',
          isDefault: true,
        ),
        _wallet(id: 'w_household_alt', name: 'Family Card', householdId: 'h1'),
      ];

      _TestRecurringSaveNotifier? saveNotifier;

      final container = ProviderContainer(
        overrides: [
          recurringTransactionSaveProvider.overrideWith((ref) {
            saveNotifier = _TestRecurringSaveNotifier(ref);
            return saveNotifier!;
          }),
          authProvider.overrideWith(() => _MockAuth()),
          sharedPreferencesProvider.overrideWithValue(prefs),
          householdRepositoryProvider.overrideWithValue(householdRepository),
          userHouseholdsProvider('user_1').overrideWith(
            (ref) =>
                UserHouseholdsNotifier(householdRepository, 'user_1', ref)
                  ..state = AsyncValue.data(households),
          ),
          walletsByHouseholdIdProvider(
            null,
          ).overrideWith((ref) async => personalWallets),
          walletsByHouseholdIdProvider(
            'h1',
          ).overrideWith((ref) async => householdWallets),
          walletsByCurrencyProvider(
            const WalletsCurrencyQuery(householdId: null, currency: 'USD'),
          ).overrideWith((ref) async => personalWallets),
          walletsByCurrencyProvider(
            const WalletsCurrencyQuery(householdId: 'h1', currency: 'USD'),
          ).overrideWith((ref) async => householdWallets),
          householdMembersProvider('h1').overrideWith(
            (ref) => HouseholdMembersNotifier(householdRepository, 'h1'),
          ),
          householdScopeProvider.overrideWith((ref) {
            final viewMode = ref.watch(viewModeProvider).mode;
            final selected = ref.watch(selectedHouseholdProvider);
            return HouseholdScope(
              viewMode: viewMode,
              selected: selected,
              portfolioHouseholdIds: const {'p1'},
            );
          }),
          selectedHouseholdProvider.overrideWith(
            (ref) => SelectedHouseholdNotifier(ref, prefs, 'user_1'),
          ),
          viewModeProvider.overrideWith(
            (ref) => ViewModeNotifier()..setMode(ViewMode.personal),
          ),
          homeFilterProvider.overrideWith(
            (ref) => HomeFilterNotifier()..setSelectedCurrency('USD'),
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
            home: Scaffold(
              body: AddRecurringSheet(
                type: 'expense',
                existingTransaction: _recurringExpense(
                  id: 'exp_move_scope',
                  accountId: 'w_personal_default',
                  recurrenceRule: RecurrenceRule(
                    frequency: 'monthly',
                    anchorDate: DateTime(2026, 1, 1),
                    endDate: DateTime(2026, 12, 31),
                    interval: 2,
                    reminderEnabled: true,
                    reminderValue: 3,
                    reminderUnit: 'days',
                    dueTime: '09:00:00',
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      final context = tester.element(find.byType(AddRecurringSheet));
      final l10n = AppLocalizations.of(context)!;

      expect(find.text(l10n.space), findsOneWidget);

      await tester.tap(find.text(l10n.space));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Test Household').last);
      await tester.pumpAndSettle();

      await tester.tap(find.text(l10n.wallet));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Family Card').last);
      await tester.pumpAndSettle();

      await _tapUpdateRecurringButton(tester);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));

      expect(saveNotifier, isNotNull);
      expect(saveNotifier!.updateCalled, isTrue);
      expect(saveNotifier!.lastUpdateArgs?['householdId'], 'h1');
      expect(saveNotifier!.lastUpdateArgs?['previousHouseholdId'], isNull);
      expect(saveNotifier!.lastUpdateArgs?['accountId'], 'w_household_alt');
      expect(saveNotifier!.lastUpdateArgs?['frequency'], 'monthly');
      expect(saveNotifier!.lastUpdateArgs?['interval'], 2);
      expect(saveNotifier!.lastUpdateArgs?['endDate'], DateTime(2026, 12, 31));
      expect(saveNotifier!.lastUpdateArgs?['hasReminder'], isTrue);
      expect(saveNotifier!.lastUpdateArgs?['reminderValue'], 3);
      expect(saveNotifier!.lastUpdateArgs?['reminderUnit'], 'days');
      expect(saveNotifier!.lastUpdateArgs?['dueTime'], '09:00:00');
      await tester.pump(const Duration(seconds: 6));
    },
  );

  for (final dueTime in <String?>[null, '15:30:00']) {
    testWidgets('daily time picker preserves and saves due time $dueTime', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final prefs = await SharedPreferences.getInstance();
      final repository = _FakeHouseholdRepository(
        members: const [],
        splits: const [],
      );
      late _TestRecurringSaveNotifier save;
      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(_MockAuth.new),
          sharedPreferencesProvider.overrideWithValue(prefs),
          householdRepositoryProvider.overrideWithValue(repository),
          userHouseholdsProvider('user_1').overrideWith(
            (ref) => UserHouseholdsNotifier(
              repository,
              'user_1',
              ref,
              initialHouseholds: const [],
            ),
          ),
          ..._defaultWalletOverrides(),
          selectedHouseholdProvider.overrideWith(
            (ref) => SelectedHouseholdNotifier(ref, prefs, 'user_1'),
          ),
          viewModeProvider.overrideWith(
            (ref) => ViewModeNotifier()..setMode(ViewMode.personal),
          ),
          homeFilterProvider.overrideWith(
            (ref) => HomeFilterNotifier()..setSelectedCurrency('USD'),
          ),
          recurringTransactionSaveProvider.overrideWith((ref) {
            save = _TestRecurringSaveNotifier(ref);
            return save;
          }),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: ThemeData(platform: TargetPlatform.android),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(alwaysUse24HourFormat: true),
              child: child!,
            ),
            home: Scaffold(
              body: AddRecurringSheet(
                type: 'expense',
                existingTransaction: _recurringExpense(
                  id: 'daily-due-time',
                  recurrenceRule: RecurrenceRule(
                    frequency: 'daily',
                    anchorDate: DateTime(2026, 1, 1),
                    dueTime: dueTime,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(dueTime == null ? '09:00' : '15:30'), findsOneWidget);
      await tester.ensureVisible(find.text('Time'));
      await tester.tap(find.text('Time'));
      await tester.pumpAndSettle();
      expect(find.byType(TimePickerDialog), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text(dueTime == null ? '09:00' : '15:30'), findsOneWidget);
      await tester.tap(find.text('Time'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Switch to text input mode'));
      await tester.pumpAndSettle();
      final fields = find.descendant(
        of: find.byType(TimePickerDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(fields.at(0), '16');
      await tester.enterText(fields.at(1), '45');
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text('16:45'), findsOneWidget);
      await _tapUpdateRecurringButton(tester);
      await tester.pumpAndSettle();
      expect(save.lastUpdateArgs?['dueTime'], '16:45:00');
      expect(save.lastUpdateArgs?['frequency'], 'daily');
      await tester.pump(const Duration(seconds: 6));
    });
  }

  testWidgets(
    'recurring editor displays category and lets you change frequency',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final prefs = await SharedPreferences.getInstance();
      final householdRepository = _FakeHouseholdRepository(
        members: const [],
        splits: const [],
      );
      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(() => _MockAuth()),
          sharedPreferencesProvider.overrideWithValue(prefs),
          householdRepositoryProvider.overrideWithValue(householdRepository),
          userHouseholdsProvider('user_1').overrideWith(
            (ref) => UserHouseholdsNotifier(
              householdRepository,
              'user_1',
              ref,
              initialHouseholds: const [],
            ),
          ),
          ..._defaultWalletOverrides(),
          householdScopeProvider.overrideWith((ref) {
            final viewMode = ref.watch(viewModeProvider).mode;
            final selected = ref.watch(selectedHouseholdProvider);
            return HouseholdScope(
              viewMode: viewMode,
              selected: selected,
              portfolioHouseholdIds: const {},
            );
          }),
          selectedHouseholdProvider.overrideWith(
            (ref) => SelectedHouseholdNotifier(ref, prefs, 'user_1'),
          ),
          viewModeProvider.overrideWith(
            (ref) => ViewModeNotifier()..setMode(ViewMode.personal),
          ),
          homeFilterProvider.overrideWith(
            (ref) => HomeFilterNotifier()..setSelectedCurrency('USD'),
          ),
          userCategoryListsProvider.overrideWith(
            (ref) async => const UserCategoryLists(
              expenseCategories: ['food', 'rent'],
              incomeCategories: ['salary'],
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: AddRecurringSheet(type: 'expense')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Category'), findsOneWidget);
      final frequency = find.text('Frequency');
      await tester.scrollUntilVisible(
        frequency,
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(frequency);
      await tester.pumpAndSettle();
      expect(find.text('Weekly'), findsOneWidget);
      await tester.tap(find.text('Weekly'));
      await tester.pumpAndSettle();
      expect(find.text('Weekly'), findsOneWidget);
    },
  );

  for (final remember in [false, true]) {
    testWidgets(
      'editing a series category asks to remember it; Yes: $remember',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final database = MonekoDatabase.inMemory();
        addTearDown(database.close);
        final prefs = await SharedPreferences.getInstance();
        final householdRepository = _FakeHouseholdRepository(
          members: const [],
          splits: const [],
        );
        final container = ProviderContainer(
          overrides: [
            recurringTransactionSaveProvider.overrideWith(
              (ref) => _TestRecurringSaveNotifier(ref),
            ),
            localDatabaseProvider.overrideWith((ref) async => database),
            // Keep the queued write in the outbox so the test can read it.
            mobileOutboxDrainerProvider.overrideWithValue(
              MobileOutboxDrainer(() => Completer<SyncCoordinator>().future),
            ),
            authProvider.overrideWith(() => _MockAuth()),
            sharedPreferencesProvider.overrideWithValue(prefs),
            householdRepositoryProvider.overrideWithValue(householdRepository),
            userHouseholdsProvider('user_1').overrideWith(
              (ref) => UserHouseholdsNotifier(
                householdRepository,
                'user_1',
                ref,
                initialHouseholds: const [],
              ),
            ),
            ..._defaultWalletOverrides(),
            householdScopeProvider.overrideWith((ref) {
              final viewMode = ref.watch(viewModeProvider).mode;
              final selected = ref.watch(selectedHouseholdProvider);
              return HouseholdScope(
                viewMode: viewMode,
                selected: selected,
                portfolioHouseholdIds: const {},
              );
            }),
            selectedHouseholdProvider.overrideWith(
              (ref) => SelectedHouseholdNotifier(ref, prefs, 'user_1'),
            ),
            viewModeProvider.overrideWith(
              (ref) => ViewModeNotifier()..setMode(ViewMode.personal),
            ),
            homeFilterProvider.overrideWith(
              (ref) => HomeFilterNotifier()..setSelectedCurrency('USD'),
            ),
            userCategoryListsProvider.overrideWith(
              (ref) async => const UserCategoryLists(
                expenseCategories: ['groceries', 'rent'],
                incomeCategories: ['salary'],
              ),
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
              home: Scaffold(
                body: AddRecurringSheet(
                  type: 'expense',
                  existingTransaction: _recurringExpense(
                    id: 'series-1',
                    description: 'ジムの会費',
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        container.read(recurringTransactionSaveProvider);

        await tester.tap(find.text('Category'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Groceries').last);
        await tester.pumpAndSettle();
        await _tapUpdateRecurringButton(tester);
        await tester.pumpAndSettle();

        expect(find.text('Remember this category?'), findsOneWidget);
        expect(
          find.text('ジムの会費 will be saved as Groceries from now on.'),
          findsOneWidget,
        );
        expect(await database.getOutboxMutations(), isEmpty);
        await tester.tap(find.text(remember ? 'Yes' : 'No'));
        await tester.pumpAndSettle();

        final mutations = await database.getOutboxMutations();
        if (remember) {
          expect(mutations.single.operation, 'set_preference');
          expect(
            (jsonDecode(mutations.single.payloadJson) as Map)['requestBody'],
            {
              'action': 'set_preference',
              'expenseId': 'series-1',
              'category': 'groceries',
            },
          );
          final remembered = await database.getCategoryPreferences(
            userId: 'user_1',
            householdId: null,
          );
          expect(remembered.single.label, 'ジムの会費');
          expect(remembered.single.anchorKind, 'description');
        } else {
          expect(mutations, isEmpty);
        }
        // No category rule is written by either answer.
        expect(
          await database.getCategoryRemapPreferences(userId: 'user_1'),
          isEmpty,
        );
        await tester.pump(const Duration(seconds: 8));
      },
    );
  }
}
