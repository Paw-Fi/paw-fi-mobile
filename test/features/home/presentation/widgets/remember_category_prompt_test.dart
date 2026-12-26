import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/home/presentation/widgets/remember_category_prompt.dart';

void main() {
  bool offer({
    String? merchant = 'Blue Bottle',
    String? description,
    String? previous = 'other',
    String? next = 'coffee',
  }) => shouldOfferToRememberCategory(
    merchant: merchant,
    description: description,
    previousCategory: previous,
    category: next,
  );

  test('offered only for a real change to a specific category', () {
    expect(offer(), isTrue);
    // Correcting away from "other" is the main case, in any script.
    expect(offer(merchant: 'كارفور', next: 'بقالة'), isTrue);
    expect(offer(previous: 'coffee'), isFalse);
    expect(offer(previous: ' Coffee '), isFalse);
    expect(offer(next: 'other'), isFalse);
    expect(offer(next: 'uncategorized'), isFalse);
    expect(offer(next: ''), isFalse);
    expect(offer(next: null), isFalse);
  });

  test('needs a merchant or a description to anchor to', () {
    expect(offer(merchant: null), isFalse);
    expect(offer(merchant: '  ', description: ' '), isFalse);
    expect(offer(merchant: null, description: 'weekly shop'), isTrue);
  });

  test('a notification placeholder never teaches unrelated purchases', () {
    for (final description in ['通知自动记账', 'Notification capture', '通知から自動記録']) {
      expect(offer(merchant: null, description: description), isFalse);
      expect(offer(merchant: 'Café', description: description), isTrue);
      expect(offer(merchant: null, description: '$description – Café'), isTrue);
    }
  });

  test('the label is the merchant, otherwise the description', () {
    expect(
      rememberCategoryLabel(merchant: ' Blue Bottle ', description: 'latte'),
      'Blue Bottle',
    );
    expect(
      rememberCategoryLabel(merchant: '', description: ' बिग बाज़ार '),
      'बिग बाज़ार',
    );
    expect(rememberCategoryLabel(merchant: null, description: null), isNull);
    // A capture with only the server's placeholder has nothing to remember.
    expect(
      rememberCategoryLabel(
        merchant: null,
        description: walletCapturePlaceholderDescription,
      ),
      isNull,
    );
    expect(
      shouldOfferToRememberCategory(
        merchant: '',
        description: walletCapturePlaceholderDescription,
        previousCategory: 'other',
        category: 'groceries',
      ),
      isFalse,
    );
    // A merchant still anchors the preference even with the placeholder.
    expect(
      rememberCategoryLabel(
        merchant: 'Blue Bottle',
        description: walletCapturePlaceholderDescription,
      ),
      'Blue Bottle',
    );
  });
}
