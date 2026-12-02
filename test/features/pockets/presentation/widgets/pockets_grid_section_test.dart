import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/pockets/presentation/widgets/pockets_grid_section.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/calculator_keypad.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _rejection = 'Pocket does not belong to this budget scope';

class _RejectingPockets extends PocketsNotifier {
  _RejectingPockets(super.ref, super.params) {
    state = state.copyWith(
      isLoading: false,
      currency: 'EUR',
      periodMonth: params.periodMonth,
      totalBudget: 150,
      savedTotalBudget: 150,
    );
  }

  @override
  Future<void> load({bool bypassCache = false}) async {}

  @override
  Future<void> saveChanges() async {
    state = state.copyWith(error: _rejection);
    throw const PostgrestException(message: _rejection, code: 'P0001');
  }
}

void main() {
  testWidgets(
      'a rejected budget save reports the error without escaping the editor',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final theme = ThemeData.light();
    final scope = PocketsScopeParams(
      scope: PocketsScopeType.personal,
      currency: 'EUR',
      periodMonth: DateTime(2026, 12),
    );
    final container = ProviderContainer(overrides: [
      localTransactionRevisionProvider
          .overrideWith((ref) => const Stream.empty()),
      pocketsProvider(scope)
          .overrideWith((ref) => _RejectingPockets(ref, scope)),
    ]);
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: theme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              child: PocketsGridSection(
                scopeParams: scope,
                colorScheme: theme.colorScheme,
                isPersonalMode: true,
                isActiveMonth: false,
                showSwipeHint: false,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final editButton = find.byKey(const ValueKey('budget_edit_button'));
    await tester.ensureVisible(editButton);
    await tester.tap(editButton);
    await tester.pumpAndSettle();
    tester
        .widget<CalculatorKeypad>(find.byType(CalculatorKeypad))
        .onConfirm('200');
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text(_rejection), findsOneWidget);
    final state = container.read(pocketsProvider(scope));
    expect(state.savedTotalBudget, 150);
    expect(state.totalBudget, 200);
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
  });
}
