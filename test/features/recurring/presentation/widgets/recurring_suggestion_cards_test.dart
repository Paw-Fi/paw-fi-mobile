import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/utils/calendar_days.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/recurring/domain/models/recurring_suggestion.dart';
import 'package:moneko/features/recurring/domain/recurring_classification.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_suggestions_provider.dart';
import 'package:moneko/features/recurring/presentation/widgets/recurring_suggestion_cards.dart';
import 'package:moneko/l10n/app_localizations.dart';

const _scope = (userId: 'owner', householdId: null);

final _today = effectiveToday(preferredTimezone: null);

RecurringSuggestion _suggestion(
  String merchant, {
  int payments = 5,
  String type = 'expense',
  String currency = 'EUR',
  int amountCents = 1299,
  int? minAmountCents,
  int? maxAmountCents,
  String frequency = 'monthly',
  int interval = 1,
  int? dueIn = 3,
}) => RecurringSuggestion(
  id: merchant,
  transactionIds: [for (var i = 0; i < payments; i++) '$merchant-$i'],
  type: type,
  currency: currency,
  merchant: merchant,
  amountCents: amountCents,
  minAmountCents: minAmountCents,
  maxAmountCents: maxAmountCents,
  frequency: frequency,
  interval: interval,
  nextDate: dueIn == null ? null : calendarDay(_today, dueIn),
  category: 'subscriptions',
);

/// The notifier without its database and server.
class _Suggestions extends RecurringSuggestionsNotifier {
  _Suggestions(this.found);

  final Object found;
  final answers = <String>[];
  late List<RecurringSuggestion> _all;
  final _dismissed = <String>{};

  @override
  Future<List<RecurringSuggestion>> build(RecurringSuggestionScope arg) async {
    if (found is! List<RecurringSuggestion>) throw found;
    return _all = found as List<RecurringSuggestion>;
  }

  void _show() => state = AsyncData([
    for (final item in _all)
      if (!_dismissed.contains(item.id)) item,
  ]);

  @override
  Future<void> refresh() async {}

  @override
  Future<void> accept(RecurringSuggestion suggestion) async {
    answers.add('accept ${suggestion.id}');
    _all = [
      for (final item in _all)
        item.id == suggestion.id ? item.asPending() : item,
    ];
    _show();
  }

  @override
  Future<void> dismiss(RecurringSuggestion suggestion) async {
    answers.add('dismiss ${suggestion.id}');
    _dismissed.add(suggestion.id);
    _show();
  }

  @override
  Future<void> undoDismissal(RecurringSuggestion suggestion) async {
    answers.add('undo ${suggestion.id}');
    _dismissed.remove(suggestion.id);
    _show();
  }
}

void main() {
  late _Suggestions suggestions;

  Future<void> pump(
    WidgetTester tester,
    Object found, {
    RecurringClassification classification = RecurringClassification.all,
    List<String> currencies = const ['EUR'],
    Locale locale = const Locale('en'),
    double width = 390,
    double textScale = 1,
    ThemeData? theme,
  }) async {
    tester.view.physicalSize = Size(width, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    suggestions = _Suggestions(found);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appPreferredTimezoneProvider.overrideWithValue(null),
          recurringSuggestionsProvider.overrideWith(() => suggestions),
        ],
        child: MaterialApp(
          locale: locale,
          theme: theme ?? AppTheme.lightTheme(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: Scaffold(
            body: CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: RecurringSuggestionCards(
                    scope: _scope,
                    classification: classification,
                    currencies: currencies,
                  ),
                ),
                const SliverToBoxAdapter(child: Text('below')),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  final cards = find.byType(RecurringSuggestionCard);
  double sectionHeight(WidgetTester tester) => tester
      .getSize(find.byType(RecurringSuggestionCards, skipOffstage: false))
      .height;

  testWidgets('takes no space without suggestions or an answer', (
    tester,
  ) async {
    await pump(tester, const <RecurringSuggestion>[]);
    expect(sectionHeight(tester), 0);
    await pump(tester, StateError('offline'));
    expect(sectionHeight(tester), 0);
    expect(find.byType(Text), findsOneWidget);
  });

  testWidgets('says what it is, how often, why and when it is next', (
    tester,
  ) async {
    await pump(tester, [_suggestion('Netflix')]);
    expect(find.text('Netflix'), findsOneWidget);
    expect(find.text('-€12.99'), findsOneWidget);
    expect(find.text('Monthly · Paid 5 times · Due in 3 days'), findsOneWidget);
    expect(find.text('Dismiss'), findsOneWidget);
    expect(find.text('Make recurring'), findsOneWidget);
    // Two texts, two numbers and two buttons: no heading, no explanation.
    expect(
      find.descendant(of: cards, matching: find.byType(Text)),
      findsNWidgets(5),
    );
  });

  testWidgets('income and a varying amount', (tester) async {
    await pump(tester, [
      _suggestion(
        'Studio Nord',
        type: 'income',
        payments: 4,
        amountCents: 210000,
        minAmountCents: 180000,
        maxAmountCents: 235050,
        interval: 3,
      ),
    ]);
    expect(find.text('+€1,800–2,350.50'), findsOneWidget);
    expect(
      find.text('Every 3 months · Received 4 times · Due in 3 days'),
      findsOneWidget,
    );
  });

  for (final (dueIn, line) in [
    (0, 'Monthly · Paid 5 times · Due today'),
    (1, 'Monthly · Paid 5 times · Due tomorrow'),
    (31, 'Monthly · Paid 5 times · Due in 31 days'),
    // A list read days ago: the date has passed since.
    (-1, 'Monthly · Paid 5 times'),
    (null, 'Monthly · Paid 5 times'),
  ]) {
    testWidgets('next payment in $dueIn days', (tester) async {
      await pump(tester, [_suggestion('Netflix', dueIn: dueIn)]);
      expect(find.text(line), findsOneWidget);
    });
  }

  testWidgets('a far payment shows its date, not a count of days', (
    tester,
  ) async {
    await pump(tester, [
      _suggestion('Insurance', frequency: 'yearly', payments: 2, dueIn: 200),
    ]);
    final line = tester
        .widgetList<Text>(
          find.descendant(of: cards, matching: find.byType(Text)),
        )
        .map((text) => text.data!)
        .singleWhere((text) => text.contains('·'));
    expect(line, startsWith('Yearly · Paid 2 times · '));
    expect(line, isNot(contains('Due')));
    expect(line, contains('${calendarDay(_today, 200).day}'));
  });

  testWidgets('follows the tab and the currencies of the page', (tester) async {
    final found = [
      _suggestion('Netflix'),
      _suggestion('Salary', type: 'income'),
      _suggestion('Gym', currency: 'USD'),
    ];
    Future<List<String>> shown(
      RecurringClassification classification, [
      List<String> currencies = const ['EUR', 'USD'],
    ]) async {
      await pump(
        tester,
        found,
        classification: classification,
        currencies: currencies,
      );
      return [
        for (final card in tester.widgetList<RecurringSuggestionCard>(cards))
          card.suggestion.merchant,
      ];
    }

    expect(await shown(RecurringClassification.all), [
      'Netflix',
      'Salary',
      'Gym',
    ]);
    expect(await shown(RecurringClassification.bills), ['Netflix', 'Gym']);
    expect(await shown(RecurringClassification.income), ['Salary']);
    expect(await shown(RecurringClassification.reminders), isEmpty);
    expect(await shown(RecurringClassification.all, ['EUR']), [
      'Netflix',
      'Salary',
    ]);
  });

  testWidgets('one card leaves horizontal swipes to the page', (tester) async {
    await pump(tester, [_suggestion('Netflix')]);
    expect(
      find.descendant(
        of: find.byType(RecurringSuggestionCards),
        matching: find.byType(Scrollable),
      ),
      findsNothing,
    );
  });

  testWidgets('several cards are swiped one at a time', (tester) async {
    await pump(tester, [
      _suggestion('Netflix'),
      _suggestion('Gym'),
      _suggestion('Rent'),
    ]);
    Offset at(String name) => tester.getTopLeft(find.text(name));
    final first = at('Netflix');
    expect(at('Gym').dx, first.dx + 390);
    await tester.fling(find.text('Netflix'), const Offset(-200, 0), 1000);
    await tester.pumpAndSettle();
    expect(at('Gym'), first);

    // Its answer brings the next one to its place, not the first.
    await tester.tap(find.text('Dismiss').hitTestable());
    await tester.pumpAndSettle();
    expect(suggestions.answers, ['dismiss Gym']);
    expect(at('Rent'), first);
    expect(find.text('Gym'), findsNothing);
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
  });

  testWidgets('a dismissal can be undone from its notice', (tester) async {
    await pump(tester, [_suggestion('Netflix')]);
    await tester.tap(find.text('Dismiss'));
    await tester.pumpAndSettle();
    expect(cards, findsNothing);
    expect(sectionHeight(tester), 0);
    expect(find.text('Suggestion dismissed'), findsOneWidget);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(suggestions.answers, ['dismiss Netflix', 'undo Netflix']);
    expect(find.text('Netflix'), findsOneWidget);
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
  });

  testWidgets('a double tap answers one card', (tester) async {
    await pump(tester, [_suggestion('Netflix'), _suggestion('Gym')]);
    final button = tester.getCenter(find.text('Dismiss').hitTestable());
    await tester.tapAt(button);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(button);
    await tester.pumpAndSettle();
    expect(suggestions.answers, ['dismiss Netflix']);
    expect(find.text('Gym'), findsOneWidget);
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
  });

  testWidgets('an accepted card waits without buttons', (tester) async {
    await pump(tester, [_suggestion('Netflix')], width: 430);
    final height = sectionHeight(tester);
    await tester.tap(find.text('Make recurring'));
    await tester.pumpAndSettle();
    expect(suggestions.answers, ['accept Netflix']);
    expect(find.text('Pending'), findsOneWidget);
    expect(find.text('Make recurring'), findsNothing);
    expect(find.text('Dismiss'), findsNothing);
    expect(sectionHeight(tester), height);
  });

  testWidgets('the buttons say which payment they are about', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester, [_suggestion('Netflix')]);
    for (final label in ['Dismiss, Netflix', 'Make recurring, Netflix']) {
      expect(
        tester.getSemantics(find.bySemanticsLabel(label)),
        isSemantics(label: label, isButton: true, hasTapAction: true),
      );
    }
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(textContrastGuideline));
    semantics.dispose();
  });

  testWidgets('the dark theme keeps its contrast', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester, [
      _suggestion('Netflix'),
      _suggestion('Salary', type: 'income'),
    ], theme: AppTheme.darkTheme());
    await expectLater(tester, meetsGuideline(textContrastGuideline));
    semantics.dispose();
  });

  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('fits a narrow screen with large text in $locale', (
      tester,
    ) async {
      await pump(
        tester,
        [
          _suggestion(
            'Allgemeine Versicherungsgesellschaft Nordrhein-Westfalen',
            amountCents: 123456789,
            minAmountCents: 100000000,
            maxAmountCents: 123456789,
            payments: 24,
            interval: 2,
          ),
          _suggestion('Gym'),
        ],
        locale: locale,
        width: 320,
        textScale: 2,
      );
      expect(tester.takeException(), isNull);
      expect(cards, findsNWidgets(2));
      // Both cards are as tall as the taller one.
      expect(
        tester.getSize(cards.first).height,
        tester.getSize(cards.last).height,
      );
    });
  }
}
