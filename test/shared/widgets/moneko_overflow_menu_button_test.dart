import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/shared/widgets/moneko_overflow_menu_button.dart';

void main() {
  testWidgets('a removed action cannot run from an open overflow menu',
      (tester) async {
    final selected = <String?>[];
    final actions = ValueNotifier([
      const AdaptivePopupMenuItem(label: 'Edit wallet', value: 'edit'),
      const AdaptivePopupMenuItem(label: 'Delete wallet', value: 'delete'),
    ]);
    addTearDown(actions.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: ValueListenableBuilder<List<AdaptivePopupMenuItem<String>>>(
              valueListenable: actions,
              builder: (context, entries, _) =>
                  MonekoOverflowMenuButton<String>(
                items: entries,
                onSelected: (_, entry) => selected.add(entry.value),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byType(MonekoOverflowMenuButton<String>));
    await tester.pumpAndSettle();
    actions.value = [actions.value.first];
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete wallet'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(selected, isEmpty);

    await tester.tap(find.byType(MonekoOverflowMenuButton<String>));
    await tester.pumpAndSettle();
    actions.value = [
      const AdaptivePopupMenuItem(label: 'Edit wallet', value: 'edit'),
    ];
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit wallet'));
    await tester.pumpAndSettle();
    expect(selected, ['edit']);
  });
}
