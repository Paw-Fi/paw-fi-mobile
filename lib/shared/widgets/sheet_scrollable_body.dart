import 'package:flutter/widgets.dart';

/// Body of a bottom sheet whose content can outgrow the screen: a fixed
/// [header], a [children] section that scrolls when it does not fit, and a
/// fixed [footer] (actions) that always stays reachable. When everything
/// fits, the body shrinks to its content.
///
/// Needs a bounded height, which every modal bottom sheet provides: use it
/// as the content of `showModalBottomSheet` or `MonekoBottomSheet.show`, not
/// inside another scroll view. Sheets with text fields still add the keyboard
/// inset (`MediaQuery.viewInsetsOf`) as bottom padding around this body.
class SheetScrollableBody extends StatelessWidget {
  const SheetScrollableBody({
    super.key,
    this.header = const <Widget>[],
    required this.children,
    this.footer = const <Widget>[],
    this.crossAxisAlignment = CrossAxisAlignment.stretch,
    this.scrollKey,
  });

  final List<Widget> header;
  final List<Widget> children;
  final List<Widget> footer;
  final CrossAxisAlignment crossAxisAlignment;

  /// Key of the scrolling section, for tests and scroll restoration.
  final Key? scrollKey;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: crossAxisAlignment,
      children: [
        ...header,
        Flexible(
          child: SingleChildScrollView(
            key: scrollKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: crossAxisAlignment,
              children: children,
            ),
          ),
        ),
        ...footer,
      ],
    );
  }
}
