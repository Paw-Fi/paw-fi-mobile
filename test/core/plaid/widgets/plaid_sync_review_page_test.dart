import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/plaid/models/bank_sync_review_session.dart';
import 'package:moneko/core/plaid/models/synced_transaction.dart';
import 'package:moneko/core/plaid/widgets/plaid_sync_review_page.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _SignedOut extends Auth {
  @override
  AppUser build() => AppUser.empty;
}

/// Records the opening balance of each wallet edit instead of sending it.
class _RecordingWalletActions extends WalletActions {
  _RecordingWalletActions(super.ref);

  final edits = <({String? name, int? openingBalanceCents})>[];

  @override
  Future<void> updateAccount({
    required String walletId,
    String? name,
    String? icon,
    String? color,
    String? logoUrl,
    int? openingBalanceCents,
    int? goalAmountCents,
    String? currency,
    bool includeGoalAmount = false,
    bool includeLogoUrl = false,
    bool? isDefault,
    bool? excludeFromAnalytics,
    bool invalidate = true,
  }) async {
    edits.add((name: name, openingBalanceCents: openingBalanceCents));
  }
}

void main() {
  group('editing the linked wallet', () {
    setUpAll(() async {
      SharedPreferences.setMockInitialValues({});
      await Supabase.initialize(
        url: 'http://localhost',
        anonKey: 'fixture',
        authOptions: const FlutterAuthClientOptions(
          localStorage: EmptyLocalStorage(),
          detectSessionInUri: false,
        ),
        httpClient: MockClient(
          (request) async => http.Response(
            jsonEncode(
              request.url.path.endsWith('connection_sync_snapshot')
                  ? {
                      'last_successful_sync_at': '2026-12-01T08:00:00Z',
                      'metadata': {
                        'plaid_sync_status': {
                          'initial_update_complete': true,
                          'historical_update_complete': true,
                        },
                      },
                    }
                  : {'items': <Object>[], 'has_more': false},
            ),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          ),
        ),
      );
    });

    Future<_RecordingWalletActions> openEditSheet(WidgetTester tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith(_SignedOut.new),
            walletActionsProvider.overrideWith(_RecordingWalletActions.new),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: PlaidSyncReviewPage(
              session: BankSyncReviewSession(
                connectionId: 'connection-1',
                flowReason: null,
                provider: 'other',
                targetHouseholdId: null,
                accounts: [
                  BankSyncReviewAccount.fromJson(const {
                    'id': 'bank-1',
                    'name': 'Checking',
                    'currency': 'USD',
                    'linkedWallet': {
                      'id': 'wallet-1',
                      'name': 'Checking',
                      'opening_balance_cents': -123456,
                    },
                  }, defaultAccountName: 'Account'),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      return ProviderScope.containerOf(
            tester.element(find.byType(PlaidSyncReviewPage)),
          ).read(walletActionsProvider)
          as _RecordingWalletActions;
    }

    Future<void> save(WidgetTester tester) async {
      await tester.tap(find.byType(MonekoSheetConfirmButton));
      await tester.pumpAndSettle();
    }

    // The bank sync moves the opening balance on the server: sent back
    // unchanged, the one shown here would undo that.
    testWidgets('leaves the unchanged opening balance out', (tester) async {
      final actions = await openEditSheet(tester);
      await tester.enterText(find.byType(TextField).first, 'Daily');
      await save(tester);
      expect(actions.edits, [(name: 'Daily', openingBalanceCents: null)]);
    });

    testWidgets('sends an opening balance the user changed', (tester) async {
      final actions = await openEditSheet(tester);
      await tester.ensureVisible(find.text('-1234.56'));
      await tester.tap(find.text('-1234.56'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.refresh).last);
      await tester.pump();
      await tester.tap(find.text('7').last);
      await tester.pump();
      await tester.tap(find.byIcon(Icons.check).last);
      await tester.pumpAndSettle();
      await save(tester);
      expect(actions.edits, [(name: 'Checking', openingBalanceCents: 700)]);
    });
  });

  group('plaidSyncPayloadRequiresReconnect', () {
    for (final errorCode in const [
      'ITEM_LOGIN_REQUIRED',
      'ACCESS_NOT_GRANTED',
      'ADDITIONAL_CONSENT_REQUIRED',
      'ITEM_LOCKED',
      'NO_ACCOUNTS',
      'USER_SETUP_REQUIRED',
    ]) {
      test('recognizes $errorCode as a user-action state', () {
        expect(
          plaidSyncPayloadRequiresReconnect({
            'connections': [
              {'errorCode': errorCode},
            ],
          }),
          isTrue,
        );
      });
    }

    test('does not classify retryable errors as reconnect states', () {
      expect(
        plaidSyncPayloadRequiresReconnect({
          'connections': [
            {'errorCode': 'SYNC_NETWORK_ERROR'},
          ],
        }),
        isFalse,
      );
    });

    test('does not infer reconnect state from English error text', () {
      expect(
        plaidSyncPayloadRequiresReconnect({
          'connections': [
            {'error': 'Bank re-authentication is required'},
          ],
        }),
        isFalse,
      );
    });
  });

  group('plaidClassificationOverrideRpcName', () {
    test('uses the grouped override for classification-review rows', () {
      final transaction = _transaction(
        classificationReviewState: 'needs_review',
      );

      expect(
        plaidClassificationOverrideRpcName(transaction),
        'set_transaction_analytics_override_group_v1',
      );
    });

    test('uses the single override for transfer-suggestion-only rows', () {
      final transaction = _transaction();

      expect(
        plaidClassificationOverrideRpcName(transaction),
        'set_transaction_analytics_override_v1',
      );
    });
  });
}

SyncedTransaction _transaction({
  String classificationReviewState = 'not_required',
}) {
  return SyncedTransaction(
    expense: ExpenseEntry(
      id: 'expense-1',
      date: DateTime(2026, 9, 17),
      amountCents: 85400,
      createdAt: DateTime(2026, 9, 17),
    ),
    isRecurring: false,
    recurrenceRule: null,
    classificationReviewState: classificationReviewState,
  );
}
