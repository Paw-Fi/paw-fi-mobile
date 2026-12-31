import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/utils/calendar_days.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/constants/category_constants.dart';
import 'package:moneko/features/home/presentation/constants/custom_category_style_overrides.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/shared/widgets/transaction_list_tile.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show FunctionException;

class _EditActor extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'owner@example.test');
}

void main() {
  tearDown(() => setCustomCategoryStyleOverrides({}));

  testWidgets('a transfer without a note is named in the app language', (
    tester,
  ) async {
    Widget tile(String description, {String category = 'transfers'}) =>
        TransactionListTile(
          category: category,
          title: 'x',
          description: description,
          amount: 5,
          currency: 'EUR',
          isIncome: false,
          showCurrencyFlag: false,
        );
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          locale: const Locale('de'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Column(
              children: [
                tile('Transfer out'),
                tile('Transfer in'),
                tile('Für die Miete'),
                tile('Transfer out', category: 'shopping'),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final german = lookupAppLocalizations(const Locale('de'));
    expect(german.plaidTransferOut, isNot('Transfer out'));
    expect(find.text(german.plaidTransferOut), findsOneWidget);
    expect(find.text(german.plaidTransferIn), findsOneWidget);
    expect(find.text('Für die Miete'), findsOneWidget);
    // Only a transfer's own text is translated, never what a user wrote.
    expect(find.text('Transfer out'), findsOneWidget);
  });

  // 25 hours apart, the two zones never share a day, so whatever the clock of
  // the device says it is wrong for at least one of them.
  for (final timezone in ['UTC+14:00', 'UTC-11:00']) {
    testWidgets('today is the day of the profile in $timezone', (tester) async {
      final now = effectiveNow(preferredTimezone: timezone);
      final today = DateTime(now.year, now.month, now.day, 12);
      Widget tile(DateTime date) => TransactionListTile(
        category: 'groceries',
        title: 'Rice',
        date: date,
        amount: 5,
        currency: 'EUR',
        isIncome: false,
        showCurrencyFlag: false,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appPreferredTimezoneProvider.overrideWithValue(timezone)],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Column(
                children: [
                  tile(today),
                  tile(calendarDay(today, -1).add(const Duration(hours: 12))),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Today, '), findsOneWidget);
      expect(find.textContaining('Yesterday, '), findsOneWidget);
    });
  }

  testWidgets('a queued edit stays visible without a pending sync badge', (
    tester,
  ) async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    await database.enqueueMutation(
      clientMutationId: 'owner:edit',
      entityType: 'transaction',
      entityId: 'expense',
      operation: 'update_transaction',
      payload: {'userId': 'owner'},
    );
    await database.enqueueMutation(
      clientMutationId: 'other:edit',
      entityType: 'transaction',
      entityId: 'expense',
      operation: 'update_transaction',
      payload: {'userId': 'other'},
    );
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_EditActor.new),
        localDatabaseProvider.overrideWith((ref) async => database),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: TransactionListTile(
              transactionId: 'expense',
              category: 'taxes',
              title: 'Tax payment',
              subtitleWidget: Text('Today'),
              amount: 8000,
              currency: 'PHP',
              isIncome: false,
              showCurrencyFlag: false,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.sync_rounded), findsNothing);
    expect(find.text('Pending'), findsNothing);
    expect(find.text('Tax payment'), findsOneWidget);

    // Confirm the edit the way sync does, which also announces the change.
    await database.markOptimisticTransactionUpdateSynced(
      entry: ExpenseEntry(
        id: 'expense',
        date: DateTime.utc(2026),
        amountCents: 800000,
        createdAt: DateTime.utc(2026),
      ),
      clientMutationId: 'owner:edit',
    );
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.sync_rounded), findsNothing);
  });

  testWidgets('a change the server keeps failing is shown as not synced', (
    tester,
  ) async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    await database.enqueueMutation(
      clientMutationId: 'owner:edit',
      entityType: 'transaction',
      entityId: 'expense',
      operation: 'update_transaction',
      payload: {'userId': 'owner'},
    );
    final payloadJson =
        (await database.getOutboxMutations()).single.payloadJson;
    Future<void> fail(Object error) async {
      await database.markMutationSyncingIfPayloadMatches(
        clientMutationId: 'owner:edit',
        expectedPayloadJson: payloadJson,
      );
      await database.markMutationFailedIfPayloadMatches(
        clientMutationId: 'owner:edit',
        expectedPayloadJson: payloadJson,
        error: error,
        retryAfter: DateTime.now().add(const Duration(minutes: 5)),
      );
    }

    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_EditActor.new),
        localDatabaseProvider.overrideWith((ref) async => database),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: TransactionListTile(
              transactionId: 'expense',
              category: 'taxes',
              title: 'Tax payment',
              subtitleWidget: Text('Today'),
              amount: 8000,
              currency: 'PHP',
              isIncome: false,
              showCurrencyFlag: false,
            ),
          ),
        ),
      ),
    );
    for (var attempt = 1; attempt < 8; attempt++) {
      await fail(const FunctionException(status: 500));
    }
    await tester.pumpAndSettle();
    expect(find.text('Pending'), findsNothing);
    expect(find.text('Not synced'), findsNothing);

    await fail(const FunctionException(status: 500));
    await tester.pumpAndSettle();
    expect(find.text('Not synced'), findsOneWidget);
    expect(find.byIcon(Icons.sync_problem_rounded), findsOneWidget);
    expect(find.text('Pending'), findsNothing);

    // Going offline keeps the change queued without a pending badge.
    await fail(const SocketException('Connection refused'));
    await tester.pumpAndSettle();
    expect(find.text('Pending'), findsNothing);
    expect(find.text('Not synced'), findsNothing);
    expect(find.text('Tax payment'), findsOneWidget);

    await database.markOptimisticTransactionUpdateSynced(
      entry: ExpenseEntry(
        id: 'expense',
        date: DateTime.utc(2026),
        amountCents: 800000,
        createdAt: DateTime.utc(2026),
      ),
      clientMutationId: 'owner:edit',
    );
    await tester.pumpAndSettle();
    expect(find.text('Pending'), findsNothing);
    expect(find.text('Not synced'), findsNothing);
  });

  testWidgets('a bank-pending transaction keeps its pending badge', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: TransactionListTile(
            category: 'food',
            title: 'Card purchase',
            subtitleWidget: Text('Today'),
            amount: 20,
            currency: 'EUR',
            isIncome: false,
            showCurrencyFlag: false,
            showPendingChip: true,
          ),
        ),
      ),
    );
    expect(find.text('Pending'), findsOneWidget);
    expect(find.text('Card purchase'), findsOneWidget);
  });

  testWidgets('a shared transaction renders its saved fuel icon', (
    tester,
  ) async {
    setCustomCategoryStyleOverrides({
      'fuel for car': const CustomCategoryStyle(
        colorArgb: null,
        iconKey: 'car',
      ),
    });
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: TransactionListTile(
            category: 'fuel for car',
            categoryIconKey: 'gas',
            title: 'Fuel for car',
            amount: 20,
            currency: 'EUR',
            isIncome: false,
            showCurrencyFlag: false,
            useCustomCategoryStyleOverrides: false,
          ),
        ),
      ),
    );
    final image = tester.widget<Image>(find.byType(Image));
    expect(
      (image.image as AssetImage).assetName,
      getCustomCategoryIconImageAsset('gas'),
    );
  });

  testWidgets(
    'shared row does not rebuild for private category style changes',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: TransactionListTile(
              category: 'food',
              title: 'Shared row',
              amount: 20,
              currency: 'EUR',
              isIncome: false,
              showCurrencyFlag: false,
              useCustomCategoryStyleOverrides: false,
            ),
          ),
        ),
      );
      final before = tester.widget<Text>(find.text('Shared row'));
      setCustomCategoryStyleOverrides({
        'food': const CustomCategoryStyle(
          colorArgb: 0xff123456,
          iconKey: 'home',
        ),
      });
      await tester.pump();
      expect(
        identical(tester.widget<Text>(find.text('Shared row')), before),
        isTrue,
      );
    },
  );

  testWidgets('personal row still reacts to custom styles', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: TransactionListTile(
            category: 'food',
            title: 'Personal row',
            amount: 20,
            currency: 'EUR',
            isIncome: false,
            showCurrencyFlag: false,
          ),
        ),
      ),
    );
    final before = tester.widget<Text>(find.text('Personal row'));
    setCustomCategoryStyleOverrides({
      'food': const CustomCategoryStyle(colorArgb: 0xff123456, iconKey: 'home'),
    });
    await tester.pump();
    expect(
      identical(tester.widget<Text>(find.text('Personal row')), before),
      isFalse,
    );
  });

  testWidgets('currency selections rebuild only when flag visibility changes', (
    tester,
  ) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(
            body: TransactionListTile(
              category: 'food',
              subtitleWidget: Text('Personal'),
              title: 'Currency row',
              amount: 20,
              currency: 'EUR',
              isIncome: false,
            ),
          ),
        ),
      ),
    );
    final before = tester.widget<Text>(find.text('Currency row'));
    container.read(homeFilterProvider.notifier).setSelectedCurrency('USD');
    await tester.pump();
    expect(
      identical(tester.widget<Text>(find.text('Currency row')), before),
      isTrue,
    );
    container.read(homeFilterProvider.notifier).setSelectedCurrencies([
      'EUR',
      'USD',
    ]);
    await tester.pump();
    expect(
      identical(tester.widget<Text>(find.text('Currency row')), before),
      isFalse,
    );
    expect(find.byType(TransactionCurrencyFlagBadge), findsOneWidget);
    final multi = tester.widget<Text>(find.text('Currency row'));
    container.read(homeFilterProvider.notifier).setSelectedCurrencies([
      'EUR',
      'GBP',
    ]);
    await tester.pump();
    expect(
      identical(tester.widget<Text>(find.text('Currency row')), multi),
      isTrue,
    );
  });
}
