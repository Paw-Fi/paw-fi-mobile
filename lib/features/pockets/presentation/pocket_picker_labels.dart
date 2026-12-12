import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';

/// Picker labels by envelope id. When several currencies are offered or two
/// Pockets share a name, each label carries its Pocket's currency so the
/// choices can be told apart.
Map<String, String> pocketPickerLabels(Iterable<PocketEnvelope> pockets) {
  final list = pockets.toList(growable: false);
  String nameKey(PocketEnvelope pocket) => pocket.name.trim().toLowerCase();
  final currencies = {
    for (final pocket in list) pocket.currency.trim().toUpperCase(),
  };
  final nameCounts = <String, int>{};
  for (final pocket in list) {
    nameCounts.update(nameKey(pocket), (count) => count + 1, ifAbsent: () => 1);
  }
  return {
    for (final pocket in list)
      pocket.id: currencies.length > 1 || nameCounts[nameKey(pocket)]! > 1
          ? '${pocket.name} (${pocket.currency.trim().toUpperCase()})'
          : pocket.name,
  };
}
