import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/sync/mobile_sync_provider.dart';
import 'package:moneko/core/sync/mobile_sync_service.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:moneko/features/import_review/data/import_review_repository.dart';
import 'package:moneko/features/import_review/domain/import_review_models.dart';
import 'package:moneko/features/import_review/presentation/providers/import_review_provider.dart';

void main() {
  const launch = ImportReviewLaunch(reviewId: 'review-id', token: 'token');
  const pendingReview = ImportReview(
    status: 'pending',
    version: 1,
    expiresAt: null,
    items: [],
  );

  test('supports a launch override in a child provider scope', () async {
    final repository = _FakeImportReviewRepository();
    final parent = ProviderContainer(
      overrides: [importReviewRepositoryProvider.overrideWithValue(repository)],
    );
    final child = ProviderContainer(
      parent: parent,
      overrides: [importReviewLaunchProvider.overrideWithValue(launch)],
    );
    addTearDown(child.dispose);
    addTearDown(parent.dispose);

    final review = await child.read(importReviewProvider.future);

    expect(review.status, 'pending');
    expect(repository.inspectCount, 1);
  });

  test(
    'submission stays visible, prevents repeats, and preserves retry state',
    () async {
      final repository = _FakeImportReviewRepository();
      final container = ProviderContainer(
        overrides: [
          importReviewLaunchProvider.overrideWithValue(launch),
          importReviewRepositoryProvider.overrideWithValue(repository),
        ],
      );
      addTearDown(container.dispose);

      await container.read(importReviewProvider.future);
      final firstSubmit = container.read(importReviewProvider.notifier).submit(
        const {
          'item-id': ['currency:USD'],
        },
      );
      final repeatedSubmit = container
          .read(importReviewProvider.notifier)
          .submit(const {
            'item-id': ['currency:USD'],
          });

      expect(
        container.read(importReviewProvider).requireValue.isSubmitting,
        true,
      );
      expect(repository.submitCount, 1);

      repository.submission.completeError(Exception('offline'));
      await Future.wait([firstSubmit, repeatedSubmit]);

      final review = container.read(importReviewProvider).requireValue;
      expect(review.status, pendingReview.status);
      expect(review.isSubmitting, false);
      expect(review.submissionError, isNotNull);
    },
  );

  test('submission re-inspects when submit returns processing', () async {
    final repository = _FakeImportReviewRepository(
      inspectResponses: const [
        pendingReview,
        ImportReview(
          status: 'completed',
          version: 1,
          expiresAt: null,
          items: [],
        ),
      ],
      submitResult: const ImportReview(
        status: 'processing',
        version: 1,
        expiresAt: null,
        items: [],
      ),
    );
    final container = ProviderContainer(
      overrides: [
        importReviewLaunchProvider.overrideWithValue(launch),
        importReviewRepositoryProvider.overrideWithValue(repository),
      ],
    );
    addTearDown(container.dispose);

    await container.read(importReviewProvider.future);
    await container.read(importReviewProvider.notifier).submit(const {
      'item-id': ['currency:USD'],
    });

    expect(repository.submitCount, 1);
    expect(repository.inspectCount, 2);
    expect(
      container.read(importReviewProvider).requireValue.status,
      'completed',
    );
  });

  test(
    'a submission asked for a destination shows that request and sends the choice',
    () async {
      const needsDestination = ImportReview(
        status: 'pending',
        version: 1,
        expiresAt: null,
        items: [],
        actionRequired: ImportReview.chooseDestinationAction,
        destinations: [
          ImportReviewDestination(id: 'personal', isPersonal: true),
        ],
      );
      final repository = _FakeImportReviewRepository(
        submitResult: needsDestination,
      );
      final container = ProviderContainer(
        overrides: [
          importReviewLaunchProvider.overrideWithValue(launch),
          importReviewRepositoryProvider.overrideWithValue(repository),
        ],
      );
      addTearDown(container.dispose);

      await container.read(importReviewProvider.future);
      await container.read(importReviewProvider.notifier).submit(const {
        'item-id': ['currency:USD'],
      });
      final review = container.read(importReviewProvider).requireValue;
      expect(review.needsDestination, isTrue);
      expect(review.submissionError, isNull);
      expect(repository.lastDestinationId, isNull);

      await container.read(importReviewProvider.notifier).submit(const {
        'item-id': ['currency:USD'],
      }, destinationId: 'personal');
      expect(repository.lastDestinationId, 'personal');
      expect(
        repository.inspectCount,
        1,
        reason: 'no polling while waiting for a choice',
      );
    },
  );

  test(
    'saved transactions reach the lists, also after the page is closed',
    () async {
      const completed = ImportReview(
        status: 'completed',
        version: 1,
        expiresAt: null,
        items: [],
      );
      final sync = _Sync();
      final app = ProviderContainer(
        overrides: [
          authProvider.overrideWith(_Auth.new),
          mobileSyncServiceProvider.overrideWith((ref) async => sync),
          importReviewRepositoryProvider.overrideWithValue(
            _FakeImportReviewRepository(submitResult: completed),
          ),
        ],
      );
      addTearDown(app.dispose);
      final page = ProviderContainer(
        parent: app,
        overrides: [importReviewLaunchProvider.overrideWithValue(launch)],
      );
      int signals() =>
          app.read(transactionsFeedRefreshSignalProvider) +
          app.read(dashboardRefreshSignalProvider);

      await page.read(importReviewProvider.future);
      await page.read(importReviewProvider.notifier).submit(const {});
      page.dispose();
      await pumpEventQueue();

      expect(sync.userIds, ['user-1'], reason: 'only the server has the rows');
      expect(signals(), 0, reason: 'the lists would read the old rows again');
      sync.pull.complete(const MobileSyncResult(finished: true));
      await pumpEventQueue();
      expect(signals(), 2);
    },
  );

  test('initial inspection polls an already processing review', () async {
    final repository = _FakeImportReviewRepository(
      inspectResponses: const [
        ImportReview(
          status: 'processing',
          version: 1,
          expiresAt: null,
          items: [],
        ),
        ImportReview(
          status: 'completed',
          version: 1,
          expiresAt: null,
          items: [],
        ),
      ],
    );
    final container = ProviderContainer(
      overrides: [
        importReviewLaunchProvider.overrideWithValue(launch),
        importReviewRepositoryProvider.overrideWithValue(repository),
      ],
    );
    addTearDown(container.dispose);
    final subscription = container.listen(
      importReviewProvider,
      (_, __) {},
      fireImmediately: true,
    );
    addTearDown(subscription.close);

    final review = await container.read(importReviewProvider.future);

    expect(repository.inspectCount, 2);
    expect(review.status, 'completed');
  });
}

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'user-1', email: 'user@test.com');
}

class _Sync implements MobileSyncService {
  final userIds = <String>[];
  final pull = Completer<MobileSyncResult>();

  @override
  bool get isSyncing => false;

  @override
  Future<MobileSyncResult> sync({required String userId}) {
    userIds.add(userId);
    return pull.future;
  }

  @override
  int begunPasses = 0;

  @override
  Future<MobileSyncResult> syncAfter(int begun, {required String userId}) =>
      sync(userId: userId);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeImportReviewRepository implements ImportReviewRepository {
  _FakeImportReviewRepository({
    List<ImportReview>? inspectResponses,
    this.submitResult,
  }) : inspectResponses = inspectResponses ?? const [];

  final submission = Completer<ImportReview>();
  final List<ImportReview> inspectResponses;
  final ImportReview? submitResult;
  int submitCount = 0;
  int inspectCount = 0;
  String? lastDestinationId;

  @override
  Future<ImportReview> inspect({
    required String reviewId,
    required String? token,
  }) async {
    final responseIndex = inspectCount;
    inspectCount += 1;
    if (responseIndex < inspectResponses.length) {
      return inspectResponses[responseIndex];
    }
    return const ImportReview(
      status: 'pending',
      version: 1,
      expiresAt: null,
      items: [],
    );
  }

  @override
  Future<ImportReview> submit({
    required String reviewId,
    required String? token,
    required int version,
    required Map<String, List<String>?> selections,
    String? destinationId,
  }) {
    submitCount += 1;
    lastDestinationId = destinationId;
    if (submitResult != null) return Future.value(submitResult);
    return submission.future;
  }
}
