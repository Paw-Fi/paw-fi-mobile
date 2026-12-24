import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:moneko/features/onboarding/presentation/widgets/onboarding_backdrop.dart';

Finder _art(String part) => find.byWidgetPredicate(
  (widget) =>
      widget is Image &&
      widget.image is AssetImage &&
      (widget.image as AssetImage).assetName.contains('onboarding-$part'),
);

Future<void> _pump(
  WidgetTester tester, {
  Brightness brightness = Brightness.light,
  TextDirection direction = TextDirection.ltr,
  Size size = const Size(390, 844),
  VoidCallback? onTap,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(brightness: brightness),
      home: Directionality(
        textDirection: direction,
        child: Scaffold(
          body: OnboardingBackdrop(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows the artwork of the theme in use', (tester) async {
    await _pump(tester);
    expect(_art('top-light'), findsOneWidget);
    expect(_art('bottom-light'), findsOneWidget);
    await _pump(tester, brightness: Brightness.dark);
    expect(_art('top-dark'), findsOneWidget);
    expect(_art('bottom-dark'), findsOneWidget);
    expect(_art('top-light'), findsNothing);
  });

  testWidgets('swaps sides for right-to-left languages', (tester) async {
    await _pump(tester);
    expect(tester.getTopLeft(_art('top')), Offset.zero);
    expect(tester.getBottomRight(_art('bottom')), const Offset(390, 844));
    await _pump(tester, direction: TextDirection.rtl);
    expect(tester.getTopRight(_art('top')), const Offset(390, 0));
    expect(tester.getBottomLeft(_art('bottom')), const Offset(0, 844));
  });

  testWidgets('stays still when the keyboard opens and lets taps through', (
    tester,
  ) async {
    var taps = 0;
    await _pump(tester, onTap: () => taps++);
    final before = tester.getRect(_art('bottom'));
    tester.view.viewInsets = const FakeViewPadding(bottom: 336);
    await tester.pumpAndSettle();
    expect(tester.getRect(_art('bottom')), before);
    await tester.tapAt(const Offset(10, 10));
    expect(taps, 1);
  });

  testWidgets('stays a corner piece in landscape and on a tablet', (
    tester,
  ) async {
    for (final size in const [Size(844, 390), Size(1024, 1366)]) {
      await _pump(tester, size: size);
      final top = tester.getRect(_art('top'));
      final bottom = tester.getRect(_art('bottom'));
      expect(top.height, lessThan(size.height * 0.3), reason: '$size');
      expect(top.right, lessThan(size.width * 0.52), reason: '$size');
      expect(bottom.top, greaterThan(size.height * 0.7), reason: '$size');
    }
  });
}
