import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/analytics_notifier.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:moneko/features/profile/presentation/widgets/category_customization_sheet.dart';
import 'package:moneko/features/home/presentation/state/user_categories_provider.dart';
import 'package:moneko/l10n/app_localizations.dart';

void main() {
  testWidgets('a confirmed category change refreshes after its caller closes',
      (tester) async {
    final response = Completer<FunctionResponse>();
    final client = _CategoryClient();
    final functions = _CategoryFunctions();
    when(() => client.functions).thenReturn(functions);
    when(() => functions.invoke('manage-user-categories',
        body: any(named: 'body'))).thenAnswer((_) => response.future);
    const actor = 'category-owner';
    final refreshes = <String>[];
    final container = ProviderContainer(overrides: [
      authProvider.overrideWith(_CategoryAuth.new),
      supabaseClientProvider.overrideWithValue(client),
      analyticsProvider
          .overrideWith((ref) => _CategoryAnalytics(ref, refreshes)),
    ]);
    addTearDown(container.dispose);
    late Future<bool> mutation;
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Consumer(
            builder: (_, ref, __) => TextButton(
                  onPressed: () {
                    mutation = setUserCategoryHidden(
                        ref: ref,
                        categoryName: 'groceries',
                        transactionType: 'expense',
                        hidden: true);
                  },
                  child: const Text('Hide category'),
                )),
      ),
    ));
    await tester.tap(find.text('Hide category'));
    verify(() => functions.invoke('manage-user-categories',
        body: any(named: 'body'))).called(1);
    expect(refreshes, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());

    response.complete(FunctionResponse(status: 200, data: {'success': true}));
    await tester.pump();
    expect(await mutation, isTrue);
    expect(refreshes, [actor]);
  });

  testWidgets('custom categories preserve stored names across settings UI', (
    tester,
  ) async {
    const categoryName = 'utilities (electricity and water)';
    const config = UserCategoryConfig(
      visibleExpenseCategories: <String>['groceries', 'other', 'uncategorized'],
      visibleIncomeCategories: <String>['income', 'other'],
      hiddenExpenseCategories: <String>{},
      hiddenIncomeCategories: <String>{},
      customCategories: <UserCustomCategory>[
        UserCustomCategory(
          name: categoryName,
          transactionType: 'expense',
          colorArgb: 0xFF336699,
          iconKey: 'tag',
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          userCategoryConfigProvider.overrideWith((ref) async => config),
          userCategoryRemapsProvider.overrideWith(
            (ref) async => const <UserCategoryRemapPreference>[],
          ),
        ],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: CategoryCustomizationSheet(),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    final context = tester.element(find.byType(Scaffold));
    final l10n = AppLocalizations.of(context)!;

    expect(find.text(categoryName), findsOneWidget);

    await tester.tap(find.byIcon(Icons.more_vert).first);
    await tester.pumpAndSettle();

    expect(find.text(categoryName), findsWidgets);

    await tester.tap(find.text(l10n.delete).last);
    await tester.pumpAndSettle();

    expect(
      find.text(l10n.customCategoryDeleteConfirmation(categoryName)),
      findsOneWidget,
    );
  });

  testWidgets('category remaps are visible in customization sheet', (
    tester,
  ) async {
    const config = UserCategoryConfig(
      visibleExpenseCategories: <String>['groceries', 'restaurants', 'other'],
      visibleIncomeCategories: <String>['income', 'other'],
      hiddenExpenseCategories: <String>{},
      hiddenIncomeCategories: <String>{},
      customCategories: <UserCustomCategory>[],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          userCategoryConfigProvider.overrideWith((ref) async => config),
          userCategoryRemapsProvider.overrideWith(
            (ref) async => const <UserCategoryRemapPreference>[
              UserCategoryRemapPreference(
                transactionType: 'expense',
                fromCategory: 'restaurants',
                toCategory: 'groceries',
                useCount: 2,
                lastUsedAt: null,
              ),
            ],
          ),
        ],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: CategoryCustomizationSheet(),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('AI MAPPINGS'), findsOneWidget);
    expect(find.text('Restaurants'), findsWidgets);
    expect(find.text('Groceries'), findsWidgets);
  });
}

class _CategoryAuth extends Auth {
  @override
  AppUser build() =>
      const AppUser(uid: 'category-owner', email: 'owner@example.test');
}

class _CategoryClient extends Mock implements SupabaseClient {}

class _CategoryFunctions extends Mock implements FunctionsClient {}

class _CategoryAnalytics extends AnalyticsNotifier {
  _CategoryAnalytics(super.ref, this.refreshes);

  final List<String> refreshes;

  @override
  void refresh(String userId) => refreshes.add(userId);
}
