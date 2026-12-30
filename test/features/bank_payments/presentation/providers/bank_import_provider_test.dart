import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/bank_payments/data/bank_import_repository.dart';
import 'package:moneko/features/bank_payments/domain/bank_import_stage.dart';
import 'package:moneko/features/bank_payments/domain/bank_payment_questions.dart';
import 'package:moneko/features/bank_payments/presentation/providers/bank_import_provider.dart';
import 'package:moneko/features/bank_payments/presentation/providers/bank_payment_questions_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'o@x.test');

  void end() => state = const AppUser(uid: '', email: '');
}

/// The server, from what it says at which second since the start.
class _Server implements BankImportRepository {
  _Server(this.now);

  final Duration Function() now;
  final events = <String>[];

  /// The first stage whose second has come, the latest first. An error is
  /// thrown.
  Map<int, Object> stages = {0: BankImportStage.running};
  Object? syncError;

  @override
  Future<BankImportStage> readStage(String connectionId) async {
    events.add('read');
    final second = stages.keys
        .where((second) => second <= now().inSeconds)
        .reduce((a, b) => a > b ? a : b);
    final stage = stages[second]!;
    if (stage is Error || stage is Exception) throw stage;
    return stage as BankImportStage;
  }

  @override
  Future<void> sync(String connectionId) async {
    events.add('sync ${now().inSeconds}');
    if (syncError case final error?) throw error;
  }
}

class _Wallets extends WalletActions {
  _Wallets(super.ref, this.onRefresh);

  final void Function() onRefresh;

  @override
  void refreshAccountData() => onRefresh();
}

class _Questions extends BankPaymentQuestionsNotifier {
  _Questions(this.onRefresh);

  final void Function() onRefresh;

  @override
  Future<BankPaymentQuestions?> build() async => null;

  @override
  Future<void> refresh() async => onRefresh();
}

/// Follows the first payments of a bank, whether or not a page shows it.
void main() {
  late _Server server;
  late ProviderContainer container;
  late List<BankImportStage> stages;
  Completer<void>? pull;

  void follow(void Function(FakeAsync async) body) => fakeAsync((async) {
    pull = null;
    server = _Server(() => async.elapsed);
    container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_Auth.new),
        bankImportRepositoryProvider.overrideWithValue(server),
        serverSavedRowsPullProvider.overrideWithValue(() async {
          server.events.add('pull');
          await pull?.future;
        }),
        walletActionsProvider.overrideWith(
          (ref) => _Wallets(ref, () => server.events.add('wallets')),
        ),
        bankPaymentQuestionsProvider.overrideWith(
          () => _Questions(() => server.events.add('questions')),
        ),
      ],
    );
    stages = [];
    container.listen(
      bankImportProvider('bank'),
      (_, stage) => stages.add(stage),
    );
    body(async);
    container.dispose();
  });

  void start() =>
      unawaited(container.read(bankImportProvider('bank').notifier).start());
  BankImportStage stage() => container.read(bankImportProvider('bank'));
  List<String> events() =>
      server.events.where((event) => event != 'read').toList();

  test('says the payments are here once this device has them', () {
    follow((async) {
      server.stages = {
        0: BankImportStage.running,
        5: BankImportStage.history,
        20: BankImportStage.done,
      };
      pull = Completer<void>();
      start();
      async.elapse(const Duration(seconds: 7));
      expect(events(), ['wallets', 'pull']);
      expect(stage(), BankImportStage.running);

      pull!.complete();
      async.flushMicrotasks();
      expect(stage(), BankImportStage.history);
      async.elapse(const Duration(minutes: 1));
      // The older ones are read as well, and nothing had to be asked for.
      expect(events(), [
        'wallets',
        'pull',
        'questions',
        'wallets',
        'pull',
        'questions',
      ]);
      expect(stages, [BankImportStage.history, BankImportStage.done]);

      server.events.clear();
      async.elapse(const Duration(minutes: 5));
      expect(server.events, isEmpty);
    });
  });

  test('asks for the payments when the bank does not report them', () {
    follow((async) {
      server.stages = {0: BankImportStage.running, 45: BankImportStage.done};
      start();
      async.elapse(const Duration(minutes: 1));
      expect(events().where((event) => event.startsWith('sync')), [
        'sync 10',
        'sync 30',
      ]);
      expect(stage(), BankImportStage.done);
    });
  });

  test('a sync that fails, or no connection, only means more patience', () {
    follow((async) {
      server
        ..syncError = Exception('offline')
        ..stages = {
          0: Exception('offline'),
          70: BankImportStage.running,
          90: BankImportStage.done,
        };
      start();
      async.elapse(const Duration(minutes: 2));
      expect(stages, [BankImportStage.done]);
    });
  });

  test('says when it takes long, and ends without a promise', () {
    follow((async) {
      start();
      async.elapse(const Duration(seconds: 119));
      expect(stage(), BankImportStage.running);
      async.elapse(const Duration(seconds: 10));
      expect(stage(), BankImportStage.delayed);
      async.elapse(const Duration(minutes: 10));
      expect(stages, [BankImportStage.delayed]);
      server.events.clear();
      async.elapse(const Duration(minutes: 5));
      expect(server.events, isEmpty);
    });
  });

  test('that is late still says so when it comes', () {
    follow((async) {
      server.stages = {
        0: BankImportStage.running,
        200: BankImportStage.history,
        400: BankImportStage.done,
      };
      start();
      async.elapse(const Duration(minutes: 9));
      expect(stages, [
        BankImportStage.delayed,
        BankImportStage.history,
        BankImportStage.done,
      ]);
    });
  });

  test('stops where the bank wants a new sign-in', () {
    follow((async) {
      server.stages = {
        0: BankImportStage.running,
        5: BankImportStage.needsReconnect,
      };
      start();
      async.elapse(const Duration(minutes: 1));
      expect(stage(), BankImportStage.needsReconnect);
      expect(events(), isEmpty);
      final reads = server.events.length;
      async.elapse(const Duration(minutes: 1));
      expect(server.events, hasLength(reads));

      // Connected again: it is followed from the start.
      server.stages = {60: BankImportStage.done};
      start();
      expect(stage(), BankImportStage.running);
      async.elapse(const Duration(seconds: 5));
      expect(stage(), BankImportStage.done);
    });
  });

  test('is followed once, and only for the account that connected it', () {
    follow((async) {
      start();
      start();
      async.elapse(const Duration(seconds: 1));
      expect(server.events, ['read']);
      (container.read(authProvider.notifier) as _Auth).end();
      server.stages = {0: BankImportStage.done};
      async.elapse(const Duration(minutes: 1));
      expect(events(), isEmpty);
      expect(stage(), BankImportStage.running);
    });
  });

  test('ends when the connection is gone, also from the start', () {
    for (final first in [
      {0: BankImportStage.gone},
      {0: BankImportStage.running, 5: BankImportStage.gone},
    ]) {
      follow((async) {
        server.stages = first;
        start();
        async.elapse(const Duration(minutes: 1));
        expect(stages, [BankImportStage.gone]);
        // What it left on this device is read again, once.
        expect(events(), ['wallets', 'pull', 'questions']);
        final reads = server.events.length;
        async.elapse(const Duration(minutes: 1));
        expect(server.events, hasLength(reads));
      });
    }
  });
}
