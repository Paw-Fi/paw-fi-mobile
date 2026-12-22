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
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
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

  Future<MonekoDatabase> open(
    WidgetTester tester, {
    required bool isEditing,
  }) async {
    tester.view.physicalSize = const Size(800, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    if (isEditing) await database.upsertTransactions([payment]);
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_Auth.new),
        appUserContactProvider.overrideWithValue(null),
        localDatabaseProvider.overrideWith((ref) async => database),
        mobileOutboxDrainerProvider.overrideWith((_) => _PausedDrainer()),
        walletsByCurrencyProvider.overrideWith(
          (ref, query) async => [
            _wallet('everyday', 'Everyday'),
            _wallet('travel', 'Travel'),
          ],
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
                onPressed: () => showConfirmRecurringOccurrenceSheet(
                  context: context,
                  recurringTransaction: series,
                  scheduledOccurrenceDate: date,
                  existingOccurrence: isEditing
                      ? RecurringOccurrenceTimelineItem(
                          occurrenceId: 'occurrence',
                          scheduledOccurrenceDate: date,
                          status: 'confirmed',
                          amountCents: 10000,
                          currency: 'USD',
                          actualTransaction: payment,
                        )
                      : null,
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
    await tester.ensureVisible(find.text('Travel'));
    await tester.tap(find.text('Travel'));
    await tester.pumpAndSettle();
    return database;
  }

  testWidgets('a confirmed payment can be edited to "No wallet"', (
    tester,
  ) async {
    final database = await open(tester, isEditing: true);
    await tester.tap(find.widgetWithText(ListTile, 'No wallet'));
    await tester.pumpAndSettle();
    expect(find.text('No wallet'), findsOneWidget);
    expect(find.text('Travel'), findsNothing);

    await tester.ensureVisible(find.text('Save Changes'));
    await tester.tap(find.text('Save Changes'));
    for (var turn = 0; turn < 20; turn++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
    }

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

  testWidgets('confirming a payment still asks for a wallet', (tester) async {
    await open(tester, isEditing: false);

    expect(find.widgetWithText(ListTile, 'Everyday'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'No wallet'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
