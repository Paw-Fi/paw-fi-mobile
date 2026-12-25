import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/import/domain/import_models.dart';

/// Marks the rows of [rows] that are already stored in [existing]
/// ([DuplicateReason.inDb]), once per stored row: a file with two identical
/// rides imports one more when one is stored. Identical rows within the file
/// are separate transactions and never duplicates of each other.
///
/// The dedupe key includes a normalized description to prevent false
/// positives for same-day/same-amount transactions with different descriptions.
List<ImportParsedRow> markDuplicates(
    List<ImportParsedRow> rows, List<ExpenseEntry> existing,
    {String? targetAccountId}) {
  final storedCounts = <String, int>{};
  // One transaction can be known twice (its pending optimistic row and the
  // synced row): it is one stored row.
  final seenIdentities = <String>{};
  for (final entry in existing) {
    final identities = _identities(entry);
    final known = identities.any(seenIdentities.contains);
    seenIdentities.addAll(identities);
    if (known) continue;
    final key = _keyForExpense(entry, targetAccountId: targetAccountId);
    if (key != null) storedCounts[key] = (storedCounts[key] ?? 0) + 1;
  }
  Iterable<RowIssue> otherIssues(ImportParsedRow row) => row.issues.where(
      (i) => i != RowIssue.duplicateInFile && i != RowIssue.duplicateInDb);

  return rows.map((row) {
    if (!_consume(
        storedCounts, _keysForRow(row, targetAccountId: targetAccountId))) {
      return row.copyWith(
        isDuplicate: false,
        duplicateReason: DuplicateReason.none,
        issues: otherIssues(row).toList(),
      );
    }
    return row.copyWith(
      isDuplicate: true,
      duplicateReason: DuplicateReason.inDb,
      issues: [...otherIssues(row), RowIssue.duplicateInDb],
    );
  }).toList();
}

List<String> _identities(ExpenseEntry entry) => [
      'id:${entry.id}',
      if (entry.clientMutationId?.isNotEmpty ?? false)
        'mutation:${entry.clientMutationId}',
      if (entry.idempotencyKey?.isNotEmpty ?? false)
        'key:${entry.idempotencyKey}',
    ];

/// [rows] without one row per transaction that exists only on this device
/// ([pending], not yet on the server): that transaction syncs by itself, and
/// the server counts stored duplicates only among what it holds. A pending
/// transaction also known as [synced] is on the server already.
List<ImportParsedRow> withoutPendingMatches(List<ImportParsedRow> rows,
    {required List<ExpenseEntry> pending,
    required List<ExpenseEntry> synced,
    String? targetAccountId}) {
  final seen = {for (final entry in synced) ..._identities(entry)};
  final pendingCounts = <String, int>{};
  for (final entry in pending) {
    final identities = _identities(entry);
    final known = identities.any(seen.contains);
    seen.addAll(identities);
    if (known) continue;
    final key = _keyForExpense(entry, targetAccountId: targetAccountId);
    if (key != null) pendingCounts[key] = (pendingCounts[key] ?? 0) + 1;
  }
  return [
    for (final row in rows)
      if (!_consume(
          pendingCounts, _keysForRow(row, targetAccountId: targetAccountId)))
        row,
  ];
}

/// Takes one stored row of the first of [keys] that still has one.
bool _consume(Map<String, int> counts, List<String> keys) {
  for (final key in keys) {
    final count = counts[key] ?? 0;
    if (count == 0) continue;
    counts[key] = count - 1;
    return true;
  }
  return false;
}

/// What Moneko 6.0.3 saved as the category of an expense whose file states
/// none, guessed from words of its text. Such a row is uncategorized now, and
/// still the payment stored then. Mirrors the server, which decides
/// (save-transactions-batch/import-key-lookup.ts).
const _categoriesGuessedBy603 = ['software tools', 'licensing & fees'];

/// Builds the composite keys a parsed row can be stored under. Includes the
/// description to prevent false positives for same-day/same-amount transactions.
///
/// Key format: `date|amountCents|currency|category|type|descriptionPrefix`
///
/// The description is truncated to the first 40 chars (normalized) to avoid
/// minor whitespace or punctuation differences causing false negatives.
List<String> _keysForRow(
  ImportParsedRow row, {
  String? targetAccountId,
}) {
  if (!row.isValid) return const [];
  final date = row.date!;
  final dateKey = '${date.year}-${date.month}-${date.day}';
  final category = (row.category ?? '').trim().toLowerCase();
  final currency = (row.currency ?? '').trim().toUpperCase();
  final type = (row.type ?? 'expense').trim().toLowerCase();
  final desc =
      _normalizeDescription(_nonEmpty(row.description) ?? row.merchant);
  final accountKey = (targetAccountId ?? '').trim();
  return [
    for (final category in [
      category,
      if (category == 'uncategorized' && type == 'expense')
        ..._categoriesGuessedBy603,
    ])
      '$dateKey|${row.amountCents}|$currency|$category|$type|$accountKey|$desc',
  ];
}

/// Builds a composite key from an existing database entry.
String? _keyForExpense(
  ExpenseEntry entry, {
  String? targetAccountId,
}) {
  final date = entry.date.toLocal();
  final dateKey = '${date.year}-${date.month}-${date.day}';
  final category = (entry.category ?? '').trim().toLowerCase();
  final currency = (entry.currency ?? '').trim().toUpperCase();
  final type = (entry.type ?? 'expense').trim().toLowerCase();
  final accountKey =
      targetAccountId == null ? '' : (entry.walletId ?? '').trim();
  if (targetAccountId != null && accountKey != targetAccountId.trim()) {
    return null;
  }
  final desc =
      _normalizeDescription(_nonEmpty(entry.rawText) ?? entry.merchant);
  return '$dateKey|${entry.amountCents}|$currency|$category|$type|$accountKey|$desc';
}

String? _nonEmpty(String? value) =>
    value == null || value.trim().isEmpty ? null : value;

/// Normalizes a description (or, without one, the payee) for dedupe
/// comparison: lowercase, keep the letters and digits of every script,
/// truncate to 40 chars. Matches Desktop's `importDedupeKey`.
String _normalizeDescription(String? value) {
  if (value == null || value.trim().isEmpty) return '';
  final cleaned = value
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');
  if (cleaned.length <= 40) return cleaned;
  return cleaned.substring(0, 40);
}
