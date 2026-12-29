import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/profile/data/notification_choices_repository.dart';

/// Whether the signed-in account gets reminders to log spending or, for the ID
/// of a Shared Space, is told about the transactions of its other members.
final notificationChoiceProvider = AsyncNotifierProvider.autoDispose
    .family<NotificationChoiceController, bool, String?>(
      NotificationChoiceController.new,
    );

class NotificationChoiceController
    extends AutoDisposeFamilyAsyncNotifier<bool, String?> {
  @override
  Future<bool> build(String? householdId) {
    final userId = ref.watch(authProvider.select((user) => user.uid));
    return ref
        .watch(notificationChoicesRepositoryProvider)
        .isEnabled(userId, householdId: householdId);
  }

  /// Shows the choice at once and takes it back when the server did not get it:
  /// the notifications would go on as before.
  Future<void> setEnabled(bool enabled) async {
    final userId = ref.read(authProvider).uid;
    final previous = state;
    // The answer may come after the settings were closed.
    final link = ref.keepAlive();
    state = AsyncData(enabled);
    try {
      await ref
          .read(notificationChoicesRepositoryProvider)
          .setEnabled(userId, enabled, householdId: arg);
    } catch (_) {
      // Unless somebody else has signed in since: this is their choice now.
      if (ref.read(authProvider).uid == userId) state = previous;
      rethrow;
    } finally {
      link.close();
    }
  }
}
