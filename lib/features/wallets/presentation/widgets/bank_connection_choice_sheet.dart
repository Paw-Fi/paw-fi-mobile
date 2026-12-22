import 'package:flutter/material.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/home/presentation/models/bank_connection.dart';
import 'package:moneko/shared/widgets/sheet_scrollable_body.dart';

/// Sheet body that lets the user choose one of several bank connections.
/// The connections scroll inside the height-bounded sheet so every bank
/// stays reachable however many are linked.
class BankConnectionChoiceSheet extends StatelessWidget {
  const BankConnectionChoiceSheet({
    super.key,
    required this.title,
    required this.description,
    required this.connections,
    required this.nameOf,
    required this.detailOf,
  });

  final String title;
  final String description;
  final List<BankConnection> connections;
  final String Function(BankConnection connection) nameOf;
  final String Function(BankConnection connection) detailOf;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: SheetScrollableBody(
          scrollKey: const ValueKey('bank-connection-choices'),
          crossAxisAlignment: CrossAxisAlignment.start,
          header: [
            Text(
              title,
              style: TextStyle(
                color: colorScheme.foreground,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              description,
              style: TextStyle(color: colorScheme.mutedForeground),
            ),
            const SizedBox(height: 16),
          ],
          children: [
            for (final connection in connections)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  Icons.account_balance_rounded,
                  color: colorScheme.primary,
                ),
                title: Text(nameOf(connection)),
                subtitle: Text(detailOf(connection)),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(context).pop(connection),
              ),
          ],
        ),
      ),
    );
  }
}
