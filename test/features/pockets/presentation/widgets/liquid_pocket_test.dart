import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/pockets/presentation/widgets/liquid_painter.dart';
import 'package:moneko/features/pockets/presentation/widgets/liquid_pocket.dart';

void main() {
  Future<void> pump(WidgetTester tester, {int tab = 0, double fill = 0.5}) =>
      tester.pumpWidget(
        MaterialApp(
          home: IndexedStack(
            index: tab,
            children: [
              LiquidPocket(
                fillLevel: fill,
                palette: generatePocketPalette(
                  pocketColor: const Color(0xFF7953FF),
                  brightness: Brightness.light,
                ),
              ),
              const Text('Another tab'),
            ],
          ),
        ),
      );

  double phase(WidgetTester tester) => tester
      .widgetList<CustomPaint>(find.byType(CustomPaint, skipOffstage: false))
      .map((paint) => paint.painter)
      .whereType<LiquidPainter>()
      .first
      .phase;

  testWidgets('the waves move only while they are on screen', (tester) async {
    await pump(tester);
    await tester.pump(const Duration(milliseconds: 100));
    final moving = phase(tester);
    await tester.pump(const Duration(milliseconds: 100));
    expect(phase(tester), greaterThan(moving));

    await pump(tester, tab: 1);
    final left = phase(tester);
    // Settles only when nothing draws any more.
    await tester.pumpAndSettle();
    expect(phase(tester), left);

    await pump(tester);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(phase(tester), isNot(left));
  });

  testWidgets('an empty and a full pocket draw nothing new', (tester) async {
    for (final fill in [0.0, 1.0]) {
      await pump(tester, fill: fill);
      await tester.pumpAndSettle();
    }

    await pump(tester);
    await tester.pump();
    final still = phase(tester);
    await tester.pump(const Duration(milliseconds: 100));
    expect(phase(tester), isNot(still));
  });
}
