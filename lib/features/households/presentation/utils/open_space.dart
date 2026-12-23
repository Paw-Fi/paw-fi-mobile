import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';

/// The Spaces the backend currently lets [userId] use. Throws when it cannot
/// be asked: a cached list may still hold a Space the user was removed from.
Future<List<Household>> loadCurrentSpaces(
  ProviderContainer container,
  String userId,
) async {
  final spaces = await container
      .read(householdRepositoryProvider)
      .getUserHouseholds(userId);
  container.read(userHouseholdsProvider(userId).notifier).hydrate(spaces);
  return spaces;
}

/// Shows [householdId] as the current Space. Call it only for a Space the
/// backend confirmed.
Future<void> showSpace(ProviderContainer container, String householdId) async {
  await container
      .read(selectedHouseholdProvider.notifier)
      .selectHousehold(householdId);
  final selected = container.read(selectedHouseholdProvider);
  if (!selected.hasSelection ||
      selected.householdId != householdId ||
      selected.error != null) {
    throw StateError('The Space could not be selected');
  }
  container.read(viewModeProvider.notifier).setMode(ViewMode.household);
}
