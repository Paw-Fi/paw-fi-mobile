import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/import_review/domain/import_review_models.dart';

void main() {
  test('parses structured source and resolved transaction context', () {
    final review = ImportReview.fromJson({
      'status': 'completed',
      'version': 2,
      'expiresAt': '2026-08-14T10:00:00.000Z',
      'source': {
        'senderEmail': 'receipts@example.com',
        'subjectLine': 'August card receipts',
        'receivedAt': '2026-08-11T10:00:00.000Z',
        'files': [
          {'name': 'hotel.pdf', 'status': 'processed', 'transactionCount': 2},
        ],
      },
      'items': [
        {
          'id': 'item-1',
          'summary': 'Airport ride',
          'transaction': {
            'type': 'expense',
            'amount': 42.5,
            'currency': 'USD',
            'date': '2026-08-10',
            'merchant': 'City Taxi',
            'description': 'Airport ride',
            'category': 'transportation',
          },
          'issues': [],
          'saveStatus': 'saved',
          'transactionId': 'transaction-id',
        },
      ],
    });

    expect(review.source.senderEmail, 'receipts@example.com');
    expect(review.source.files.single.name, 'hotel.pdf');
    expect(review.source.files.single.transactionCount, 2);
    expect(review.items.single.transaction.amount, 42.5);
    expect(review.items.single.transaction.merchant, 'City Taxi');
    expect(review.items.single.saveStatus, 'saved');
    expect(review.items.single.transactionId, 'transaction-id');
  });

  test('a pending review whose Space is gone lists where it can save', () {
    final review = ImportReview.fromJson({
      'status': 'pending',
      'version': 1,
      'items': [],
      'actionRequired': 'choose_destination',
      'destinations': [
        {'id': 'personal', 'kind': 'personal', 'name': null},
        {'id': 'space-1', 'kind': 'space', 'name': 'Familie Müller'},
        {'id': '', 'kind': 'space', 'name': 'No id'},
        {'id': 'x', 'kind': 'household', 'name': 'Unknown kind'},
      ],
    });

    expect(review.needsDestination, isTrue);
    expect(
      review.destinations.map((d) => (d.id, d.isPersonal, d.name)).toList(),
      [('personal', true, null), ('space-1', false, 'Familie Müller')],
    );
    expect(review.copyWith(isSubmitting: true).needsDestination, isTrue);
    expect(review.copyWith(isSubmitting: true).destinations, hasLength(2));
  });

  test('only a pending review asks for a destination', () {
    final review = ImportReview.fromJson({
      'status': 'completed',
      'version': 1,
      'items': [],
      'actionRequired': 'choose_destination',
    });
    expect(review.needsDestination, isFalse);
  });

  test('saved, skipped and refused items are final; pending ones are not', () {
    for (final (status, isFinal) in const [
      ('saved', true),
      ('duplicate', true),
      ('declined', true),
      ('failed', true),
      ('pending', false),
      ('processing', false),
    ]) {
      final item = ImportReviewItem.fromJson({
        'id': 'item',
        'issues': [],
        'saveStatus': status,
      });
      expect(item.isFinal, isFinal, reason: status);
    }
  });
}
