import 'dart:async';

import 'package:collection/collection.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/core.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_auth_headers_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final walletListReaderProvider = Provider((ref) => WalletListReader());

/// Reads from the server every active wallet of a Space (null is Personal),
/// in every currency.
///
/// A start or a change makes the app read the lists of all Spaces at once.
/// Lists asked for in the same turn of the event loop travel in one request.
/// A request that has left is never joined: the caller may want to see a
/// change that is newer than it.
class WalletListReader {
  /// list-wallets refuses more Spaces than this in one request.
  static const _maxSpacesPerRequest = 50;

  final _waiting = <String, Map<String?, Completer<List<WalletEntity>>>>{};

  Future<List<WalletEntity>> read({
    required String userId,
    required String? householdId,
  }) {
    final space = householdId?.trim();
    final waiting = _waiting.putIfAbsent(userId, () {
      Timer.run(() => _send(userId, _waiting.remove(userId)!));
      return {};
    });
    return waiting
        .putIfAbsent(space == '' ? null : space, Completer.new)
        .future;
  }

  void _send(
    String userId,
    Map<String?, Completer<List<WalletEntity>>> waiting,
  ) {
    for (final spaces in waiting.keys.slices(_maxSpacesPerRequest)) {
      final together = spaces.length == 1
          ? Future<Map<String?, Map<String, dynamic>>?>.value()
          : _readTogether(userId, spaces);
      for (final space in spaces) {
        waiting[space]!.complete(
          together.then(
            (replies) async => _walletsOf(
              replies == null
                  ? await _request(userId, {
                      if (space != null) 'householdId': space,
                    })
                  : replies[space],
            ),
          ),
        );
      }
    }
  }

  /// The answer for each of [spaces]. Null from a server that does not know
  /// `householdIds` and answers for Personal alone.
  Future<Map<String?, Map<String, dynamic>>?> _readTogether(
    String userId,
    List<String?> spaces,
  ) async {
    final payload = await _request(userId, {'householdIds': spaces});
    final replies = {
      for (final reply
          in (payload?['data'] as List<dynamic>? ?? const [])
              .whereType<Map<String, dynamic>>())
        if (reply['status'] is int) reply['householdId'] as String?: reply,
    };
    return spaces.every(replies.containsKey) ? replies : null;
  }

  Future<Map<String, dynamic>?> _request(
    String userId,
    Map<String, Object?> body,
  ) async {
    final response = await runAuthenticatedWalletRead(
      auth: supabase.auth,
      userId: userId,
      invoke: (headers) => supabase.functions.invoke(
        'list-wallets',
        headers: headers,
        body: body,
      ),
    );
    return response.data as Map<String, dynamic>?;
  }

  List<WalletEntity> _walletsOf(Map<String, dynamic>? reply) {
    // One of several Spaces fails as if it had been asked for alone.
    if (reply?['status'] case final int status when status != 200) {
      throw FunctionException(status: status, details: reply);
    }
    if (reply == null || reply['success'] != true) {
      throw Exception(reply?['error']?.toString() ?? 'Failed to load wallets');
    }
    return (reply['data'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(WalletEntity.fromJson)
        .where((wallet) => !wallet.isArchived)
        .toList(growable: false);
  }
}

/// The wallets of a list filtered to [selectedCurrencies], or to
/// [selectedCurrency] when none are chosen.
List<WalletEntity> walletsInCurrencies(
  List<WalletEntity> wallets, {
  required String selectedCurrency,
  required List<String>? selectedCurrencies,
}) {
  final currencies = <String>{
    if (selectedCurrencies != null && selectedCurrencies.isNotEmpty)
      ...selectedCurrencies
    else if (selectedCurrency.trim().isNotEmpty)
      selectedCurrency.trim().toUpperCase(),
  };
  if (currencies.isEmpty) return wallets;
  return wallets
      .where(
        (wallet) => currencies.contains(wallet.currency.trim().toUpperCase()),
      )
      .toList(growable: false);
}
