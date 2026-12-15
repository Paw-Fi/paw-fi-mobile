import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/pockets/presentation/widgets/pockets_persistent_announcement.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('announcement is readable and dismissible in $brightness', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => const PocketsPersistentAnnouncement(),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(
        find.text('Hooray! Your Pockets are here to stay.'),
        findsOneWidget,
      );
      expect(
        find.textContaining('carry forward automatically'),
        findsOneWidget,
      );
      expect(find.textContaining('No more recreating Pockets'), findsNothing);
      await tester.tap(find.text('Got it!'));
      await tester.pumpAndSettle();
      expect(find.byType(PocketsPersistentAnnouncement), findsNothing);
    });
  }
}
