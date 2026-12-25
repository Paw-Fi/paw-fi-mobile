import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/app_initialization_provider_v2.dart';
import 'package:moneko/core/core.dart';
import 'package:moneko/features/auth/auth.dart';

/// Provider to check if user has bound their Telegram account
/// Keep alive to cache the binding status across navigation
final telegramBindingProvider =
    AsyncNotifierProvider<TelegramBinding, bool>(TelegramBinding.new);

class TelegramBinding extends AsyncNotifier<bool> {
  @override
  Future<bool> build() async {
    final userId = ref.watch(authProvider.select((user) => user.uid));
    final start = await runningStartOf(ref, userId);
    return start == null ? checkBinding() : _isBound(start.contactRow);
  }

  bool _isBound(Map<String, dynamic>? contact) =>
      (contact?['telegram_chat_id'] as String?)?.isNotEmpty ?? false;

  /// Check if user has bound Telegram by querying user_contacts table
  Future<bool> checkBinding() async {
    try {
      final user = ref.read(authProvider);
      if (user.isEmpty) return false;

      final List<dynamic> response = await supabase
          .from('user_contacts')
          .select('telegram_chat_id')
          .eq('user_id', user.uid)
          .order('id', ascending: false)
          .limit(1);

      return _isBound(response.firstOrNull as Map<String, dynamic>?);
    } catch (error) {
      return false;
    }
  }

  /// Refresh binding status
  Future<void> refresh() async {
    state = const AsyncValue.loading();
    state = await AsyncValue.guard(() => checkBinding());
  }

  /// Mark as verified without fetching from database
  /// Use this after successful verification to update UI immediately
  void setVerified() {
    state = const AsyncValue.data(true);
  }

  /// Clear cached state (useful on logout)
  void clear() {
    state = const AsyncValue.data(false);
  }
}
