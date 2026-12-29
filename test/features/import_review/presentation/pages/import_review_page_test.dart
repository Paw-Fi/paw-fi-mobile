import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/import_review/data/import_review_repository.dart';
import 'package:moneko/features/import_review/domain/import_review_models.dart';
import 'package:moneko/features/import_review/presentation/pages/import_review_page.dart';
import 'package:moneko/features/import_review/presentation/providers/import_review_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  const reviewId = '11111111-1111-4111-8111-111111111111';
  const token = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';
  const source = ImportReviewSource(
    senderEmail: 'receipts@example.com',
    subjectLine: 'August card receipts',
    files: [
      ImportReviewSourceFile(
        name: 'hotel.pdf',
        status: 'processed',
        transactionCount: 2,
      ),
    ],
  );
  const item = ImportReviewItem(
    id: 'item-1',
    summary: 'Airport ride',
    issues: [],
    transaction: ImportReviewTransaction(
      type: 'expense',
      amount: 42.5,
      currency: 'USD',
      date: null,
      merchant: 'City Taxi',
      description: 'Airport ride',
      category: 'transportation',
    ),
    saveStatus: 'saved',
  );

  testWidgets('pending review identifies its source and transaction', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          importReviewRepositoryProvider.overrideWithValue(
            const _FakeImportReviewRepository(
              ImportReview(
                status: 'pending',
                version: 1,
                expiresAt: null,
                items: [item],
                source: source,
              ),
            ),
          ),
        ],
        child: const MaterialApp(
          home: ImportReviewPage(reviewId: reviewId, token: token),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('August card receipts'), findsOneWidget);
    expect(find.text('receipts@example.com'), findsOneWidget);
    expect(find.text('hotel.pdf'), findsOneWidget);
    expect(find.text('USD 42.50'), findsOneWidget);
    expect(find.text('City Taxi'), findsOneWidget);
    expect(find.text('Transportation'), findsOneWidget);
  });

  testWidgets(
    'a review whose Space is gone saves only after a destination is chosen',
    (tester) async {
      final submissions = <String?>[];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            importReviewRepositoryProvider.overrideWithValue(
              _FakeImportReviewRepository(
                const ImportReview(
                  status: 'pending',
                  version: 1,
                  expiresAt: null,
                  items: [
                    ImportReviewItem(
                      id: 'item-1',
                      summary: 'Airport ride',
                      issues: [],
                    ),
                  ],
                  actionRequired: ImportReview.chooseDestinationAction,
                  destinations: [
                    ImportReviewDestination(id: 'personal', isPersonal: true),
                    ImportReviewDestination(
                      id: 'space-1',
                      isPersonal: false,
                      name: 'Familie Müller',
                    ),
                  ],
                ),
                submissions: submissions,
              ),
            ),
          ],
          child: const MaterialApp(
            home: ImportReviewPage(reviewId: reviewId, token: token),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Choose where to save'), findsOneWidget);
      expect(find.text('Personal'), findsOneWidget);
      expect(find.text('Familie Müller'), findsOneWidget);
      expect(find.text('Complete all items to submit'), findsOneWidget);

      await tester.ensureVisible(find.text('Familie Müller'));
      await tester.tap(find.text('Familie Müller'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Submit Review'));
      await tester.pumpAndSettle();

      expect(submissions, ['space-1']);
    },
  );

  testWidgets(
    'an item an earlier attempt saved is shown as saved and needs no destination',
    (tester) async {
      final submissions = <String?>[];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            importReviewRepositoryProvider.overrideWithValue(
              _FakeImportReviewRepository(
                const ImportReview(
                  status: 'pending',
                  version: 1,
                  expiresAt: null,
                  items: [
                    ImportReviewItem(
                      id: 'item-saved',
                      summary: 'Bäckerei Kraus',
                      issues: [],
                      saveStatus: 'saved',
                      transactionId: 'row-1',
                    ),
                    ImportReviewItem(
                      id: 'item-open',
                      summary: 'Lawson 渋谷',
                      issues: [],
                    ),
                  ],
                  actionRequired: ImportReview.chooseDestinationAction,
                  destinations: [
                    ImportReviewDestination(id: 'personal', isPersonal: true),
                  ],
                ),
                submissions: submissions,
              ),
            ),
          ],
          child: const MaterialApp(
            home: ImportReviewPage(reviewId: reviewId, token: token),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Already saved'), findsOneWidget);
      expect(find.text('Complete all items to submit'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Skip this transaction'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Bäckerei Kraus', skipOffstage: false), findsOneWidget);
      expect(
        find.text('Skip this transaction', skipOffstage: false),
        findsOneWidget,
        reason: 'only the unsaved item can be skipped',
      );
      // Clear the bottom action bar, which overlays the end of the list.
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Skip this transaction'));
      await tester.pumpAndSettle();
      expect(find.text('Skipping transaction'), findsOneWidget);
      await tester.tap(find.text('Submit Review'));
      await tester.pumpAndSettle();

      expect(submissions, [null], reason: 'nothing is left to save elsewhere');
    },
  );

  for (final (name, failure, reason) in [
    (
      'the server failed',
      const FunctionsHttpException(
        status: 503,
        details: {'status': 'retryable_failure'},
      ),
      'Something went wrong on our side. Please try again.',
    ),
    (
      'there is no connection',
      const FunctionsFetchException(
        details: SocketException('Failed host lookup'),
      ),
      'No internet connection. Please check your network and try again.',
    ),
  ]) {
    testWidgets(
      'a review that could not be loaded because $name says so and loads on retry',
      (tester) async {
        final repository = _FailingInspectRepository(
          failures: [failure, failure],
          review: const ImportReview(
            status: 'pending',
            version: 1,
            expiresAt: null,
            items: [item],
            source: source,
          ),
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              importReviewRepositoryProvider.overrideWithValue(repository),
            ],
            child: const MaterialApp(
              home: ImportReviewPage(reviewId: reviewId, token: token),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('This review link is unavailable or expired.'),
          findsNothing,
          reason: 'the link is fine',
        );
        expect(find.text('Failed to load'), findsOneWidget);
        expect(find.text(reason), findsOneWidget);
        expect(find.text('Go Back'), findsOneWidget);

        await tester.tap(find.text('Retry'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        expect(find.text(reason), findsOneWidget, reason: 'it failed again');

        await tester.tap(find.text('Retry'));
        await tester.pumpAndSettle();
        expect(repository.inspections, 3);
        expect(find.text('City Taxi'), findsOneWidget);
        expect(find.text('Retry'), findsNothing);
      },
    );
  }

  testWidgets('the retry can be reached on a small phone with large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final repository = _FailingInspectRepository(
      failures: List.filled(2, const FunctionsHttpException(status: 503)),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          importReviewRepositoryProvider.overrideWithValue(repository),
        ],
        child: const MaterialApp(
          home: ImportReviewPage(reviewId: reviewId, token: token),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Retry'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(repository.inspections, 2);
  });

  testWidgets('its owner opens it without the secret of the email link', (
    tester,
  ) async {
    final inspectedTokens = <String?>[];
    final repository = _FakeImportReviewRepository(
      const ImportReview(
        status: 'pending',
        version: 1,
        expiresAt: null,
        items: [item],
        source: source,
      ),
      inspectedTokens: inspectedTokens,
    );
    Future<void> open(String? token) async {
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            importReviewRepositoryProvider.overrideWithValue(repository),
          ],
          child: MaterialApp(
            home: ImportReviewPage(reviewId: reviewId, token: token),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await open(null);
    expect(inspectedTokens, [null]);
    expect(find.text('City Taxi'), findsOneWidget);

    await open('');
    expect(inspectedTokens, [null], reason: 'a broken link asks nobody');
    expect(
      find.text('This review link is unavailable or expired.'),
      findsOneWidget,
    );
  });

  testWidgets('a link that is wrong or has run out offers no retry', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          importReviewRepositoryProvider.overrideWithValue(
            _FailingInspectRepository(
              failures: [
                const FunctionsHttpException(
                  status: 404,
                  details: {'status': 'invalid'},
                ),
              ],
            ),
          ),
        ],
        child: const MaterialApp(
          home: ImportReviewPage(reviewId: reviewId, token: token),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Review unavailable'), findsOneWidget);
    expect(
      find.text('This review link is unavailable or expired.'),
      findsOneWidget,
    );
    expect(find.text('Retry'), findsNothing);
    expect(find.text('Go Back'), findsOneWidget);
  });

  testWidgets(
    'completed review shows logged transaction and closes to previous',
    (tester) async {
      late BuildContext previousContext;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            importReviewRepositoryProvider.overrideWithValue(
              const _FakeImportReviewRepository(
                ImportReview(
                  status: 'completed',
                  version: 1,
                  expiresAt: null,
                  items: [item],
                  source: source,
                ),
              ),
            ),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (context) {
                previousContext = context;
                return const Scaffold(body: Text('Previous page'));
              },
            ),
          ),
        ),
      );
      unawaited(
        Navigator.of(previousContext).push(
          MaterialPageRoute<void>(
            builder: (_) =>
                const ImportReviewPage(reviewId: reviewId, token: token),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('TRANSACTION LOGGED'), findsOneWidget);
      expect(find.text('USD 42.50'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Close this page'),
        300,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text('Close this page'), findsOneWidget);

      await tester.tap(find.text('Close this page'));
      await tester.pumpAndSettle();

      expect(find.text('Previous page'), findsOneWidget);
    },
  );
}

/// Fails the first inspections, then answers with [review].
class _FailingInspectRepository implements ImportReviewRepository {
  _FailingInspectRepository({required this.failures, this.review});

  final List<Object> failures;
  final ImportReview? review;
  var inspections = 0;

  @override
  Future<ImportReview> inspect({
    required String reviewId,
    required String? token,
  }) async {
    inspections++;
    if (inspections <= failures.length) throw failures[inspections - 1];
    return review!;
  }

  @override
  Future<ImportReview> submit({
    required String reviewId,
    required String? token,
    required int version,
    required Map<String, List<String>?> selections,
    String? destinationId,
  }) => throw UnimplementedError();
}

class _FakeImportReviewRepository implements ImportReviewRepository {
  const _FakeImportReviewRepository(
    this.review, {
    this.submissions,
    this.inspectedTokens,
  });

  final ImportReview review;
  final List<String?>? submissions;
  final List<String?>? inspectedTokens;

  @override
  Future<ImportReview> inspect({
    required String reviewId,
    required String? token,
  }) async {
    inspectedTokens?.add(token);
    return review;
  }

  @override
  Future<ImportReview> submit({
    required String reviewId,
    required String? token,
    required int version,
    required Map<String, List<String>?> selections,
    String? destinationId,
  }) async {
    submissions?.add(destinationId);
    return review;
  }
}
