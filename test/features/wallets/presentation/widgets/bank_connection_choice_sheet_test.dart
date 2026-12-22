import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/home/presentation/models/bank_connection.dart';
import 'package:moneko/features/wallets/presentation/widgets/bank_connection_choice_sheet.dart';

import '../../../../helpers/small_screen_sheet_harness.dart';

void main() {
  final connections = [
    for (var index = 0; index < 12; index++)
      BankConnection(id: 'connection-$index'),
  ];

  for (final entry in sheetThemes.entries) {
    testWidgets(
      'many bank connections scroll and the last can be chosen (${entry.key})',
      (tester) async {
        final theme = entry.value();
        // Same presentation as the wallet "choose bank" sheets.
        final result = await openSheetOnSmallScreen<BankConnection>(
          tester,
          theme: theme,
          open: (context) => showModalBottomSheet<BankConnection>(
            context: context,
            backgroundColor: Theme.of(context).colorScheme.sheetBackground,
            showDragHandle: true,
            useSafeArea: true,
            builder: (context) => BankConnectionChoiceSheet(
              title: 'Choose bank',
              description: 'Pick the connection to continue with.',
              connections: connections,
              nameOf: (connection) => 'Bank ${connection.id}',
              detailOf: (connection) => 'Sync now available',
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        expectSheetBackground(tester, theme);
        expectOnScreen(tester, find.text('Choose bank'));

        final last = find.text('Bank connection-11');
        await tester.dragUntilVisible(
          last,
          find.byKey(const ValueKey('bank-connection-choices')),
          const Offset(0, -150),
        );
        await tester.pumpAndSettle();
        expectOnScreen(tester, last);
        expectOnScreen(tester, find.text('Choose bank'));

        await tester.tap(last);
        await tester.pumpAndSettle();
        expect((await result)?.id, 'connection-11');
      },
    );
  }
}
