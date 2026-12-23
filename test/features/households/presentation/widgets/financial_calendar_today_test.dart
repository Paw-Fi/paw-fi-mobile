import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/utils/currency_rate_provider.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';
import 'package:moneko/features/households/presentation/widgets/financial_calendar_widget.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';

/// The calendar's "today" is the profile's, as everywhere else in the app.
void main() {
  // These two zones are 26 hours apart: one always has another date than the
  // device.
  String zoneOnAnotherDay() {
    final now = DateTime.now();
    return ['UTC+14:00', 'UTC-12:00'].firstWhere(
      (zone) =>
          effectiveToday(preferredTimezone: zone) !=
          DateTime(now.year, now.month, now.day),
    );
  }

  final zone = StateProvider<String?>((ref) => null);

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    String? initialZone,
    bool isExpanded = false,
  }) async {
    final container = ProviderContainer(
      overrides: [
        zone.overrideWith((ref) => initialZone),
        appPreferredTimezoneProvider.overrideWith((ref) => ref.watch(zone)),
        dashboardCalendarTransactionsProvider.overrideWith(
          (ref, query) async => const <ExpenseEntry>[],
        ),
        dashboardLocalOverlayTransactionsProvider.overrideWith(
          (ref, query) => const <ExpenseEntry>[],
        ),
        recurringOccurrenceProjectionResolutionProvider.overrideWith(
          (ref, query) => const RecurringOccurrenceProjectionResolution(),
        ),
        currencyRateTableProvider.overrideWith(
          (ref) async => CurrencyRateTable(
            baseCurrency: 'USD',
            rates: const {'USD': 1},
            fetchedAt: DateTime.now(),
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
            body: SingleChildScrollView(
              child: FinancialCalendarWidget(
                userId: 'user-1',
                recurringTransactions: const [],
                currency: 'USD',
                isExpanded: isExpanded,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  /// The highlighted day is the profile's today, the last of the week shown.
  void expectToday(WidgetTester tester, String? zone) {
    final today = effectiveToday(preferredTimezone: zone);
    final days = tester
        .widgetList<Text>(find.byType(Text))
        .where((text) => int.tryParse(text.data ?? '') != null)
        .toList();
    expect(days, hasLength(7));
    expect(days.last.data, '${today.day}');
    expect(days.last.style?.fontWeight, FontWeight.bold);
    expect(
      days.take(6).map((day) => day.style?.fontWeight),
      everyElement(FontWeight.w500),
    );
  }

  testWidgets('the week ends on the today of the profile', (tester) async {
    final profileZone = zoneOnAnotherDay();
    await pump(tester, initialZone: profileZone);
    expectToday(tester, profileZone);
  });

  testWidgets('the week follows a profile that loads later', (tester) async {
    final container = await pump(tester);
    expectToday(tester, null);

    final profileZone = zoneOnAnotherDay();
    container.read(zone.notifier).state = profileZone;
    await tester.pumpAndSettle();
    expectToday(tester, profileZone);
  });

  testWidgets('another month the user opened stays open', (tester) async {
    final container = await pump(tester, isExpanded: true);
    final now = DateTime.now();
    await tester.tap(find.byIcon(Icons.chevron_left));
    await tester.pumpAndSettle();
    container.read(zone.notifier).state = zoneOnAnotherDay();
    await tester.pumpAndSettle();
    expect(
      find.text(
        DateFormat('MMMM yyyy').format(DateTime(now.year, now.month - 1)),
      ),
      findsOneWidget,
    );
  });
}
