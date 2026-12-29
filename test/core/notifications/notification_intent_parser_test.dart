import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/notifications/notification_intent.dart';
import 'package:moneko/core/notifications/notification_intent_parser.dart';

void main() {
  final parser = NotificationIntentParser();

  group('server event inventory mapping', () {
    test('maps every required household event type deterministically', () {
      final expectations = <String, NotificationIntentAction>{
        'expense_added': NotificationIntentAction.openExpenseSheet,
        'expense_edited': NotificationIntentAction.openExpenseSheet,
        'expense_deleted': NotificationIntentAction.openHouseholdDashboard,
        'income_added': NotificationIntentAction.openExpenseSheet,
        'income_edited': NotificationIntentAction.openExpenseSheet,
        'budget_warn': NotificationIntentAction.openBudgetStatus,
        'budget_alert': NotificationIntentAction.openBudgetStatus,
        'split_created': NotificationIntentAction.openExpenseSheet,
        'split_settled': NotificationIntentAction.openSettlementHistory,
        'settlement_completed': NotificationIntentAction.openSettlementHistory,
        'invite_accepted': NotificationIntentAction.openHouseholdDashboard,
        'member_joined': NotificationIntentAction.openHouseholdDashboard,
        'member_left': NotificationIntentAction.openHouseholdDashboard,
        'member_removed': NotificationIntentAction.openHouseholdDashboard,
        'member_reminded': NotificationIntentAction.openHouseholdDashboard,
        'invite_reminder_inviter':
            NotificationIntentAction.openHouseholdInvites,
        'invite_reminder_invitee':
            NotificationIntentAction.openHouseholdInviteAcceptance,
        'recurring_reminder': NotificationIntentAction.openRecurringEditor,
        'income_acknowledged': NotificationIntentAction.openExpenseSheet,
        'log_expense_reminder':
            NotificationIntentAction.openLogExpenseQuickEntry,
      };

      for (final entry in expectations.entries) {
        final intent = parser.fromData(<String, dynamic>{
          'event_type': entry.key,
          'household_id': 'hh-1',
          'expense_id': 'exp-1',
          'invite_token': 'token-1',
        });
        expect(intent.action, entry.value, reason: 'event: ${entry.key}');
      }
    });

    test('treats unsupported server-only invite events as unknown intent', () {
      final sent = parser.fromData(<String, dynamic>{
        'event_type': 'invite_sent',
      });
      final revoked = parser.fromData(<String, dynamic>{
        'event_type': 'invite_revoked',
      });

      expect(sent.action, NotificationIntentAction.unknown);
      expect(revoked.action, NotificationIntentAction.unknown);
      expect(parser.isSupportedEvent('invite_sent'), isFalse);
      expect(parser.isSupportedEvent('invite_revoked'), isFalse);
    });
  });

  group('notification data parsing', () {
    test('parses expense event to expense sheet intent', () {
      final intent = parser.fromData(<String, dynamic>{
        'event_type': 'expense_added',
        'notification_id': 'n-1',
        'expense_id': 'exp-1',
      });

      expect(intent.action, NotificationIntentAction.openExpenseSheet);
      expect(intent.expenseId, 'exp-1');
      expect(intent.notificationId, 'n-1');
    });

    test('parses income acknowledgement to income sheet intent', () {
      final intent = parser.fromData(<String, dynamic>{
        'event_type': 'income_acknowledged',
        'notification_id': 'n-2',
        'household_id': 'hh-1',
        'expense_id': 'income-1',
        'deep_link': 'moneko://expense/income-1',
      });

      expect(intent.action, NotificationIntentAction.openExpenseSheet);
      expect(intent.expenseId, 'income-1');
      expect(intent.householdId, 'hh-1');
      expect(intent.notificationId, 'n-2');
    });

    test('parses inviter reminder to invites page intent', () {
      final intent = parser.fromData(<String, dynamic>{
        'event_type': 'invite_reminder_inviter',
        'household_id': 'hh-1',
      });

      expect(intent.action, NotificationIntentAction.openHouseholdInvites);
      expect(intent.householdId, 'hh-1');
    });

    test('parses invitee reminder to invitation sheet intent', () {
      final intent = parser.fromData(<String, dynamic>{
        'event_type': 'invite_reminder_invitee',
        'invite_token': 'token-1',
      });

      expect(intent.action,
          NotificationIntentAction.openHouseholdInviteAcceptance);
      expect(intent.inviteToken, 'token-1');
    });

    test('parses recurring reminder to recurring editor intent', () {
      final intent = parser.fromData(<String, dynamic>{
        'event_type': 'recurring_reminder',
        'expense_id': 'rec-1',
        'type': 'income',
      });

      expect(intent.action, NotificationIntentAction.openRecurringEditor);
      expect(intent.recurringId, 'rec-1');
      expect(intent.recurringType, 'income');
    });

    test('routes a recurring reminder to its exact occurrence', () {
      final intent = parser.fromData(<String, dynamic>{
        'event_type': 'recurring_reminder',
        'expense_id': 'rec-1',
        'household_id': 'hh-1',
        'occurrence_date': '2026-09-30',
        'type': 'income',
      });
      expect(intent.action,
          NotificationIntentAction.openRecurringOccurrenceConfirmation);
      expect(intent.recurringId, 'rec-1');
      expect(intent.scheduledOccurrenceDate, DateTime(2026, 9, 30));
      expect(intent.householdId, 'hh-1');
      expect(intent.recurringType, 'income');
      expect(
          NotificationIntent.fromJson(intent.toJson()).scheduledOccurrenceDate,
          DateTime(2026, 9, 30));
    });

    test('a reminder of several payments opens their list', () {
      final intent = parser.fromData(<String, dynamic>{
        'event_type': 'recurring_reminder',
        'notification_id': 'row-1',
        'household_id': 'hh-1',
        'deep_link': 'moneko://recurring',
        'currencies': 'EUR,USD',
      });
      expect(intent.action, NotificationIntentAction.openRecurringPage);
      expect(intent.eventType, 'recurring_reminder');
      expect(intent.notificationId, 'row-1');
      expect(intent.householdId, 'hh-1');
      // Kept while the app waits for the sign-in.
      expect(NotificationIntent.fromJson(intent.toJson()).currencies,
          ['EUR', 'USD']);
    });

    test('retains nested occurrence dates and legacy deep-link dates', () {
      for (final data in <Map<String, dynamic>>[
        {
          'event_type': 'recurring_reminder',
          'payload': '{"expense_id":"rec-1","occurrence_date":"2026-09-30"}',
        },
        {
          'event_type': 'recurring_reminder',
          'expense_id': 'rec-1',
          'deep_link': 'moneko://recurring/rec-1?occurrence_date=2026-09-30',
        },
      ]) {
        final intent = parser.fromData(data);
        expect(intent.action,
            NotificationIntentAction.openRecurringOccurrenceConfirmation);
        expect(intent.scheduledOccurrenceDate, DateTime(2026, 9, 30));
      }
    });

    test('malformed occurrence dates keep the legacy editor route', () {
      for (final date in [
        '2026-02-30',
        '30/09/2026',
        '2026-9-30',
        '2026-09-30T00:00:00Z'
      ]) {
        final intent = parser.fromData({
          'event_type': 'recurring_reminder',
          'expense_id': 'rec-1',
          'occurrence_date': date,
        });
        expect(intent.action, NotificationIntentAction.openRecurringEditor);
        expect(intent.scheduledOccurrenceDate, isNull);
      }
    });

    test('parses log reminder to quick entry intent', () {
      final intent = parser.fromData(<String, dynamic>{
        'event_type': 'log_expense_reminder',
      });

      expect(intent.action, NotificationIntentAction.openLogExpenseQuickEntry);
    });

    test('a conflicting deep link cannot supply another series occurrence', () {
      final intent = parser.fromData({
        'event_type': 'recurring_reminder',
        'expense_id': 'rec-1',
        'deep_link': 'moneko://recurring/rec-2?occurrence_date=2026-09-30',
      });
      expect(intent.action, NotificationIntentAction.openRecurringEditor);
      expect(intent.recurringId, 'rec-1');
      expect(intent.scheduledOccurrenceDate, isNull);
    });

    test('uses split_group_id fallback for split-created payload', () {
      final intent = parser.fromData(<String, dynamic>{
        'event_type': 'split_created',
        'split_group_id': 'sg-1',
      });

      expect(intent.action, NotificationIntentAction.openExpenseSheet);
      expect(intent.splitGroupId, 'sg-1');
    });

    test('handles nested json-stringified payload values', () {
      final intent = parser.fromData(<String, dynamic>{
        'event_type': 'expense_added',
        'expense_data': '{"amount_cents":4500,"expense_id":"exp-nested-1"}',
      });

      expect(intent.action, NotificationIntentAction.openExpenseSheet);
      expect(intent.raw['expense_data'], isA<Map<String, dynamic>>());
      expect(intent.expenseId, 'exp-nested-1');
    });

    test('preserves payload household context when deep link overrides action',
        () {
      final intent = parser.fromData(<String, dynamic>{
        'event_type': 'member_joined',
        'household_id': 'hh-1',
        'deep_link': 'moneko://pockets',
      });

      expect(intent.action, NotificationIntentAction.openPocketsPage);
      expect(intent.householdId, 'hh-1');
    });

    test('maps wallet capture notification payload to expense sheet intent',
        () {
      final intent = parser.fromData(<String, dynamic>{
        'event_type': 'expense_added',
        'notification_type': 'wallet_pocket_update',
        'expense_id': 'exp-wallet-1',
        'deep_link': 'moneko://expense/exp-wallet-1',
      });

      expect(intent.action, NotificationIntentAction.openExpenseSheet);
      expect(intent.expenseId, 'exp-wallet-1');
    });

    test('maps capture Plus notification payload to pricing intent', () {
      final intent = parser.fromData(<String, dynamic>{
        'event_type': 'capture_plus_required',
        'notification_id': 'n-plus-1',
        'deep_link': 'https://moneko.io/pricing',
      });

      expect(intent.action, NotificationIntentAction.openExternalPricingPage);
      expect(intent.externalUrl, 'https://moneko.io/pricing');
      expect(intent.notificationId, 'n-plus-1');
    });
  });

  group('deep link parsing', () {
    test('maps the review of an email import and the linked banks', () {
      const id = '11111111-1111-4111-8111-111111111111';
      final review = parser.fromUri(Uri.parse('moneko://import-review/$id'));
      expect(review?.action, NotificationIntentAction.openImportReview);
      expect(review?.reviewId, id);
      expect(review?.requiresAuth, isTrue);

      final bank = parser.fromUri(
          Uri.parse('moneko://bank-connections?connection_id=$id'));
      expect(bank?.action, NotificationIntentAction.openBankConnections);
      expect(bank?.connectionId, id);
      expect(bank?.requiresAuth, isTrue);
      expect(
          parser.fromUri(Uri.parse('moneko://bank-connections'))?.connectionId,
          isNull);
    });

    test('leaves review links it does not own to the page of the email', () {
      for (final link in [
        'moneko://import-review/not-a-uuid',
        'https://moneko.io/import-review/11111111-1111-4111-8111-111111111111',
      ]) {
        expect(parser.fromUri(Uri.parse(link)), isNull, reason: link);
      }
    });

    test('maps household invitation deep link to acceptance intent', () {
      final intent =
          parser.fromUri(Uri.parse('moneko://households/join?token=my-token'));
      expect(intent?.action,
          NotificationIntentAction.openHouseholdInviteAcceptance);
      expect(intent?.inviteToken, 'my-token');
    });

    test('maps expense deep link to expense intent', () {
      final intent = parser.fromUri(Uri.parse('moneko://expense/exp-777'));
      expect(intent?.action, NotificationIntentAction.openExpenseSheet);
      expect(intent?.expenseId, 'exp-777');
    });

    test('maps household deep link to household dashboard intent', () {
      final intent = parser.fromUri(Uri.parse('moneko://household/hh-999'));
      expect(intent?.action, NotificationIntentAction.openHouseholdDashboard);
      expect(intent?.householdId, 'hh-999');
    });

    test('maps budget deep link to budget status intent', () {
      final intent = parser.fromUri(Uri.parse('moneko://budget/bud-1'));
      expect(intent?.action, NotificationIntentAction.openBudgetStatus);
      expect(intent?.budgetId, 'bud-1');
    });

    test('maps split deep link to expense intent with split id', () {
      final intent = parser.fromUri(Uri.parse('moneko://split/sg-1'));
      expect(intent?.action, NotificationIntentAction.openExpenseSheet);
      expect(intent?.splitId, 'sg-1');
      expect(intent?.splitGroupId, 'sg-1');
    });

    test('maps recurring deep link to recurring editor intent', () {
      final intent = parser.fromUri(Uri.parse('moneko://recurring/rec-1'));
      expect(intent?.action, NotificationIntentAction.openRecurringEditor);
      expect(intent?.recurringId, 'rec-1');
    });

    test('maps an occurrence deep link to the confirmation route', () {
      final intent = parser.fromUri(Uri.parse(
          'moneko://recurring/rec-1?occurrence_date=2026-09-30&household_id=hh-1'));
      expect(intent?.action,
          NotificationIntentAction.openRecurringOccurrenceConfirmation);
      expect(intent?.scheduledOccurrenceDate, DateTime(2026, 9, 30));
      expect(intent?.householdId, 'hh-1');
    });

    test('maps recurring root deep link to recurring page intent', () {
      final intent = parser.fromUri(Uri.parse('moneko://recurring'));
      expect(intent?.action, NotificationIntentAction.openRecurringPage);
    });

    test('maps log deep link to quick entry intent', () {
      final intent = parser.fromUri(Uri.parse('moneko://expenses/log'));
      expect(intent?.action, NotificationIntentAction.openLogExpenseQuickEntry);
    });

    test('maps home deep link to dashboard intent', () {
      final intent = parser.fromUri(Uri.parse('moneko://home'));
      expect(intent?.action, NotificationIntentAction.openHouseholdDashboard);
    });

    test('maps pockets deep link to pockets page intent', () {
      final intent = parser.fromUri(Uri.parse('moneko://pockets'));
      expect(intent?.action, NotificationIntentAction.openPocketsPage);
    });

    test('maps insights deep link to insights page intent', () {
      final intent = parser.fromUri(Uri.parse('moneko://insights'));
      expect(intent?.action, NotificationIntentAction.openInsightsPage);
    });

    test('maps household settings tab=2 deep link to invites intent', () {
      final intent =
          parser.fromUri(Uri.parse('moneko://household/hh-1/settings?tab=2'));
      expect(intent?.action, NotificationIntentAction.openHouseholdInvites);
      expect(intent?.householdId, 'hh-1');
    });

    test('maps the Moneko pricing URL to an external pricing intent', () {
      final intent = parser.fromUri(Uri.parse('https://moneko.io/pricing'));

      expect(intent?.action, NotificationIntentAction.openExternalPricingPage);
      expect(intent?.externalUrl, 'https://moneko.io/pricing');
      expect(intent?.requiresAuth, isFalse);
    });

    test('rejects arbitrary external URLs', () {
      final intent = parser.fromUri(Uri.parse('https://example.com/pricing'));

      expect(intent, isNull);
    });
  });
}
