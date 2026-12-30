import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/bank_payments/data/bank_import_repository.dart';
import 'package:moneko/features/bank_payments/domain/bank_import_stage.dart';
import 'package:moneko/features/bank_payments/presentation/providers/bank_payment_questions_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';

/// Follows the payments of a connection until they are here, by its id. It goes
/// on when the page that started it is left.
final bankImportProvider =
    NotifierProvider.family<BankImportNotifier, BankImportStage, String>(
      BankImportNotifier.new,
    );

class BankImportNotifier extends FamilyNotifier<BankImportStage, String> {
  static const _pause = Duration(seconds: 2);
  static const _longPause = Duration(seconds: 5);

  /// What most banks need for the latest payments.
  static const _usualTime = Duration(minutes: 2);

  /// Later payments come with the app's own syncs.
  static const _patience = Duration(minutes: 10);

  bool _isFollowing = false;

  @override
  BankImportStage build(String arg) => BankImportStage.running;

  /// Does nothing while it follows them already.
  Future<void> start() async {
    if (_isFollowing) return;
    _isFollowing = true;
    state = BankImportStage.running;
    try {
      await _follow();
    } finally {
      _isFollowing = false;
    }
  }

  Future<void> _follow() async {
    final userId = ref.read(authProvider).uid;
    final repository = ref.read(bankImportRepositoryProvider);
    // The bank usually reports its payments. Asking helps when it does not.
    var askAt = const Duration(seconds: 10);
    var waited = Duration.zero;
    while (waited < _patience) {
      try {
        final stage = await repository.readStage(arg);
        if (ref.read(authProvider).uid != userId) return;
        if (stage != BankImportStage.running && stage != state) {
          if (stage != BankImportStage.needsReconnect) await _showPayments();
          state = stage;
        }
        if (stage.isFinal) return;
      } catch (_) {
        // Offline: the import goes on without this device.
      }
      if (state.isWaiting) {
        if (waited >= _usualTime) state = BankImportStage.delayed;
        if (waited >= askAt) {
          askAt += const Duration(seconds: 20);
          unawaited(repository.sync(arg).catchError((Object _) {}));
        }
      }
      final pause = state == BankImportStage.running ? _pause : _longPause;
      await Future<void>.delayed(pause);
      waited += pause;
    }
  }

  /// Everything on this device that shows them reads them now.
  Future<void> _showPayments() async {
    ref.read(walletActionsProvider).refreshAccountData();
    await ref.read(serverSavedRowsPullProvider)();
    unawaited(ref.read(bankPaymentQuestionsProvider.notifier).refresh());
  }
}
