import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/home/presentation/widgets/home_ai_fab.dart';

void main() {
  group('buildAiActorNotificationRequest', () {
    test('a single ordinary item asks for its own confirmation', () {
      expect(
        buildAiActorNotificationRequest(
          isRecurring: false,
          idempotencyKey: 'mobile:optimistic_capture_0',
          receiptIdempotencyKeys: const ['mobile:optimistic_capture_0'],
        ),
        {'version': 1},
      );
    });

    test('every item of a multi-item receipt names the whole receipt', () {
      const keys = [
        'mobile:optimistic_capture_0',
        'mobile:optimistic_capture_2',
        'mobile:optimistic_capture_3',
      ];
      for (final key in keys) {
        expect(
          buildAiActorNotificationRequest(
            isRecurring: false,
            idempotencyKey: key,
            receiptIdempotencyKeys: keys,
          ),
          {'version': 1, 'groupIdempotencyKeys': keys},
        );
      }
    });

    test('recurring templates never request a push', () {
      expect(
        buildAiActorNotificationRequest(
          isRecurring: true,
          idempotencyKey: 'mobile:optimistic_capture_1',
          receiptIdempotencyKeys: const [
            'mobile:optimistic_capture_0',
            'mobile:optimistic_capture_2',
          ],
        ),
        isNull,
      );
    });

    test('an item outside the receipt list is confirmed on its own', () {
      expect(
        buildAiActorNotificationRequest(
          isRecurring: false,
          idempotencyKey: 'mobile:optimistic_other',
          receiptIdempotencyKeys: const [
            'mobile:optimistic_capture_0',
            'mobile:optimistic_capture_1',
          ],
        ),
        {'version': 1},
      );
    });

    test('the receipt list is copied, not shared with the caller', () {
      final keys = ['k0', 'k1'];
      final request = buildAiActorNotificationRequest(
        isRecurring: false,
        idempotencyKey: 'k0',
        receiptIdempotencyKeys: keys,
      )!;
      keys.add('k2');
      expect(request['groupIdempotencyKeys'], ['k0', 'k1']);
    });
  });
}
