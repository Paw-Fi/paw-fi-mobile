import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/plaid/models/connected_bank.dart';
import 'package:moneko/core/plaid/pages/bank_connected_page.dart';
import 'package:moneko/core/plaid/pages/plaid_sync_walkthrough_page.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/bank_payments/domain/bank_import_stage.dart';
import 'package:moneko/features/bank_payments/presentation/pages/bank_payments_page.dart';
import 'package:moneko/features/bank_payments/presentation/providers/bank_import_provider.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/l10n/app_localizations.dart';

import '../../../features/bank_payments/bank_payment_fixtures.dart';
import '../../../features/bank_payments/bank_screen_harness.dart';

class _Import extends BankImportNotifier {
  @override
  BankImportStage build(String arg) => BankImportStage.running;

  void reach(BankImportStage stage) => state = stage;
}

/// The page a user lands on once the bank is connected.
void main() {
  late _Import import;

  ConnectedBank bank({
    String? name = 'Royal Bank',
    List<WalletEntity>? wallets,
    Set<String> accountIds = const {'chequing', 'card'},
  }) => ConnectedBank(
    connectionId: 'bank_1',
    householdId: null,
    name: name,
    accountIds: accountIds,
    wallets:
        wallets ??
        [
          testWallet('w1', 'Chequing', linkedBankAccountId: 'chequing'),
          testWallet(
            'w2',
            'Visa Infinite',
            balanceCents: -30000,
            linkedBankAccountId: 'card',
          ),
        ],
  );

  Future<void> pump(
    WidgetTester tester,
    ConnectedBank bank, {
    Map<String, dynamic>? asked,
    Locale locale = const Locale('en'),
    Size size = const Size(390, 844),
    double textScale = 1,
    ThemeData? theme,
  }) async {
    import = _Import();
    await pumpBankScreen(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => BankConnectedPage(bank: bank),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
      questions: FakeBankPaymentQuestions(asked ?? listJson()),
      overrides: [bankImportProvider.overrideWith(() => import)],
      locale: locale,
      size: size,
      textScale: textScale,
      theme: theme,
    );
    await tester.tap(find.text('open'));
    // The bar moves until the payments are here.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> reach(WidgetTester tester, BankImportStage stage) async {
    import.reach(stage);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('is done as soon as it opens', (tester) async {
    await pump(tester, bank());
    expect(find.text('Royal Bank is connected'), findsOneWidget);
    expect(
      find.text(
        'Getting your payments. No need to wait, this goes on by '
        'itself.',
      ),
      findsOneWidget,
    );
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.text('Chequing'), findsOneWidget);
    expect(find.text(r'C$1,250.50'), findsOneWidget);
    expect(find.text(r'-C$300'), findsOneWidget);

    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.byType(BankConnectedPage), findsNothing);
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('says how far it is without moving anything', (tester) async {
    await pump(tester, bank());
    final top = tester.getTopLeft(find.text('Chequing')).dy;
    for (final (stage, text) in [
      (
        BankImportStage.delayed,
        'Your bank needs a little longer. Your payments will come in by '
            'themselves.',
      ),
      (
        BankImportStage.history,
        'Your latest payments are here. Older ones will follow by themselves.',
      ),
      (BankImportStage.done, 'Your payments are here.'),
    ]) {
      await reach(tester, stage);
      expect(find.text(text), findsOneWidget);
      expect(
        find.byType(LinearProgressIndicator),
        stage == BankImportStage.delayed ? findsOneWidget : findsNothing,
      );
    }
    // Only a line of text more or less.
    expect(tester.getTopLeft(find.text('Chequing')).dy, closeTo(top, 50));
  });

  testWidgets('leads to what is asked, once something is', (tester) async {
    await pump(tester, bank(), asked: listJson(questions: [questionJson('q')]));
    await reach(tester, BankImportStage.done);
    await tester.ensureVisible(find.text('1 payment to check'));
    await tester.tap(find.text('1 payment to check'));
    await tester.pumpAndSettle();
    expect(find.byType(BankPaymentsPage), findsOneWidget);
  });

  testWidgets('a wallet can be changed right there', (tester) async {
    await pump(tester, bank());
    await reach(tester, BankImportStage.done);
    await tester.tap(find.text('Visa Infinite'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsWidgets);
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller?.text,
      'Visa Infinite',
    );
  });

  testWidgets('shows a wallet as it is now, and those made later', (
    tester,
  ) async {
    await pump(
      tester,
      bank(
        wallets: [
          testWallet('w1', 'Chequing', linkedBankAccountId: 'chequing'),
        ],
      ),
    );
    ProviderScope.containerOf(
      tester.element(find.byType(BankConnectedPage)),
    ).read(storedTestWallets.notifier).state = [
      testWallet('w1', 'Household', linkedBankAccountId: 'chequing'),
      testWallet('w2', 'Visa', linkedBankAccountId: 'card'),
      testWallet('w3', 'Another bank', linkedBankAccountId: 'other'),
      testWallet('w4', 'Cash'),
    ];
    await reach(tester, BankImportStage.done);
    expect(find.text('Household'), findsOneWidget);
    expect(find.text('Chequing'), findsNothing);
    expect(find.text('Visa'), findsOneWidget);
    expect(find.text('Another bank'), findsNothing);
    expect(find.text('Cash'), findsNothing);
  });

  testWidgets('offers the way back when the bank wants a new sign-in', (
    tester,
  ) async {
    await pump(tester, bank(name: null, wallets: []));
    expect(find.text('Your bank is connected'), findsOneWidget);
    expect(find.text('Tap a wallet to change it.'), findsNothing);
    await reach(tester, BankImportStage.needsReconnect);
    expect(find.text('Your bank is connected'), findsNothing);
    await tester.tap(find.text('Reconnect'));
    await tester.pumpAndSettle();
    final again = tester.widget<PlaidSyncWalkthroughPage>(
      find.byType(PlaidSyncWalkthroughPage),
    );
    expect((again.connectionId, again.flowReason), ('bank_1', 'reconnect'));
    expect(find.byType(BankConnectedPage), findsNothing);
  });

  testWidgets('ends when the bank is removed meanwhile', (tester) async {
    await pump(tester, bank());
    await reach(tester, BankImportStage.gone);
    expect(find.text('Bank connection unavailable'), findsOneWidget);
    expect(find.text('Removed'), findsOneWidget);
    expect(find.text('Royal Bank is connected'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    // There is nothing to sign in to, and its wallets may be gone as well.
    expect(find.text('Reconnect'), findsNothing);
    expect(find.text('Chequing'), findsNothing);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.byType(BankConnectedPage), findsNothing);
  });

  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('fits a small phone with large text in $locale', (
      tester,
    ) async {
      await pump(
        tester,
        bank(
          name: 'Raiffeisenlandesbank Niederösterreich-Wien Aktiengesellschaft',
          wallets: [
            testWallet(
              'w1',
              'Gemeinschaftskonto Lebensmittelverein e. V.',
              currency: 'VND',
              balanceCents: 98765432100,
            ),
            testWallet('w2', 'بچت اکاؤنٹ', hasProviderBalance: false),
          ],
        ),
        locale: locale,
        size: smallPhone,
        textScale: 2,
        theme: AppTheme.darkTheme(),
      );
      for (final stage in BankImportStage.values) {
        await reach(tester, stage);
      }
      await tester.drag(find.byType(ListView), const Offset(0, -2000));
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(
        tester.getBottomLeft(find.byType(BankConnectedPage)).dy,
        smallPhone.height,
      );
    });
  }
}
