import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moneko/features/auth/domain/app_user.dart';
import 'package:moneko/features/auth/presentation/states/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/analytics_data.dart';
import 'package:moneko/features/home/presentation/state/analytics_notifier.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/home/presentation/state/transaction_edit_notifier.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/space_transaction_permissions_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _MockSupabaseClient extends Mock implements SupabaseClient {}

class _MockFunctionsClient extends Mock implements FunctionsClient {}

class _MockHouseholdRepository extends Mock implements HouseholdRepository {}

class _TestAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'member', email: 'member@test.com');
}

class _FakeAnalyticsNotifier extends AnalyticsNotifier {
  _FakeAnalyticsNotifier(super.ref) : super() {
    state = AnalyticsData();
  }

  @override
  Future<void> loadData(
    String userId, {
    int retryCount = 0,
    bool forceReload = false,
  }) async {}
}

/// Members of the Space as already loaded.
class _LoadedMembersNotifier extends HouseholdMembersNotifier {
  _LoadedMembersNotifier(String householdId, this.members)
    : super(_MockHouseholdRepository(), householdId);

  final List<HouseholdMember>? members;

  @override
  Future<void> load() async {
    final loaded = members;
    state = loaded == null
        ? const AsyncValue.loading()
        : AsyncValue.data(loaded);
  }
}

const _space = '22222222-2222-4222-8222-222222222222';
const _othersExpenseId = '11111111-1111-4111-8111-111111111111';

HouseholdMember _member(String userId, HouseholdRole role) {
  final now = DateTime(2026, 1, 1);
  return HouseholdMember(
    id: 'membership_$userId',
    householdId: _space,
    userId: userId,
    role: role,
    joinedAt: now,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  late _MockSupabaseClient supabase;
  late _MockFunctionsClient functions;

  setUpAll(() => registerFallbackValue(<String, dynamic>{}));

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    supabase = _MockSupabaseClient();
    functions = _MockFunctionsClient();
    when(() => supabase.functions).thenReturn(functions);
  });

  final othersExpense = ExpenseEntry(
    id: _othersExpenseId,
    userId: 'creator',
    householdId: _space,
    date: DateTime(2026, 5, 7),
    amountCents: 1200,
    currency: 'EUR',
    category: 'food',
    createdAt: DateTime(2026, 5, 7, 10),
    type: 'expense',
  );

  ProviderContainer container(HouseholdRole? callerRole) {
    final members = callerRole == null
        ? null
        : [
            _member('creator', HouseholdRole.owner),
            _member('member', callerRole),
          ];
    final created = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_TestAuth.new),
        analyticsProvider.overrideWith(_FakeAnalyticsNotifier.new),
        transactionEditSupabaseClientProvider.overrideWithValue(supabase),
        householdMembersProvider.overrideWith(
          (ref, householdId) => _LoadedMembersNotifier(householdId, members),
        ),
      ],
    );
    addTearDown(created.dispose);
    created.read(analyticsProvider).pendingExpenses;
    created.read(analyticsProvider.notifier).state = AnalyticsData(
      pendingExpenses: [othersExpense],
    );
    return created;
  }

  group('another member\'s Space expense', () {
    test(
      'an ordinary member is refused before any local or remote change',
      () async {
        final scope = container(HouseholdRole.member);
        final notifier = scope.read(transactionEditProvider.notifier);

        expect(
          await notifier.deleteExpensesOptimistically([othersExpense]),
          isFalse,
        );
        expect(
          scope.read(transactionEditProvider).error,
          contains('Space admin'),
        );
        expect(
          await notifier.updateExpense(_othersExpenseId, {
            'category': 'groceries',
          }, originalExpense: othersExpense),
          TransactionEditResult.failed,
        );
        expect(
          await notifier.updateExpensesBatch(
            entries: [othersExpense],
            updates: const {'category': 'groceries'},
            householdId: _space,
            currencies: const ['EUR'],
            descriptorsById: const {},
          ),
          isFalse,
        );

        verifyNever(() => functions.invoke(any(), body: any(named: 'body')));
        expect(
          scope.read(analyticsProvider).pendingExpenses.single.category,
          'food',
        );
        expect(
          scope.read(
            canManageSpaceTransactionProvider(
              spaceTransactionOwnershipOf(othersExpense),
            ),
          ),
          isFalse,
        );
      },
    );

    test('an admin is let through to the server', () async {
      final scope = container(HouseholdRole.admin);
      expect(
        scope.read(
          canManageSpaceTransactionProvider(
            spaceTransactionOwnershipOf(othersExpense),
          ),
        ),
        isTrue,
      );
      when(
        () => functions.invoke('delete-expense', body: any(named: 'body')),
      ).thenThrow(
        const FunctionException(
          status: 422,
          details: {'success': false, 'code': 'SETTLED_EXPENSE_LOCKED'},
        ),
      );

      final deleted = await scope
          .read(transactionEditProvider.notifier)
          .deleteExpensesOptimistically([othersExpense]);

      // The server's final refusal restores the row and explains why.
      expect(deleted, isFalse);
      verify(
        () => functions.invoke('delete-expense', body: any(named: 'body')),
      ).called(1);
      expect(
        scope.read(transactionEditProvider).error,
        contains('recorded settlement'),
      );
      expect(
        scope.read(analyticsProvider).pendingExpenses.map((entry) => entry.id),
        [_othersExpenseId],
      );
    });

    test('while the role is unknown the server decides', () async {
      final scope = container(null);
      expect(
        scope.read(
          canManageSpaceTransactionProvider(
            spaceTransactionOwnershipOf(othersExpense),
          ),
        ),
        isNull,
      );
      when(
        () => functions.invoke('delete-expense', body: any(named: 'body')),
      ).thenThrow(
        const FunctionException(
          status: 403,
          details: {'success': false, 'code': 'SPACE_ROLE_REQUIRED'},
        ),
      );
      expect(
        await scope
            .read(transactionEditProvider.notifier)
            .deleteExpensesOptimistically([othersExpense]),
        isFalse,
      );
      expect(
        scope.read(transactionEditProvider).error,
        contains('Space admin'),
      );
    });
  });
}
