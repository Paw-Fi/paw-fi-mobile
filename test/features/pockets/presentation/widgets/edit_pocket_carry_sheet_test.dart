import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/pockets/presentation/widgets/edit_pocket_carry_sheet.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';

void main() {
  testWidgets('sets the carry to a new amount and previews remaining',
      (tester) async {
    final writes = <int?>[];
    await _open(tester, writes);
    final input = find.byKey(const ValueKey('carry-target-input'));
    await tester.ensureVisible(input);
    await tester.enterText(input, '100');
    await tester.pumpAndSettle();
    expect(find.text(r'$600.00 → $100.00'), findsOneWidget);
    expect(find.text(r'Remaining after the edit: $382.06'), findsOneWidget);
    final save = find.text('Save');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(writes, [10000]);
  });

  testWidgets('an explicit zero saves zero and automatic saves null',
      (tester) async {
    final writes = <int?>[];
    await _open(tester, writes);
    final input = find.byKey(const ValueKey('carry-target-input'));
    await tester.ensureVisible(input);
    await tester.enterText(input, '0');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    await _open(tester, writes, initial: 0);
    final automatic = find.text('Use automatic amount');
    await tester.ensureVisible(automatic);
    await tester.tap(automatic);
    await tester.pumpAndSettle();
    expect(find.text(r'$0.00 → $600.00'), findsOneWidget);
    await tester.ensureVisible(find.text('Save'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(writes, [0, null]);
  });

  for (final (locale, text, cents) in [
    ('de', '-12,31', -1231),
    ('en', '-12,31', -1231),
    ('en', '1.234,56', 123456),
    ('ja', '1 234,56', 123456),
  ]) {
    testWidgets('keeps exact signed cents from $text in $locale',
        (tester) async {
      final writes = <int?>[];
      await _open(tester, writes, locale: Locale(locale));
      final input = find.byKey(const ValueKey('carry-target-input'));
      await tester.ensureVisible(input);
      await tester.enterText(input, text);
      await tester.pumpAndSettle();
      final save = find.byType(PrimaryAdaptiveButton);
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(writes, [cents]);
    });
  }

  for (final (name, failure, inlineError) in [
    (
      'a refusal reported by the app is not repeated as a failed save',
      const PocketsEarlierChangeWaiting(needsReview: true),
      findsNothing,
    ),
    ('any other failed save says so', StateError('failed'), findsOneWidget),
  ]) {
    testWidgets(name, (tester) async {
      await _open(tester, [], failure: failure);
      final input = find.byKey(const ValueKey('carry-target-input'));
      await tester.ensureVisible(input);
      await tester.enterText(input, '100');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Save'));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      // The sheet stays open with the entered amount.
      expect(find.text('100'), findsOneWidget);
      expect(
        find.text(
          lookupAppLocalizations(const Locale('en')).pocketCarrySaveFailed,
        ),
        inlineError,
      );
    });
  }
}

Future<void> _open(
  WidgetTester tester,
  List<int?> writes, {
  int? initial,
  Locale locale = const Locale('en'),
  Object? failure,
}) async {
  final start = DateTime(2026, 12, 15);
  final pocket = PocketEnvelope(
    id: 'existing-pocket',
    name: '食料品',
    budgetAmountCents: 30000,
    spent: 17.94,
    currency: 'USD',
    rolloverEnabled: true,
    automaticIncomingCents: 55000,
    openingRolloverCents: 5000,
    carryOverrideCents: initial,
    lastUpdated: start,
  );
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => EditPocketCarrySheet.show(
              context,
              pocket: pocket,
              periodStart: start,
              periodEnd: DateTime(2027, 1, 14),
              onSave: (cents) async {
                if (failure != null) throw failure;
                writes.add(cents);
              },
            ),
            child: const Text('Open carry editor'),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Open carry editor'));
  await tester.pumpAndSettle();
}
