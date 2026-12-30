import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/pockets/presentation/pages/pockets_ai_budget_suggestions_page.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_ai_budget_suggestions.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/subscription/presentation/widgets/plus_locked_sheet.dart';
import 'package:moneko/l10n/app_localizations.dart';

class _TestPocketsNotifier extends StateNotifier<PocketsState>
    implements PocketsNotifier {
  _TestPocketsNotifier() : super(PocketsState.initial());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));
  final scopeParams = PocketsScopeParams(
    scope: PocketsScopeType.personal,
    currency: 'USD',
    periodMonth: DateTime(2026, 9, 1),
  );
  final request = PocketsAiBudgetSuggestionsRequest(
    scopeParams: scopeParams,
    currency: 'USD',
    locale: l10n.localeName,
  );

  Future<void> pumpError(WidgetTester tester, Object error) async {
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => PocketsAiBudgetSuggestionsPage(
            scopeParams: scopeParams,
            currency: 'USD',
          ),
        ),
        GoRoute(
          path: '/plus-locked',
          builder: (context, state) =>
              Text('Plus sheet: ${state.uri.queryParameters['feature']}'),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pocketsProvider(
            scopeParams,
          ).overrideWith((ref) => _TestPocketsNotifier()),
          pocketsAiBudgetSuggestionsProvider(
            request,
          ).overrideWith((ref) async => throw error),
        ],
        child: MaterialApp.router(
          locale: const Locale('en', 'US'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> pumpRefusal(WidgetTester tester, String code) => pumpError(
    tester,
    PocketsAiBudgetSuggestionsException('Refused', code: code),
  );

  testWidgets('a server Plus denial opens the Plus sheet for AI plans', (
    tester,
  ) async {
    await pumpRefusal(tester, 'SUBSCRIPTION_REQUIRED');

    expect(
      find.text('Plus sheet: ${PlusFeature.aiMonthlyBudgetSuggestions.name}'),
      findsOneWidget,
    );
  });

  final reasons = {
    'POCKETS_REQUIRED': l10n.pocketsAiNeedsSpendingHistory,
    'AI_SUGGESTION_POCKET_LIMIT': l10n.pocketsAiTooManyPockets,
    'AI_PROCESSING_OFF': l10n.aiProcessingOff,
  };
  for (final MapEntry(key: code, value: reason) in reasons.entries) {
    testWidgets('a $code refusal explains why, with no Retry', (tester) async {
      await pumpRefusal(tester, code);

      expect(find.text(reason), findsOneWidget);
      expect(find.text(l10n.retry), findsNothing);
    });
  }

  for (final (name, error) in <(String, Object)>[
    (
      'a transient server error',
      const PocketsAiBudgetSuggestionsException('Busy', code: 'SERVER_BUSY'),
    ),
    ('an unknown error', Exception('boom')),
  ]) {
    testWidgets('$name keeps Retry', (tester) async {
      await pumpError(tester, error);

      expect(find.text(l10n.pocketsAiSuggestionsUnavailable), findsOneWidget);
      expect(find.text(l10n.retry), findsOneWidget);
    });
  }
}
