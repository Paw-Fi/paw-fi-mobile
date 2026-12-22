import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/home/presentation/providers/expense_activity_haptics_provider.dart';
import 'package:moneko/features/home/presentation/providers/expense_activity_provider.dart';

ExpenseActivity _row(ExpenseActivityStatus status) => (
  status: status,
  source: ExpenseActivitySource.text,
  imagePath: null,
  imageUrl: null,
  canDiscard: false,
  title: null,
  space: null,
  saved: status == ExpenseActivityStatus.added ? 1 : 0,
  amount: null,
  currency: null,
  transactionId: null,
  transactionIsRecurring: false,
  transactionVisual: null,
  showConfirmation: status == ExpenseActivityStatus.added,
  awaitingAnalysis: false,
);

void main() {
  final queued = _row(ExpenseActivityStatus.queued);
  final saving = _row(ExpenseActivityStatus.saving);
  final added = _row(ExpenseActivityStatus.added);
  final retry = _row(ExpenseActivityStatus.retry);

  test('out-of-order saves give one success after the last receipt', () {
    final feedback = ExpenseActivityHaptics();
    expect(feedback.update({'a': queued, 'b': queued}, initial: true), isNull);
    expect(feedback.update({'a': saving, 'b': added}, initial: false), isNull);
    final allSaved = {'a': added, 'b': added};
    expect(
      feedback.update(allSaved, initial: false),
      ExpenseActivityHaptic.success,
    );
    expect(feedback.update(allSaved, initial: false), isNull);
  });

  test('warnings do not replay on retry or hydration', () {
    final feedback = ExpenseActivityHaptics();
    expect(feedback.update({'a': retry}, initial: true), isNull);
    expect(feedback.update({'a': saving, 'b': queued}, initial: false), isNull);
    expect(
      feedback.update({'a': retry, 'b': retry}, initial: false),
      ExpenseActivityHaptic.warning,
    );
    expect(feedback.update({'a': retry, 'b': retry}, initial: false), isNull);
    expect(feedback.update({'a': added, 'b': retry}, initial: false), isNull);
    expect(feedback.update({'a': added}, initial: false), isNull);
  });

  test('dismissal does not turn a mixed batch into a successful batch', () {
    final feedback = ExpenseActivityHaptics();
    feedback.update({'a': queued, 'b': queued}, initial: true);
    expect(feedback.update({'b': saving}, initial: false), isNull);
    expect(feedback.update({'b': added}, initial: false), isNull);
  });
}
