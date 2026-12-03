import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
      'a visible tooltip survives replacement of its fractional transform',
      (tester) async {
    final replaceTransform = ValueNotifier(false);
    addTearDown(replaceTransform.dispose);
    final tooltip = GlobalKey<TooltipState>();
    await tester.pumpWidget(
      MaterialApp(
        home: ValueListenableBuilder<bool>(
          valueListenable: replaceTransform,
          builder: (_, changed, __) => Theme(
            data: changed ? ThemeData.dark() : ThemeData.light(),
            child: Scaffold(
              body: FractionalTranslation(
                key: ValueKey(changed),
                translation: const Offset(0.1, 0),
                child: Tooltip(
                  key: tooltip,
                  message: 'Help',
                  child: const Text('Anchor'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    expect(tooltip.currentState!.ensureTooltipVisible(), isTrue);
    await tester.pumpAndSettle();
    expect(find.text('Help'), findsOneWidget);

    replaceTransform.value = true;
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Help'), findsOneWidget);
  });
}
