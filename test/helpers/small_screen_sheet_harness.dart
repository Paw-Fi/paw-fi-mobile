import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/l10n/app_localizations.dart';

/// The smallest supported phone, used to check that sheets with many items
/// stay usable.
const smallScreenSize = Size(320, 568);
const smallScreen = Rect.fromLTWH(0, 0, 320, 568);

/// Mounts a button on a 320x568 screen that opens a sheet via [open], taps
/// it and settles. Returns the result future of [open].
Future<Future<T?>> openSheetOnSmallScreen<T>(
  WidgetTester tester, {
  required ThemeData theme,
  required Future<T?> Function(BuildContext context) open,
}) async {
  tester.view.physicalSize = smallScreenSize;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  late Future<T?> result;
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => result = open(context),
            child: const Text('Open sheet'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open sheet'));
  await tester.pumpAndSettle();
  return result;
}

/// Both themes, so sheets keep their semantic tokens in light and dark.
final sheetThemes = <String, ThemeData Function()>{
  'light': AppTheme.lightTheme,
  'dark': AppTheme.darkTheme,
};

/// The sheet surface still paints the `sheetBackground` token of [theme].
void expectSheetBackground(WidgetTester tester, ThemeData theme) {
  final token = theme.colorScheme.sheetBackground;
  final bottomSheet = find.byWidgetPredicate(
    (widget) => widget is BottomSheet && widget.backgroundColor == token,
  );
  final decorated = find.byWidgetPredicate(
    (widget) =>
        widget is Container &&
        widget.decoration is BoxDecoration &&
        (widget.decoration! as BoxDecoration).color == token,
  );
  expect(
    bottomSheet.evaluate().isNotEmpty || decorated.evaluate().isNotEmpty,
    isTrue,
    reason: 'sheet surface should use colorScheme.sheetBackground',
  );
}

/// [finder] lies fully inside the small screen.
void expectOnScreen(WidgetTester tester, Finder finder) {
  final rect = tester.getRect(finder);
  expect(
    smallScreen.contains(rect.topLeft) &&
        smallScreen.contains(rect.bottomRight - const Offset(0.01, 0.01)),
    isTrue,
    reason: '$finder at $rect should be fully on screen',
  );
}
