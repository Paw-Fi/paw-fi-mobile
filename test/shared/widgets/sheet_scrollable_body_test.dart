import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/shared/widgets/sheet_scrollable_body.dart';

void main() {
  Future<void> openSheet(WidgetTester tester, int itemCount) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                backgroundColor: Theme.of(context).colorScheme.sheetBackground,
                builder: (_) => SheetScrollableBody(
                  scrollKey: const ValueKey('items'),
                  header: const [Text('Header')],
                  children: [
                    for (var index = 0; index < itemCount; index++)
                      SizedBox(height: 48, child: Text('Item $index')),
                  ],
                  footer: const [Text('Footer')],
                ),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  testWidgets('a short list shrinks to its content and does not scroll', (
    tester,
  ) async {
    await openSheet(tester, 2);
    expect(tester.takeException(), isNull);
    final position = tester
        .state<ScrollableState>(
          find.descendant(
            of: find.byKey(const ValueKey('items')),
            matching: find.byType(Scrollable),
          ),
        )
        .position;
    expect(position.maxScrollExtent, 0);
    expect(
      tester.getTopLeft(find.text('Footer')).dy,
      tester.getBottomLeft(find.text('Item 1')).dy,
    );
  });

  testWidgets('a long list scrolls between a pinned header and footer', (
    tester,
  ) async {
    await openSheet(tester, 40);
    expect(tester.takeException(), isNull);
    final screen = Offset.zero & const Size(320, 568);
    expect(screen.contains(tester.getCenter(find.text('Header'))), isTrue);
    expect(screen.contains(tester.getCenter(find.text('Footer'))), isTrue);

    await tester.dragUntilVisible(
      find.text('Item 39'),
      find.byKey(const ValueKey('items')),
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getBottomLeft(find.text('Item 39')).dy,
      lessThanOrEqualTo(tester.getTopLeft(find.text('Footer')).dy),
    );
    expect(screen.contains(tester.getCenter(find.text('Header'))), isTrue);
  });
}
