import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/navigation/navigation_providers.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/core/utils/financial_period.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/state.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/pockets/presentation/pages/pockets_page.dart';
import 'package:moneko/features/pockets/presentation/widgets/pockets_grid_section.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _GuestAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: '', email: '');
}

class _Repository extends Mock implements HouseholdRepository {}

class _Households extends UserHouseholdsNotifier {
  _Households(Ref ref) : super(_Repository(), '', ref);

  @override
  Future<void> load() async => state = const AsyncData([]);
}

void main() {
  setUpAll(() => initializeDateFormatting());

  testWidgets(
    'Pockets opens a requested cycle on first visit and while mounted',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(_GuestAuth.new),
          userHouseholdsProvider('').overrideWith(_Households.new),
          previewModeProvider.overrideWith(
            (ref) => PreviewModeNotifier(initiallyActive: true),
          ),
          sharedPreferencesProvider.overrideWithValue(prefs),
          localTransactionRevisionProvider.overrideWith(
            (ref) => const Stream.empty(),
          ),
          financialMonthStartDayProvider.overrideWithValue(31),
          appPreferredTimezoneProvider.overrideWithValue('UTC'),
          selectedHomeCurrencyCodeProvider.overrideWithValue('USD'),
        ],
      );
      addTearDown(container.dispose);
      final current = financialCycleStartForDate(
        effectiveNow(preferredTimezone: 'UTC'),
        startDay: 31,
      );
      DateTime monthAt(int offset) =>
          addFinancialCycles(current, offset, startDay: 31);
      void request(int offset) {
        container.read(pocketsMonthNavigationProvider.notifier).state = (
          userId: '',
          month: monthAt(offset),
        );
        container.read(mainShellTabIndexProvider.notifier).state = 2;
      }

      request(-4);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: PocketsPage(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      final controller = tester
          .widget<PageView>(find.byType(PageView).first)
          .controller!;
      expect(controller.page, 996);
      expect(container.read(pocketsMonthNavigationProvider), isNull);
      Iterable<DateTime?> activeMonths() => tester
          .widgetList<PocketsGridSection>(find.byType(PocketsGridSection))
          .where((grid) => grid.isActiveMonth)
          .map((grid) => grid.scopeParams.periodMonth);
      expect(activeMonths(), [monthAt(-4)]);

      container.read(mainShellTabIndexProvider.notifier).state = 0;
      await tester.pump();
      request(-11);
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      expect(controller.page, 989);
      expect(activeMonths(), [monthAt(-11)]);
      expect(container.read(pocketsMonthNavigationProvider), isNull);
      expect(tester.takeException(), isNull);
    },
  );
}
