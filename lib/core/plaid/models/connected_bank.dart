import 'package:flutter/foundation.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';

/// What the server answers once a bank is connected, or connected again. It has
/// made a wallet for every account by then.
@immutable
class ConnectedBank {
  const ConnectedBank({
    required this.connectionId,
    required this.householdId,
    required this.name,
    required this.accountIds,
    required this.wallets,
  });

  factory ConnectedBank.fromJson(
    Map<String, dynamic> json, {
    required String userId,
    required String? name,
  }) {
    final accounts = [
      for (final account in json['accounts'] as List? ?? const [])
        Map<String, dynamic>.from(account as Map),
    ];
    return ConnectedBank(
      connectionId: json['connectionId'] as String,
      householdId: json['targetHouseholdId'] as String?,
      name: name,
      accountIds: {for (final account in accounts) account['id'] as String},
      wallets: [
        for (final account in accounts)
          if (account['linkedWallet'] case final Map<String, dynamic> wallet)
            WalletEntity.fromJson({
              ...wallet,
              'user_id': userId,
              'has_provider_balance':
                  account['provider_balance_current_cents'] != null,
              'current_balance_cents': _balanceOf(account),
            }),
      ],
    );
  }

  final String connectionId;
  final String? householdId;

  /// As the bank calls itself, when it is known.
  final String? name;
  final Set<String> accountIds;

  /// Those that exist already. The first sync makes up for any other.
  final List<WalletEntity> wallets;

  static int? _balanceOf(Map<String, dynamic> account) {
    final cents = (account['provider_balance_current_cents'] as num?)?.round();
    // What is owed comes as positive, what was overpaid as negative.
    return switch (account['type']) {
      'credit' || 'loan' when cents != null => -cents,
      _ => cents,
    };
  }
}
