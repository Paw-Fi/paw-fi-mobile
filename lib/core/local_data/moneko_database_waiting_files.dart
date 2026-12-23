part of 'moneko_database.dart';

/// The app's own folders for photos, recordings and documents that wait to be
/// sent.
const _waitingFileFolders = ['pending_ai_inputs', 'queued_receipts'];

/// Every stored field and column that names a file in one of them.
const _waitingFileFields = {
  'localImagePath',
  'localAudioPath',
  'localPath',
  'localReceiptImagePath',
  'local_receipt_image_path',
};

extension MonekoDatabaseWaitingFiles on MonekoDatabase {
  /// Points stored paths of waiting files at the folders the app has now.
  ///
  /// iOS moves the app's folders, files included, when it updates the app or
  /// restores it on another iPhone, so a path stored before that names a
  /// folder that is gone. Runs when the database opens, before anything reads
  /// a path. [roots] are the app's support and documents folders.
  void _repointWaitingFiles(List<String> roots) {
    for (final (table, column) in [
      ('local_mutation_outbox', 'payload_json'),
      ('local_transactions', 'local_receipt_image_path'),
      // Work of a signed-out user, restored when they sign in again.
      (MonekoDatabase._logoutJournal, 'snapshot'),
    ]) {
      final rows = _db.select(
        'SELECT rowid AS row_id, $column AS stored FROM $table WHERE '
        '${[for (final folder in _waitingFileFolders) "instr($column, '/$folder/') > 0"].join(' OR ')}',
      );
      for (final row in rows) {
        final stored = row['stored'] as String;
        final current = column == 'local_receipt_image_path'
            ? _waitingFileIn(roots, stored)
            : _jsonWithWaitingFilesIn(roots, stored);
        if (current == stored) continue;
        _db.execute('UPDATE $table SET $column = ? WHERE rowid = ?', [
          current,
          row['row_id'],
        ]);
      }
    }
  }
}

String _waitingFileIn(List<String> roots, String path) {
  for (final root in roots) {
    for (final folder in _waitingFileFolders) {
      final kept = '/${p.basename(root)}/$folder/';
      final start = path.lastIndexOf(kept);
      if (start < 0) continue;
      return '$root/$folder/${path.substring(start + kept.length)}';
    }
  }
  return path;
}

String _jsonWithWaitingFilesIn(List<String> roots, String json) {
  Object? repoint(Object? value, [Object? field]) => switch (value) {
    Map() => {
      for (final entry in value.entries)
        entry.key: repoint(entry.value, entry.key),
    },
    List() => [for (final item in value) repoint(item)],
    String() when field == 'payload_json' => _jsonWithWaitingFilesIn(
      roots,
      value,
    ),
    String() when _waitingFileFields.contains(field) => _waitingFileIn(
      roots,
      value,
    ),
    _ => value,
  };

  try {
    return jsonEncode(repoint(jsonDecode(json)));
  } on FormatException {
    return json; // Unreadable work is handled where it is sent.
  }
}
