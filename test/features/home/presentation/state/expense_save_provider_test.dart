import 'dart:convert';
import 'dart:async';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/core/sync/transaction_write_refusal.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/features/auth/domain/app_user.dart';
import 'package:moneko/features/auth/presentation/states/auth.dart';
import 'package:moneko/features/home/presentation/models/parsed_expense.dart';
import 'package:moneko/features/home/presentation/state/expense_save_providers.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/home/presentation/widgets/custom_split_sheet.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _TestAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'user_1', email: 'user@example.com');
}

void main() {
  late Future<http.Response> Function(http.Request request) requestHandler;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'anon',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient((request) => requestHandler(request)),
    );
  });

  for (final marker in [true, false]) {
    test(
        'saveExpense sends client mutation metadata and true-only blocker=$marker',
        () async {
      final transactionOccurredAt = DateTime.utc(2026, 4, 20, 18, 45, 27);
      Map<String, dynamic>? capturedSaveBody;
      requestHandler = (request) async {
        if (request.url.path.endsWith('/functions/v1/save-expense')) {
          capturedSaveBody = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {
                'id': 'expense_1',
                'user_id': 'user_1',
                'date': '2026-04-20',
                'category': 'food',
                'amount_cents': 1250,
                'currency': 'EUR',
                'merchant_id': 'merchant-tesco',
                'merchant_structured_name': 'Tesco',
                'type': 'expense',
                'created_at': '2026-04-20T10:00:00.000Z',
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        return http.Response(
          jsonEncode({'success': false, 'error': 'unexpected request'}),
          404,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      };

      final container = ProviderContainer(overrides: [
        authProvider.overrideWith(_TestAuth.new),
        householdScopeProvider.overrideWithValue(
          const HouseholdScope(
            viewMode: ViewMode.personal,
            selected: SelectedHouseholdState(),
            portfolioHouseholdIds: {},
          ),
        ),
      ]);
      addTearDown(container.dispose);

      final saved = await container
          .read(expenseSaveNotifierProvider.notifier)
          .saveExpense(
            expense: ParsedExpense(
              amount: 12.50,
              category: 'food',
              currency: 'EUR',
              currencySymbol: 'EUR',
              date: DateTime(2026, 4, 20),
              description: 'Lunch',
              merchantId: 'merchant-tesco',
              merchantDomain: 'tesco.com',
              merchantStructuredName: 'Tesco',
              merchantAutoResolutionBlocked: marker,
            ),
            clientRecordId: 'optimistic_abc',
            clientMutationId: 'mobile:optimistic_abc',
            idempotencyKey: 'mobile:optimistic_abc',
            clientCreatedAt: transactionOccurredAt,
            invalidateProviders: false,
          );

      expect(saved?.id, 'expense_1');
      expect(saved?.merchantId, 'merchant-tesco');
      expect(saved?.merchantDomain, 'tesco.com');
      expect(saved?.merchantStructuredName, 'Tesco');
      expect(capturedSaveBody, isNotNull);
      expect(capturedSaveBody!['clientRecordId'], 'optimistic_abc');
      expect(capturedSaveBody!['clientMutationId'], 'mobile:optimistic_abc');
      expect(capturedSaveBody!['idempotencyKey'], 'mobile:optimistic_abc');
      expect(capturedSaveBody!['merchantId'], 'merchant-tesco');
      expect(capturedSaveBody!['merchantStructuredName'], 'Tesco');
      expect(capturedSaveBody!.containsKey('merchantAutoResolutionBlocked'),
          marker);
      if (marker) {
        expect(capturedSaveBody!['merchantAutoResolutionBlocked'], true);
      }
      expect(
        capturedSaveBody!['clientCreatedAt'],
        transactionOccurredAt.toIso8601String(),
      );
    });
  }

  test('saveExpense sends household custom splits and payer user id', () async {
    Map<String, dynamic>? capturedSaveBody;
    requestHandler = (request) async {
      if (request.url.path.endsWith('/functions/v1/save-expense')) {
        capturedSaveBody = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'id': 'expense_2',
              'user_id': 'user_1',
              'household_id': 'household_1',
              'date': '2026-04-20',
              'category': 'food',
              'amount_cents': 12000,
              'currency': 'USD',
              'type': 'expense',
              'created_at': '2026-04-20T10:00:00.000Z',
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }
      return http.Response(
        jsonEncode({'success': false, 'error': 'unexpected request'}),
        404,
        headers: {'content-type': 'application/json'},
        request: request,
      );
    };
    final now = DateTime(2026, 1, 1);
    final members = [
      HouseholdMember(
        id: 'member_1',
        householdId: 'household_1',
        userId: 'user_1',
        role: HouseholdRole.owner,
        joinedAt: now,
        createdAt: now,
        updatedAt: now,
      ),
      HouseholdMember(
        id: 'member_2',
        householdId: 'household_1',
        userId: 'user_2',
        role: HouseholdRole.member,
        joinedAt: now,
        createdAt: now,
        updatedAt: now,
      ),
    ];
    final container = ProviderContainer(overrides: [
      authProvider.overrideWith(_TestAuth.new),
      householdScopeProvider.overrideWithValue(
        const HouseholdScope(
          viewMode: ViewMode.household,
          selected: SelectedHouseholdState(householdId: 'household_1'),
          portfolioHouseholdIds: {},
        ),
      ),
    ]);
    addTearDown(container.dispose);

    await container.read(expenseSaveNotifierProvider.notifier).saveExpense(
          expense: ParsedExpense(
            amount: 120,
            category: 'food',
            currency: 'USD',
            currencySymbol: r'$',
            date: DateTime(2026, 4, 20),
            description: 'Group dinner',
          ),
          householdId: 'household_1',
          customSplitType: SplitType.amount,
          customSplits: [
            MemberSplit(member: members[0], amount: 80),
            MemberSplit(member: members[1], amount: 40),
          ],
          payerUserId: 'user_2',
          queueLocalMutation: false,
          addHouseholdOptimisticData: false,
          invalidateProviders: false,
        );

    expect(capturedSaveBody, isNotNull);
    expect(capturedSaveBody!['householdId'], 'household_1');
    expect(capturedSaveBody!['isPortfolio'], isFalse);
    expect(capturedSaveBody!['payerUserId'], 'user_2');
    expect(capturedSaveBody!['customSplits'], {
      'splitType': 'amount',
      'memberSplits': [
        {'userId': 'user_1', 'amount': 80.0},
        {'userId': 'user_2', 'amount': 40.0},
      ],
    });
  });

  test(
    'an expense saved online to a Space the user left is held, not undone',
    () async {
      requestHandler = (request) async => http.Response(
        jsonEncode({
          'success': false,
          'code': 'UNAUTHORIZED',
          'error': 'Forbidden household scope',
        }),
        403,
        headers: {'content-type': 'application/json'},
        request: request,
      );
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(_TestAuth.new),
          localDatabaseProvider.overrideWith((ref) async => database),
          householdScopeProvider.overrideWithValue(
            const HouseholdScope(
              viewMode: ViewMode.household,
              selected: SelectedHouseholdState(householdId: 'household_1'),
              portfolioHouseholdIds: {},
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final saved = await container
          .read(expenseSaveNotifierProvider.notifier)
          .saveExpense(
            expense: ParsedExpense(
              amount: 12.50,
              category: 'food',
              currency: 'EUR',
              currencySymbol: 'EUR',
              date: DateTime(2026, 4, 20),
              description: '午饭',
            ),
            householdId: 'household_1',
            clientRecordId: 'optimistic_left',
            clientMutationId: 'mobile:optimistic_left',
            idempotencyKey: 'mobile:optimistic_left',
            invalidateProviders: false,
          );
      expect(saved?.id, 'optimistic_left');
      await container.read(mobileOutboxDrainerProvider).drain();

      final create = (await database.getOutboxMutations()).single;
      expect(create.status, localMutationStatusNeedsReview);
      expect(create.lastError, spaceAccessRevokedCode);
    },
  );

  test(
    'an expense in a wallet created offline is left to the outbox',
    () async {
      // Production class: the wallet's local ID reached save-expense, which
      // refused it, and the expense was rolled back.
      const localWallet = '${localWalletIdPrefix}1';
      var directSaves = 0;
      requestHandler = (request) async {
        if (request.url.path.endsWith('/functions/v1/save-expense')) {
          directSaves += 1;
        }
        return http.Response(
          jsonEncode({'success': false, 'error': 'unexpected request'}),
          404,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      };
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      await database.enqueueMutation(
        clientMutationId: 'mobile:wallet_save-wallet_1',
        entityType: 'wallet',
        entityId: localWallet,
        operation: 'invoke_function',
        payload: {
          'functionName': 'save-wallet',
          'userId': 'user_1',
          'requestBody': {'name': 'Travel', 'currency': 'EUR'},
        },
      );
      var drains = 0;
      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(_TestAuth.new),
          localDatabaseProvider.overrideWith((ref) async => database),
          mobileOutboxDrainerProvider.overrideWithValue(
            MobileOutboxDrainer(() {
              drains += 1;
              return Completer<SyncCoordinator>().future;
            }),
          ),
          householdScopeProvider.overrideWithValue(
            const HouseholdScope(
              viewMode: ViewMode.personal,
              selected: SelectedHouseholdState(),
              portfolioHouseholdIds: {},
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final saved = await container
          .read(expenseSaveNotifierProvider.notifier)
          .saveExpense(
            expense: ParsedExpense(
              amount: 12.50,
              category: 'food',
              currency: 'EUR',
              currencySymbol: 'EUR',
              date: DateTime(2026, 4, 20),
              description: 'Lunch',
            ),
            accountId: localWallet,
            clientRecordId: 'optimistic_wallet_expense',
            clientMutationId: 'mobile:optimistic_wallet_expense',
            idempotencyKey: 'mobile:optimistic_wallet_expense',
            invalidateProviders: false,
          );

      expect(directSaves, 0, reason: 'never sent with the local wallet ID');
      expect(saved?.id, 'optimistic_wallet_expense');
      expect(drains, 1, reason: 'handed to the outbox');
      final create = (await database.getOutboxMutations()).singleWhere(
        (mutation) =>
            mutation.clientMutationId == 'mobile:optimistic_wallet_expense',
      );
      expect(create.status, localMutationStatusQueued);
    },
  );
}
