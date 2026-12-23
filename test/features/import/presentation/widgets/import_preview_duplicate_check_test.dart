import 'dart:async';

import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/analytics_data.dart';
import 'package:moneko/features/home/presentation/state/analytics_notifier.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/import/data/import_existing_rows.dart';
import 'package:moneko/features/import/data/import_recurring_plan.dart';
import 'package:moneko/features/import/domain/import_models.dart';
import 'package:moneko/features/import/presentation/state/import_wizard_notifier.dart';
import 'package:moneko/features/import/presentation/state/import_wizard_state.dart';
import 'package:moneko/features/import/presentation/widgets/import_preview_step.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'u1', email: 'u1@example.com');
}

class _Analytics extends AnalyticsNotifier {
  _Analytics(super.ref) {
    state = AnalyticsData();
  }
}

/// Holds the read of the rows for the file's dates until [gate] opens.
class _GatedExistingRows extends ImportExistingRows {
  _GatedExistingRows(MonekoDatabase database, this.gate)
    : super(() async => database);

  final Completer<void> gate;

  @override
  Future<List<ExpenseEntry>> datedBetween({
    required String userId,
    required String? householdId,
    required DateTime first,
    required DateTime last,
  }) async {
    await gate.future;
    return super.datedBetween(
      userId: userId,
      householdId: householdId,
      first: first,
      last: last,
    );
  }
}

void main() {
  testWidgets('the preview holds the import until the rows are compared', (
    tester,
  ) async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final gate = Completer<void>();
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_Auth.new),
        householdScopeProvider.overrideWith(
          (ref) => const HouseholdScope(
            viewMode: ViewMode.personal,
            selected: SelectedHouseholdState(),
            portfolioHouseholdIds: <String>{},
          ),
        ),
        analyticsProvider.overrideWith(_Analytics.new),
        importExistingRowsProvider.overrideWithValue(
          _GatedExistingRows(database, gate),
        ),
        walletsByHouseholdIdProvider(
          null,
        ).overrideWith((ref) async => const <WalletEntity>[]),
        walletsByCurrencyProvider(
          const WalletsCurrencyQuery(householdId: null, currency: 'USD'),
        ).overrideWith((ref) async => const <WalletEntity>[]),
      ],
    );
    final subscription = container.listen<ImportWizardState>(
      importWizardProvider,
      (previous, next) {},
      fireImmediately: true,
    );
    final notifier = container.read(importWizardProvider.notifier);
    final row = ImportParsedRow(
      index: 0,
      date: DateTime(2024, 1, 1),
      amountCents: 1200,
      category: 'food',
      description: 'Lunch',
      currency: 'USD',
      type: 'expense',
      errors: const [],
    );
    notifier.state = notifier.state.copyWith(
      step: ImportStep.preview,
      parsedRows: [row],
    );
    // Any change to the rows compares them against the Space's rows.
    notifier.updateParsedRow(row);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => PreviewStep(
                state: ref.watch(importWizardProvider),
                lockPersonalTarget: true,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    PrimaryAdaptiveButton importButton() => tester
        .widget<PrimaryAdaptiveButton>(find.byType(PrimaryAdaptiveButton));
    AdaptiveSwitch skipSwitch() =>
        tester.widget<AdaptiveSwitch>(find.byType(AdaptiveSwitch));

    expect(container.read(importWizardProvider).isCheckingDuplicates, isTrue);
    expect(find.text('Checking for duplicates…'), findsOneWidget);
    expect(importButton().onPressed, isNull);
    expect(skipSwitch().onChanged, isNull);
    // The duplicate count is not shown as a number yet.
    expect(find.text('…'), findsOneWidget);
    final dimmed = tester.widget<AnimatedOpacity>(
      find.descendant(
        of: find.byType(TransactionPreviewTile),
        matching: find.byType(AnimatedOpacity),
      ),
    );
    expect(dimmed.opacity, lessThan(1));

    gate.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(container.read(importWizardProvider).isCheckingDuplicates, isFalse);
    expect(find.text('Checking for duplicates…'), findsNothing);
    expect(find.text('Import (1)'), findsOneWidget);
    expect(importButton().onPressed, isNotNull);
    expect(skipSwitch().onChanged, isNotNull);
    expect(
      tester
          .widget<AnimatedOpacity>(
            find.descendant(
              of: find.byType(TransactionPreviewTile),
              matching: find.byType(AnimatedOpacity),
            ),
          )
          .opacity,
      1,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    subscription.close();
    await tester.pump(const Duration(milliseconds: 1));
    container.dispose();
    await tester.pump();
  });

  testWidgets('each recurring series is one line and can be released', (
    tester,
  ) async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_Auth.new),
        householdScopeProvider.overrideWith(
          (ref) => const HouseholdScope(
            viewMode: ViewMode.personal,
            selected: SelectedHouseholdState(),
            portfolioHouseholdIds: <String>{},
          ),
        ),
        analyticsProvider.overrideWith(_Analytics.new),
        walletsByHouseholdIdProvider(
          null,
        ).overrideWith((ref) async => const <WalletEntity>[]),
        walletsByCurrencyProvider(
          const WalletsCurrencyQuery(householdId: null, currency: 'USD'),
        ).overrideWith((ref) async => const <WalletEntity>[]),
      ],
    );
    final subscription = container.listen<ImportWizardState>(
      importWizardProvider,
      (previous, next) {},
    );
    ImportRecurringSeries plan(
      String id, {
      int interval = 1,
      String? existing,
      String? next,
      bool ended = false,
    }) => ImportRecurringSeries(
      id: id,
      rowIndexes: const [],
      frequency: 'monthly',
      interval: interval,
      firstDate: '2026-01-05',
      lastDate: '2026-02-05',
      existingRecurringId: existing,
      nextOccurrenceDate: next,
      ended: ended,
    );
    final notifier = container.read(importWizardProvider.notifier);
    notifier.state = notifier.state.copyWith(
      step: ImportStep.preview,
      parsedRows: [
        for (final (index, name) in [
          'Şirket',
          'Şirket',
          '家賃',
          '家賃',
          'إنترنت',
        ].indexed)
          ImportParsedRow(
            index: index,
            date: DateTime(2026, 1 + index % 2, 5),
            amountCents: 1599,
            category: 'food',
            description: name,
            currency: 'USD',
            type: 'expense',
            errors: const [],
          ),
      ],
      recurringSeries: [
        (plan: plan('a', next: '2026-03-05'), rows: [0, 1]),
        (plan: plan('b', interval: 3, ended: true), rows: [2, 3]),
        (plan: plan('c', existing: 'mine'), rows: [4]),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => PreviewStep(
                state: ref.watch(importWizardProvider),
                lockPersonalTarget: true,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Finder line(String text) => find.text(text, skipOffstage: false);
    final first = line('Monthly · 2 transactions · Next Payment: Mar 5, 2026');
    expect(first, findsOneWidget);
    expect(line('Every 3 months · 2 transactions · Ended'), findsOneWidget);
    expect(
      line(
        'Monthly · 1 transaction · Added to your existing recurring payment',
      ),
      findsOneWidget,
    );

    await tester.ensureVisible(first);
    await tester.pumpAndSettle();
    await tester.tap(first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Release transactions'));
    await tester.pumpAndSettle();
    expect(first, findsNothing);
    expect(
      container
          .read(importWizardProvider)
          .importedRecurringSeries
          .map((series) => series.plan.id),
      ['b', 'c'],
    );

    await tester.pumpWidget(const SizedBox.shrink());
    subscription.close();
    await tester.pump(const Duration(milliseconds: 1));
    container.dispose();
    await tester.pump();
  });
}
