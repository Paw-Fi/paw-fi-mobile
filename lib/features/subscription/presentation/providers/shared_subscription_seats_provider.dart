import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart'
    show supabaseClientProvider;

class SharedSubscriptionSeats {
  const SharedSubscriptionSeats({required this.limit, required this.remaining});

  factory SharedSubscriptionSeats.fromJson(Map<String, dynamic> json) {
    final limit = json['seat_limit'];
    final remaining = json['remaining_seats'];
    if (limit is! int ||
        limit <= 0 ||
        !json.containsKey('remaining_seats') ||
        (remaining != null &&
            (remaining is! int || remaining < 0 || remaining > limit))) {
      throw const FormatException('Invalid shared subscription seat response');
    }
    return SharedSubscriptionSeats(limit: limit, remaining: remaining as int?);
  }

  final int limit;

  /// Null means there is no active subscription pool for this user.
  final int? remaining;
}

final sharedSubscriptionSeatsProvider = FutureProvider.autoDispose
    .family<SharedSubscriptionSeats, String>((ref, userId) async {
      final client = ref.watch(supabaseClientProvider);
      if (client.auth.currentUser?.id != userId) {
        throw StateError('Subscription seat account changed');
      }

      final row = await client
          .rpc('get_shared_subscription_seat_availability', params: const {})
          .single();
      if (client.auth.currentUser?.id != userId) {
        throw StateError('Subscription seat account changed');
      }
      return SharedSubscriptionSeats.fromJson(row);
    });
