import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/shared/widgets/moneko_pill_tabs.dart';

const _labels = ['All', 'Bills & subscriptions', 'Income', 'Reminders'];

Future<void> _pump(
  WidgetTester tester, {
  required double width,
  required int selectedIndex,
  double textScale = 1,
  bool scrollable = true,
  ValueChanged<int>? onSelected,
}) async {
  tester.view.physicalSize = Size(width, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(
          size: Size(width, 800),
          textScaler: TextScaler.linear(textScale),
        ),
        child: Scaffold(
          body: Column(
            children: [
              MonekoPillTabs(
                labels: _labels,
                selectedIndex: selectedIndex,
                onSelected: onSelected ?? (_) {},
                scrollable: scrollable,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                semanticLabel: 'Recurring item type',
              ),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void _expectLabelsComplete(WidgetTester tester) {
  for (final label in _labels) {
    final paragraph = tester.renderObject<RenderParagraph>(find.text(label));
    expect(paragraph.didExceedMaxLines, isFalse, reason: label);
  }
}

void main() {
  testWidgets('a narrow screen scrolls and shows the next tab partly', (
    tester,
  ) async {
    await _pump(tester, width: 320, selectedIndex: 0);

    _expectLabelsComplete(tester);
    final scrollable = tester.state<ScrollableState>(find.byType(Scrollable));
    expect(scrollable.position.maxScrollExtent, greaterThan(0));
    // The tab at the edge is cut by the screen, not by its label.
    final cut = _labels
        .map((label) => tester.getRect(find.text(label)))
        .where((rect) => rect.left < 320 && rect.right > 320);
    expect(cut, isNotEmpty);
  });

  testWidgets('a wide screen shows every tab without scrolling', (
    tester,
  ) async {
    await _pump(tester, width: 900, selectedIndex: 0);

    final scrollable = tester.state<ScrollableState>(find.byType(Scrollable));
    expect(scrollable.position.maxScrollExtent, 0);
    for (final label in _labels) {
      expect(tester.getRect(find.text(label)).right, lessThanOrEqualTo(900));
    }
  });

  testWidgets('selecting a tab off screen scrolls it into view', (
    tester,
  ) async {
    await _pump(tester, width: 320, selectedIndex: 0);
    expect(tester.getRect(find.text('Reminders')).right, greaterThan(320));

    await _pump(tester, width: 320, selectedIndex: 3);

    final rect = tester.getRect(find.text('Reminders'));
    expect(rect.left, greaterThanOrEqualTo(0));
    expect(rect.right, lessThanOrEqualTo(320));
  });

  testWidgets('large text keeps every label whole', (tester) async {
    await _pump(tester, width: 320, selectedIndex: 1, textScale: 2);

    expect(tester.takeException(), isNull);
    _expectLabelsComplete(tester);
    final label = tester.renderObject<RenderParagraph>(
      find.text('Bills & subscriptions'),
    );
    expect(label.textScaler, const TextScaler.linear(2));
  });

  testWidgets('tapping reports the tab and marks the selection', (
    tester,
  ) async {
    int? selected;
    await _pump(
      tester,
      width: 900,
      selectedIndex: 0,
      onSelected: (index) => selected = index,
    );

    await tester.tap(find.text('Income'));
    expect(selected, 2);
    // Tapping the current tab does nothing.
    selected = null;
    await tester.tap(find.text('All'));
    expect(selected, isNull);
    expect(
      tester.getSemantics(find.text('All')),
      containsSemantics(isSelected: true, isButton: true),
    );
  });

  testWidgets('the wrapping layout moves pills onto another line', (
    tester,
  ) async {
    await _pump(
      tester,
      width: 260,
      selectedIndex: 0,
      textScale: 1.5,
      scrollable: false,
    );

    expect(tester.takeException(), isNull);
    expect(find.byType(Scrollable), findsNothing);
    expect(
      tester.getRect(find.text('Reminders')).top,
      greaterThan(tester.getRect(find.text('All')).top),
    );
  });
}
