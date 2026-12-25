import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/auth/domain/app_user.dart';
import 'package:moneko/features/auth/presentation/states/auth.dart';
import 'package:moneko/features/wallets/domain/entities/wallet_transfer.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/features/wallets/presentation/utils/wallet_transfer_feed_entries.dart';
import 'package:moneko/features/wallets/presentation/utils/wallet_transfer_wall_time.dart';
import 'package:moneko/features/wallets/presentation/widgets/wallet_transfer_sheet.dart';
import 'package:moneko/l10n/app_localizations.dart';

const wallets = [
  WalletEntity(
    id: 'from',
    userId: 'user',
    householdId: null,
    name: 'Checking',
    icon: 'wallet',
    color: '#112233',
    currency: 'USD',
    openingBalanceCents: 10000,
    goalAmountCents: null,
    isDefault: true,
    isSystem: false,
    isArchived: false,
    currentBalanceCents: 10000,
  ),
  WalletEntity(
    id: 'to',
    userId: 'user',
    householdId: null,
    name: 'Savings',
    icon: 'wallet',
    color: '#112233',
    currency: 'USD',
    openingBalanceCents: 0,
    goalAmountCents: null,
    isDefault: false,
    isSystem: false,
    isArchived: false,
    currentBalanceCents: 0,
  ),
];

/// The server kept the transfer because it had changed elsewhere.
class _RecordingWalletActions extends WalletActions {
  _RecordingWalletActions(super.ref);

  final saved = <(String, String)>[];

  @override
  Future<WalletTransferUpdateResult> updateTransfer({
    required WalletTransfer existingTransfer,
    required String fromAccountId,
    required String toAccountId,
    required int amountCents,
    required String currency,
    int? toAmountCents,
    String? toCurrency,
    String? exchangeRate,
    int feeAmountCents = 0,
    List<WalletEntity>? transferWallets,
    required DateTime date,
    String? time,
    String? note,
  }) async {
    saved.add((fromAccountId, toAccountId));
    return WalletTransferUpdateResult.saved;
  }
}

class _KeptNewerWalletActions extends WalletActions {
  _KeptNewerWalletActions(super.ref);

  @override
  Future<WalletTransferUpdateResult> updateTransfer({
    required WalletTransfer existingTransfer,
    required String fromAccountId,
    required String toAccountId,
    required int amountCents,
    required String currency,
    required DateTime date,
    required String? time,
    int? toAmountCents,
    String? toCurrency,
    String? exchangeRate,
    int feeAmountCents = 0,
    List<WalletEntity>? transferWallets,
    String? note,
  }) async => WalletTransferUpdateResult.keptNewer;
}

class _SignedIn extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'user', email: '');
}

Future<void> openSheet(
  WidgetTester tester, {
  String? time,
  TargetPlatform platform = TargetPlatform.android,
  bool use24Hours = false,
  ValueChanged<WalletTransferResult?>? onResult,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [appPreferredTimezoneProvider.overrideWithValue('Asia/Tokyo')],
      child: MaterialApp(
        locale: const Locale('en'),
        theme: ThemeData(platform: platform),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(alwaysUse24HourFormat: use24Hours),
          child: child!,
        ),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => onResult?.call(
                await showWalletTransferSheet(
                  context,
                  wallets: wallets,
                  initialTransfer: WalletTransfer.fromJson({
                    'id': 'transfer',
                    'from_account_id': 'from',
                    'to_account_id': 'to',
                    'amount_cents': 1000,
                    'currency': 'USD',
                    'date': '2026-09-15',
                    'time': time,
                  }),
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
}

void main() {
  for (final use24Hours in [false, true]) {
    testWidgets(
      'Cupertino picker saves entered time with use24Hours=$use24Hours',
      (tester) async {
        WalletTransferResult? result;
        await openSheet(
          tester,
          time: '09:30:00',
          platform: TargetPlatform.iOS,
          use24Hours: use24Hours,
          onResult: (value) => result = value,
        );
        final timeField = find.byKey(const ValueKey('wallet-transfer-time'));
        await tester.ensureVisible(timeField);
        await tester.tap(timeField);
        await tester.pumpAndSettle();
        final picker = tester.widget<CupertinoDatePicker>(
          find.byType(CupertinoDatePicker),
        );
        expect(picker.mode, CupertinoDatePickerMode.time);
        expect(picker.initialDateTime.hour, 9);
        expect(picker.initialDateTime.minute, 30);
        expect(picker.use24hFormat, use24Hours);
        final wheels = find.descendant(
          of: find.byType(CupertinoDatePicker),
          matching: find.byType(ListWheelScrollView),
        );
        expect(wheels, findsNWidgets(use24Hours ? 2 : 3));
        await tester.timedDrag(
          wheels.at(1),
          const Offset(0, -64),
          const Duration(seconds: 1),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.check));
        await tester.pumpAndSettle();
        expect(result?.date, DateTime(2026, 9, 15));
        expect(result?.time, '09:31:00');
      },
    );
  }

  testWidgets('Cupertino cancel leaves historical time unset', (tester) async {
    WalletTransferResult? result;
    await openSheet(
      tester,
      platform: TargetPlatform.iOS,
      onResult: (value) => result = value,
    );
    final timeField = find.byKey(const ValueKey('wallet-transfer-time'));
    await tester.ensureVisible(timeField);
    await tester.tap(timeField);
    await tester.pumpAndSettle();
    expect(find.byType(CupertinoDatePicker), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.check));
    await tester.pumpAndSettle();
    expect(result?.time, isNull);
  });

  testWidgets('legacy transfer keeps time unset when saved', (tester) async {
    WalletTransferResult? result;
    await openSheet(tester, onResult: (value) => result = value);
    await tester.ensureVisible(find.text('Not set'));
    expect(find.text('Time'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.check));
    await tester.pumpAndSettle();
    expect(result?.date, DateTime(2026, 9, 15));
    expect(result?.time, isNull);
  });

  testWidgets('native time picker preserves date and detects time-only edits', (
    tester,
  ) async {
    WalletTransferResult? result;
    await openSheet(
      tester,
      time: '09:30:00',
      onResult: (value) => result = value,
    );
    final timeField = find.byKey(const ValueKey('wallet-transfer-time'));
    await tester.ensureVisible(timeField);
    await tester.tap(timeField);
    await tester.pumpAndSettle();
    final picker = tester.widget<TimePickerDialog>(
      find.byType(TimePickerDialog),
    );
    expect(picker.initialTime, const TimeOfDay(hour: 9, minute: 30));
    await tester.tap(find.byTooltip('Switch to text input mode'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('PM'));
    await tester.pumpAndSettle();
    final pickerFields = find.descendant(
      of: find.byType(TimePickerDialog),
      matching: find.byType(TextFormField),
    );
    await tester.enterText(pickerFields.first, '02');
    await tester.enterText(pickerFields.last, '45');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(find.text('Unsaved changes'), findsOneWidget);
    await tester.tap(find.text('Cancel').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.check));
    await tester.pumpAndSettle();
    expect(result?.date, DateTime(2026, 9, 15));
    expect(result?.time, '14:45:00');
  });

  for (final edited in [false, true]) {
    testWidgets(
      edited
          ? 'an edited transfer keeps its date and time when the profile loads'
          : 'an untouched transfer takes both from the profile that loads',
      (tester) async {
        final zone = StateProvider<String?>((ref) => null);
        final container = ProviderContainer(
          overrides: [
            appPreferredTimezoneProvider.overrideWith((ref) => ref.watch(zone)),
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
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () =>
                        showWalletTransferSheet(context, wallets: wallets),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        final timeField = find.byKey(const ValueKey('wallet-transfer-time'));
        void expectWall(DateTime wall) {
          expect(
            find.text(DateFormat.yMMMd('en').format(wall)),
            findsOneWidget,
          );
          final context = tester.element(timeField);
          final shown = [0, 1].where(
            (minutes) => find
                .descendant(
                  of: timeField,
                  matching: find.text(
                    TimeOfDay.fromDateTime(
                      wall.subtract(Duration(minutes: minutes)),
                    ).format(context),
                  ),
                )
                .evaluate()
                .isNotEmpty,
          );
          expect(shown, isNotEmpty);
        }

        final device = DateTime.now();
        expectWall(device);
        if (edited) {
          await tester.ensureVisible(timeField);
          await tester.tap(timeField);
          await tester.pumpAndSettle();
          await tester.tap(find.text('OK'));
          await tester.pumpAndSettle();
        }
        for (final timezone in ['UTC+13:45', 'UTC-12:00']) {
          container.read(zone.notifier).state = timezone;
          await tester.pumpAndSettle();
          expectWall(
            edited
                ? device
                : walletTransferWallNow(preferredTimezone: timezone),
          );
        }
        if (edited) return;
        // A zone that loads while a picker is open waits for it.
        for (final (timezone, button) in [
          ('UTC+13:45', 'Cancel'),
          ('UTC-12:00', 'OK'),
        ]) {
          final before = walletTransferWallNow(
            preferredTimezone: container.read(zone),
          );
          await tester.ensureVisible(timeField);
          await tester.tap(timeField);
          await tester.pumpAndSettle();
          container.read(zone.notifier).state = timezone;
          await tester.pumpAndSettle();
          await tester.tap(find.text(button).last);
          await tester.pumpAndSettle();
          expectWall(
            button == 'OK'
                ? before
                : walletTransferWallNow(preferredTimezone: timezone),
          );
        }
      },
    );
  }

  testWidgets('cancelling picker retains existing time', (tester) async {
    WalletTransferResult? result;
    await openSheet(
      tester,
      time: '00:00:00',
      onResult: (value) => result = value,
    );
    final timeField = find.byKey(const ValueKey('wallet-transfer-time'));
    await tester.ensureVisible(timeField);
    await tester.tap(timeField);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.check));
    await tester.pumpAndSettle();
    expect(result?.time, '00:00:00');
  });

  testWidgets('changing calendar date preserves entered time', (tester) async {
    WalletTransferResult? result;
    await openSheet(
      tester,
      time: '23:45:00',
      onResult: (value) => result = value,
    );
    await tester.ensureVisible(find.text('Sep 15, 2026'));
    await tester.tap(find.text('Sep 15, 2026'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('14'));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.check));
    await tester.pumpAndSettle();
    expect(result?.date, DateTime(2026, 9, 14));
    expect(result?.time, '23:45:00');
  });

  testWidgets(
    'an edit the server kept as changed elsewhere is not shown saved',
    (tester) async {
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      final legs = buildWalletTransferFeedEntries(
        transferJson: {
          'id': 'transfer-1',
          'from_account_id': 'from',
          'to_account_id': 'to',
          'amount_cents': 1000,
          'currency': 'USD',
          'date': '2026-09-15',
          'time': null,
          'created_by_user_id': 'user',
          'created_at': '2026-09-15T08:00:00Z',
        },
        fallbackUserId: 'user',
      );
      await database.upsertTransactions(legs);
      final applied = <WalletTransfer>[];
      bool? changed;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appPreferredTimezoneProvider.overrideWithValue('Asia/Tokyo'),
            localDatabaseProvider.overrideWith((ref) async => database),
            walletActionsProvider.overrideWith(_KeptNewerWalletActions.new),
            currentUserIdProvider.overrideWithValue('user'),
          ],
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async =>
                      changed = await showWalletTransferEditorForExpense(
                        context,
                        transferExpense: legs.first,
                        wallets: wallets,
                        onUpdated: applied.add,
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

      await tester.tap(find.byIcon(Icons.check));
      await tester.pumpAndSettle();

      // The caller refreshes to the stored transfer instead of showing the
      // edit, and only the app-level notice speaks of it.
      expect(changed, isTrue);
      expect(applied, isEmpty);
      expect(find.text('Transfer updated successfully.'), findsNothing);
    },
  );

  testWidgets('editing a transfer offers a wallet the currency filter hides', (
    tester,
  ) async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final legs = buildWalletTransferFeedEntries(
      transferJson: {
        'id': 'transfer-1',
        'from_account_id': 'from',
        'to_account_id': 'to',
        'amount_cents': 1000,
        'currency': 'USD',
        'date': '2026-09-15',
        'time': null,
        'created_by_user_id': 'user',
        'created_at': '2026-09-15T08:00:00Z',
      },
      fallbackUserId: 'user',
    );
    await database.upsertTransactions(legs);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appPreferredTimezoneProvider.overrideWithValue('Asia/Tokyo'),
          localDatabaseProvider.overrideWith((ref) async => database),
          authProvider.overrideWith(_SignedIn.new),
          currentUserIdProvider.overrideWithValue('user'),
          walletScopeHouseholdIdProvider.overrideWithValue('another-space'),
          shortcutDestinationWalletsByHouseholdIdProvider.overrideWith(
            (ref, householdId) async => [
              if (householdId == null) ...[
                ...wallets,
                wallets.first.copyWith(
                  id: 'euros',
                  name: 'Euros',
                  currency: 'EUR',
                ),
              ],
            ],
          ),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showWalletTransferEditorForExpense(
                  context,
                  transferExpense: legs.first,
                  wallets: wallets,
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
    expect(find.text('Euros'), findsNothing);

    await tester.tap(find.text(wallets.last.name).first);
    await tester.pumpAndSettle();
    expect(find.text('Euros'), findsOneWidget);
  });

  for (final archived in ['from', 'to']) {
    testWidgets('a transfer whose wallet is archived opens with that wallet '
        '($archived)', (tester) async {
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      final legs = buildWalletTransferFeedEntries(
        transferJson: {
          'id': 'transfer-1',
          'from_account_id': 'from',
          'to_account_id': 'to',
          'amount_cents': 1000,
          'currency': 'USD',
          'date': '2026-09-15',
          'time': null,
          'created_by_user_id': 'user',
          'created_at': '2026-09-15T08:00:00Z',
        },
        fallbackUserId: 'user',
        fromWallet: wallets.first,
        toWallet: wallets.last,
      );
      await database.upsertTransactions(legs);
      // Archived wallets are in no list the app reads.
      final listed = [
        for (final wallet in wallets)
          if (wallet.id != archived) wallet,
        wallets.first.copyWith(id: 'other', name: 'Cash', isDefault: false),
      ];
      final actions = <_RecordingWalletActions>[];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appPreferredTimezoneProvider.overrideWithValue('Asia/Tokyo'),
            localDatabaseProvider.overrideWith((ref) async => database),
            authProvider.overrideWith(_SignedIn.new),
            currentUserIdProvider.overrideWithValue('user'),
            walletScopeHouseholdIdProvider.overrideWithValue(null),
            shortcutDestinationWalletsByHouseholdIdProvider.overrideWith(
              (ref, householdId) async => listed,
            ),
            walletActionsProvider.overrideWith((ref) {
              actions.add(_RecordingWalletActions(ref));
              return actions.last;
            }),
          ],
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showWalletTransferEditorForExpense(
                    context,
                    transferExpense: legs.first,
                    wallets: listed,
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

      expect(find.text('Checking'), findsOneWidget);
      expect(find.text('Savings'), findsOneWidget);
      expect(find.text('Cash'), findsNothing);
      await tester.tap(find.byIcon(Icons.check));
      await tester.pumpAndSettle();
      // Never moved to a wallet of the list.
      expect(actions.last.saved, [('from', 'to')]);
      await tester.pump(const Duration(seconds: 6)); // The success notice.
    });
  }

  testWidgets('another member\'s transfer opens without Save and Delete', (
    tester,
  ) async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final legs = buildWalletTransferFeedEntries(
      transferJson: {
        'id': 'transfer-1',
        'from_account_id': 'from',
        'to_account_id': 'to',
        'amount_cents': 1000,
        'currency': 'USD',
        'fee_amount_cents': 100,
        'fee_expense_id': 'fee-1',
        'date': '2026-09-15',
        'time': null,
        'created_by_user_id': 'partner',
        'created_at': '2026-09-15T08:00:00Z',
      },
      fallbackUserId: 'user',
    );
    await database.upsertTransactions(legs);

    for (final (row, currentUserId, canChange) in [
      (legs.first, 'user', false),
      // The fee opens its transfer.
      (legs.last, 'user', false),
      (legs.first, 'partner', true),
    ]) {
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            appPreferredTimezoneProvider.overrideWithValue('Asia/Tokyo'),
            currentUserIdProvider.overrideWithValue(currentUserId),
            localDatabaseProvider.overrideWith((ref) async => database),
          ],
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showWalletTransferEditorForExpense(
                    context,
                    transferExpense: row,
                    wallets: wallets,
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

      final actions = canChange ? findsOneWidget : findsNothing;
      expect(find.byIcon(Icons.check), actions);
      expect(find.text('Save Changes'), actions);
      expect(find.text('DELETE'), actions);
      expect(
        tester.widget<EditableText>(find.byType(EditableText).last).readOnly,
        !canChange,
      );
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.close), findsNothing);
    }
  });
}
