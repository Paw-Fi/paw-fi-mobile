import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:moneko/core/core.dart';
import 'package:moneko/core/network/function_region.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_provider.dart';
import '../../data/models/subscription_details.dart';

/// A purchase was not started because the account's current subscription
/// could not be checked.
class SubscriptionUnknownException implements Exception {
  const SubscriptionUnknownException();

  @override
  String toString() => 'The current subscription could not be checked';
}

class SubscriptionManagementNotifier
    extends AsyncNotifier<SubscriptionDetails?> {
  // The server's last answer and the account it belongs to. A failed check
  // keeps it, for that account only.
  String? _knownUserId;
  SubscriptionDetails? _knownDetails;

  @override
  Future<SubscriptionDetails?> build() async {
    final user = ref.watch(authProvider);
    if (user.isEmpty) {
      _knownUserId = null;
      _knownDetails = null;
      return null;
    }

    return _fetchSubscriptionDetails(user.uid);
  }

  /// The request itself, apart so that a test can answer or fail it.
  @protected
  @visibleForTesting
  Future<Map<String, dynamic>?> requestSubscriptionDetails() async {
    final response = await supabase.functions.invoke(
      // Authenticated edge function - returns subscription for current user
      'get-subscription',
      method: HttpMethod.get,
      // Without the invoices, card and prices, for which the server would ask
      // Stripe up to three times in a row.
      queryParameters: const {'details': 'plan'},
    );

    if (response.status >= 400) {
      throw Exception(
          'Failed to fetch subscription details: ${response.status}');
    }

    return response.data as Map<String, dynamic>?;
  }

  /// A failed check answers with the last known subscription of the same
  /// account. Without one it fails: the state is then an error ("unknown"),
  /// never "no subscription".
  Future<SubscriptionDetails?> _fetchSubscriptionDetails(String userId) async {
    try {
      final data = await requestSubscriptionDetails();
      if (data != null) {
        appLog('Subscription details received: $data',
            name: 'SubscriptionManagement');
      }

      final details = data == null ? null : SubscriptionDetails.fromJson(data);
      _knownUserId = userId;
      _knownDetails = details;
      return details;
    } catch (e, stack) {
      appLog('Error fetching subscription details',
          name: 'SubscriptionManagement', error: e, stackTrace: stack);
      if (_knownUserId == userId) return _knownDetails;
      rethrow;
    }
  }

  Future<void> refresh() async {
    state = const AsyncValue.loading();
    state = await AsyncValue.guard(() async {
      final user = ref.read(authProvider);
      if (user.isEmpty) return null;
      return _fetchSubscriptionDetails(user.uid);
    });

    // Cross-invalidate: Mark subscriptionNotifierProvider as stale
    // This ensures consistency between the two subscription providers.
    // When subscriptionNotifierProvider is next watched (e.g., by router),
    // it will refetch fresh data from the database.
    ref.invalidate(subscriptionNotifierProvider);
    appLog('Cross-invalidated subscriptionNotifierProvider',
        name: 'SubscriptionManagement');
  }

  /// Only starts the trial; the caller asks for the new subscription.
  Future<void> grantPaywallReturnTrial() async {
    final user = ref.read(authProvider);
    if (user.isEmpty) throw Exception('User not logged in');

    final session = supabase.auth.currentSession;
    final accessToken = session?.accessToken;
    final supabaseUrl = Constants.supabaseUrl.trim();
    final anonKey = Constants.supabaseAnon.trim();
    if (accessToken == null || accessToken.isEmpty) {
      throw Exception('Missing Supabase session for trial activation');
    }
    if (supabaseUrl.isEmpty || anonKey.isEmpty) {
      throw Exception('Supabase configuration is missing');
    }

    try {
      final uri = Uri.parse('$supabaseUrl/functions/v1/update-subscription');
      appLog('Granting onboarding trial via direct HTTP: $uri',
          name: 'SubscriptionManagement');
      final response = await FunctionRegionClient(http.Client()).post(
        uri,
        headers: {
          'Authorization': 'Bearer $accessToken',
          'apikey': anonKey,
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'action': 'grant_paywall_return_trial',
        }),
      );

      appLog(
        'Trial grant HTTP response status=${response.statusCode} body=${response.body}',
        name: 'SubscriptionManagement',
      );

      if (response.statusCode >= 400) {
        String errorMsg = 'Failed to grant onboarding trial';
        try {
          final payload = jsonDecode(response.body);
          if (payload is Map && payload['error'] != null) {
            errorMsg = payload['error'].toString();
          }
        } catch (_) {}
        throw Exception(errorMsg);
      }
    } catch (e, stack) {
      appLog('Error granting onboarding trial',
          name: 'SubscriptionManagement', error: e, stackTrace: stack);
      rethrow;
    }
  }
}

final subscriptionManagementProvider =
    AsyncNotifierProvider<SubscriptionManagementNotifier, SubscriptionDetails?>(
  () => SubscriptionManagementNotifier(),
);

/// How readers take the state of [subscriptionManagementProvider]: while the
/// subscription is unknown, nobody is treated as Free.
extension SubscriptionDetailsAsyncValue on AsyncValue<SubscriptionDetails?> {
  /// True until the server has answered once for this account. An error may
  /// still carry the value from before (signed out, or another account);
  /// that value is not this account's subscription.
  bool get isSubscriptionUnknown => hasError || !hasValue;

  /// The server's last answer for this account, null while it is unknown.
  SubscriptionDetails? get knownDetails => hasError ? null : valueOrNull;
}
