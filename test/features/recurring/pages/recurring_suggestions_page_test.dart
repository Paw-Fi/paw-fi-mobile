import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/utils/calendar_days.dart';
import 'package:moneko/core/utils/currency_rate_provider.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/recurring/data/recurring_read_repository.dart';
import 'package:moneko/features/recurring/pages/recurring_transactions_page.dart';
import 'package:moneko/features/recurring/presentation/providers/pending_reminder_history_provider.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_lazy_providers.dart';
import 'package:moneko/features/recurring/presentation/widgets/recurring_suggestion_cards.dart';
import 'package:moneko/features/recurring/presentation/widgets/recurring_transaction_card.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/moneko_pill_tabs.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _owner = '6f1c2a9e-4b7d-4c3a-9e2f-8a1b3c4d5e6f';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: _owner, email: 'o@x.test');
}

final _today = effectiveToday(preferredTimezone: null);
String _day(int offset) => formatDateOnlyYmd(calendarDay(_today, offset));

Map<String, dynamic> _suggestion(
  String merchant, {
  String type = 'expense',
  String currency = 'EUR',
}) => {
  'id': merchant,
  'transaction_ids': [for (var i = 0; i < 4; i++) '$merchant-$i'],
  'type': type,
  'currency': currency,
  'merchant': merchant,
  'amount_cents': 1299,
  'min_amount_cents': 1299,
  'max_amount_cents': 1299,
  'amount_varies': false,
  'frequency': 'monthly',
  'interval': 1,
  'next_date': _day(6),
  'category': 'subscriptions',
};

final _series = {
  'id': '22222222-2222-4222-8222-222222222222',
  'user_id': _owner,
  'date': _day(-25),
  'category': 'housing',
  'raw_text': 'Rent',
  'merchant': 'Rent',
  'amount_cents': 90000,
  'currency': 'EUR',
  'owner_type': 'me',
  'privacy_scope': 'full',
  'is_recurring': true,
  'recurrence_rule': {
    'frequency': 'monthly',
    'anchor_date': _day(-25),
    'interval': 1,
    'projection_enabled': true,
  },
  'type': 'expense',
  'created_at': '2026-01-01T10:00:00Z',
  'updated_at': '2026-07-01T10:00:00Z',
  'next_occurrence_date': _day(5),
  'latest_actionable_occurrence_date': null,
  'actionable_count': 0,
  'current_month_confirmed_amount_delta_cents': 0,
};

class _Remote implements RecurringReadRemoteDataSource {
  List<Map<String, dynamic>> series = [_series];
  List<Map<String, dynamic>> suggestions = [
    _suggestion('Netflix'),
    _suggestion('Salary', type: 'income'),
    _suggestion('Gym', currency: 'USD'),
  ];
  bool failsSuggestions = false;
  final operations = <String>[];

  @override
  Future<dynamic> invoke(
    String functionName, {
    required Map<String, dynamic> body,
  }) async {
    final operation = body['operation'].toString();
    operations.add(operation);
    if (operation == 'listSuggestions') {
      if (failsSuggestions) throw const RecurringReadException('offline');
      return {
        'success': true,
        'data': {'items': suggestions},
      };
    }
    return {
      'success': true,
      'data': {'items': series, 'has_more': false, 'next_cursor': null},
    };
  }
}

void main() {
  late MonekoDatabase database;
  late _Remote remote;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      publishableKey: 'fixture',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
        autoRefreshToken: false,
      ),
      httpClient: MockClient(
        (request) async => http.Response('{}', 503, request: request),
      ),
    );
    await Supabase.instance.client.auth.recoverSession(
      jsonEncode({
        'access_token':
            'header.${base64Url.encode(utf8.encode(jsonEncode({'sub': _owner, 'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600}))).replaceAll('=', '')}.signature',
        'refresh_token': 'refresh',
        'token_type': 'bearer',
        'expires_in': 3600,
        'user': {
          'id': _owner,
          'aud': 'authenticated',
          'app_metadata': const <String, dynamic>{},
          'user_metadata': const <String, dynamic>{},
          'created_at': '2026-10-01T00:00:00Z',
        },
      }),
    );
  });

  setUp(() {
    database = MonekoDatabase.inMemory();
    remote = _Remote();
  });
  tearDown(() => database.close());

  Future<void> pump(WidgetTester tester, {bool preview = false}) async {
    tester.view.physicalSize = const Size(390, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          authProvider.overrideWith(_Auth.new),
          appPreferredTimezoneProvider.overrideWithValue(null),
          householdScopeProvider.overrideWithValue(
            const HouseholdScope(
              viewMode: ViewMode.personal,
              selected: SelectedHouseholdState(),
              portfolioHouseholdIds: {},
            ),
          ),
          localDatabaseProvider.overrideWith((ref) async => database),
          recurringReadRemoteDataSourceProvider.overrideWithValue(remote),
          pendingRecurringSeriesLifecycleProvider.overrideWith(
            (ref, userId) async => const <String>{},
          ),
          previewModeProvider.overrideWith(
            (ref) => PreviewModeNotifier(initiallyActive: preview),
          ),
          currencyRateTableProvider.overrideWith(
            (ref) async => const CurrencyRateTable(
              baseCurrency: 'EUR',
              rates: CurrencyRates.rates,
            ),
          ),
          homeFilterProvider.overrideWith(
            (ref) => HomeFilterNotifier()..setSelectedCurrency('EUR'),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const RecurringTransactionsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder card(String merchant) => find.descendant(
    of: find.byType(RecurringSuggestionCard),
    matching: find.text(merchant),
  );
  Future<void> open(WidgetTester tester, String tab) async {
    final label = find.descendant(
      of: find.byType(MonekoPillTabs),
      matching: find.text(tab),
    );
    await tester.ensureVisible(label);
    await tester.pumpAndSettle();
    await tester.tap(label);
    await tester.pumpAndSettle();
  }

  testWidgets('sits between the total and the series, on each money tab', (
    tester,
  ) async {
    await pump(tester);
    final rent = find.descendant(
      of: find.byType(RecurringTransactionCard),
      matching: find.text('Rent'),
    );
    expect(
      tester.getTopLeft(card('Netflix')).dy,
      inExclusiveRange(
        tester.getBottomLeft(find.text('Monthly Commitment')).dy,
        tester.getTopLeft(rent).dy,
      ),
    );
    // Another currency than the page shows is not suggested here.
    expect(card('Gym'), findsNothing);

    await open(tester, 'Income');
    expect(card('Salary'), findsOneWidget);
    expect(card('Netflix'), findsNothing);
    await open(tester, 'Reminders');
    expect(find.byType(RecurringSuggestionCard), findsNothing);
  });

  testWidgets('late payments come first', (tester) async {
    Map<String, dynamic> series(String merchant, {String? open}) => {
      ..._series,
      'id': merchant,
      'merchant': merchant,
      'raw_text': merchant,
      'latest_actionable_occurrence_date': open,
      'actionable_count': open == null ? 0 : 1,
    };
    remote.series = [series('Rent', open: _day(-2)), series('Power')];
    await pump(tester);
    double top(String merchant) => tester
        .getTopLeft(
          find.descendant(
            of: find.byType(RecurringTransactionCard),
            matching: find.text(merchant),
          ),
        )
        .dy;
    expect(
      tester.getTopLeft(card('Netflix')).dy,
      inExclusiveRange(top('Rent'), top('Power')),
    );

    // Once the last one is settled, the card the user is on stays.
    await tester.drag(card('Netflix'), const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(card('Salary')).dx, inInclusiveRange(0, 390));
    remote.series = [series('Rent'), series('Power')];
    await tester.fling(
      find.text('Monthly Commitment'),
      const Offset(0, 400),
      1000,
    );
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(card('Salary')).dy, lessThan(top('Rent')));
    expect(tester.getTopLeft(card('Salary')).dx, inInclusiveRange(0, 390));
  });

  testWidgets('comes above the empty state of a page without series', (
    tester,
  ) async {
    remote.series = [];
    await pump(tester);
    expect(find.byType(EmptyRecurringState), findsOneWidget);
    expect(card('Netflix'), findsOneWidget);
  });

  testWidgets('a failed read leaves the page as it is', (tester) async {
    remote.failsSuggestions = true;
    await pump(tester);
    expect(find.text('Rent'), findsOneWidget);
    expect(find.byType(RecurringSuggestionCard), findsNothing);
  });

  testWidgets('pulling to refresh reads the suggestions again', (tester) async {
    remote.suggestions = [];
    await pump(tester);
    expect(find.byType(RecurringSuggestionCard), findsNothing);
    remote.suggestions = [_suggestion('Netflix')];
    await tester.fling(
      find.text('Monthly Commitment'),
      const Offset(0, 400),
      1000,
    );
    await tester.pumpAndSettle();
    expect(card('Netflix'), findsOneWidget);
  });

  testWidgets('the preview suggests nothing and asks nothing', (tester) async {
    await pump(tester, preview: true);
    expect(find.byType(RecurringSuggestionCard), findsNothing);
    expect(remote.operations, isEmpty);
  });
}
