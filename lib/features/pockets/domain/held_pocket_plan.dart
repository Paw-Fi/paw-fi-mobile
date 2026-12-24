import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/domain/pocket_name.dart';
import 'package:uuid/uuid.dart';

/// The lineage of a new Pocket, the same in every save that holds it. The
/// server stores it, so a Pocket whose save arrived but was never answered can
/// be told from another member's Pocket with the same name.
String newPocketLineageId(String userId, String pocketId) =>
    const Uuid().v5(Namespace.url.value, 'moneko:pocket:$userId:$pocketId');

/// A Pocket of a held plan whose new name another Pocket of the month has.
/// [canUpdateExisting]: it is a new one, so the user may mean that Pocket.
typedef TakenPocketName = ({String id, String name, bool canUpdateExisting});

/// The user has to settle these names before the held plan can be applied.
/// Nothing was sent; the plan stays held.
class HeldPocketNamesTaken implements Exception {
  const HeldPocketNamesTaken(this.pockets);

  final List<TakenPocketName> pockets;

  @override
  String toString() => 'POCKET_NAME_TAKEN';
}

/// The Pockets of a held plan as they apply to the month's [current] ones, and
/// those whose name is taken. A new Pocket the month already has is found by
/// its lineage and listed once. [answers] holds, by Pocket ID, the name the
/// user chose, or null to update the Pocket that has the name: it gets the
/// amount, and the categories added to its own [currentCategories].
/// [nameRefused]: the server refused a name of this plan for the month as it
/// still is. When the app itself finds none taken, it asks about every new or
/// renamed Pocket, so the same plan is never sent and refused again.
({List<Map<String, dynamic>> pockets, List<TakenPocketName> taken})
settleHeldPocketNames({
  required List<dynamic> pockets,
  required Set<String> deletedIds,
  required String currency,
  required List<PocketEnvelope> current,
  required Map<String, List<String>> currentCategories,
  Map<String, String?> answers = const {},
  bool nameRefused = false,
}) {
  final currentById = {
    for (final pocket in current)
      if (!deletedIds.contains(pocket.id)) pocket.id: pocket,
  };
  PocketEnvelope? named(Object? name) => currentById.values
      .where((pocket) => pocketNameKey(pocket.name) == pocketNameKey('$name'))
      .firstOrNull;
  bool isNew(Object? id) => !currentById.containsKey(id);

  final rows = [
    for (final raw in pockets.cast<Map>())
      if (!deletedIds.contains(raw['id']) &&
          '${raw['currency'] ?? currency}'.toUpperCase() ==
              currency.toUpperCase())
        Map<String, dynamic>.from(raw),
  ];
  final settled = <String, Map<String, dynamic>>{};
  // New ones last: one that is a Pocket of the month replaces its older entry.
  for (final row in [
    ...rows.where((row) => !isNew(row['id'])),
    ...rows.where((row) => isNew(row['id'])),
  ]) {
    final id = '${row['id']}';
    final lineage = row['rolloverGroupId'];
    final own = currentById.values
        .where((pocket) => lineage != null && pocket.rolloverGroupId == lineage)
        .firstOrNull;
    if (isNew(id) && own != null) {
      row
        ..['id'] = own.id
        ..remove('rolloverGroupId');
    } else if (isNew(id) && answers.containsKey(id) && answers[id] == null) {
      if (named(row['name']) case final chosen?) {
        settled[chosen.id] = {
          'id': chosen.id,
          'name': chosen.name,
          'budgetAmountCents': row['budgetAmountCents'],
          if (row['categories'] case final List<dynamic> added)
            'categories': {...?currentCategories[chosen.id], ...added}.toList(),
        };
        continue;
      }
    }
    // The user's own Pocket was asked about by the ID the month has for it.
    if (answers['${row['id']}'] ?? answers[id] case final name?) {
      row['name'] = name;
    }
    settled['${row['id']}'] = row;
  }

  final names = {
    for (final pocket in currentById.values) pocket.id: pocket.name,
    for (final MapEntry(key: id, value: row) in settled.entries)
      if (row['name'] case final String name) id: name,
  };
  // As on the server: a copied month may keep similar names it had.
  bool isCopy(String id) =>
      isNew(id) &&
      !answers.containsKey(id) &&
      settled[id]?['rolloverGroupId'] != null;
  TakenPocketName entry(String id) => (
    id: id,
    name: names[id]!,
    canUpdateExisting: isNew(id) && named(names[id]) != null,
  );
  final taken = [
    for (final id in settled.keys)
      if (names.containsKey(id) &&
          isPocketNameTaken(
            names[id]!,
            currentName: currentById[id]?.name,
            otherNames: [
              for (final MapEntry(key: other, value: name) in names.entries)
                if (other != id && !(isCopy(id) && isCopy(other))) name,
            ],
          ))
        entry(id),
  ];
  return (
    pockets: settled.values.toList(growable: false),
    taken: taken.isEmpty && nameRefused && answers.isEmpty
        ? [
            for (final id in settled.keys)
              if (names.containsKey(id) &&
                  names[id]!.trim() != currentById[id]?.name.trim())
                entry(id),
          ]
        : taken,
  );
}
