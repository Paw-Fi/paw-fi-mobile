import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/ui/notifications/issue_report.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('route context excludes dynamic identifiers and secrets', () {
    expect(
      safeIssueRoute('/households/private-id/settings?token=private#secret'),
      '/households/<id>/settings',
    );
    expect(safeIssueRoute('/invites/short-token'), '/invites/<id>');
    expect(
      safeIssueRoute('/dashboard/transactions'),
      '/dashboard/transactions',
    );
  });

  test(
    'formatter excludes parser source data and repairs truncated UTF-16',
    () {
      expect(
        issueErrorDetails(
          const FormatException('Invalid JSON', 'private-financial-record'),
        )['original'],
        'Invalid JSON',
      );
      expect(
        issueErrorDetails(
          ArgumentError.value(
            'private-record',
            'transaction',
            'Invalid transaction',
          ),
        )['original'],
        'Invalid transaction',
      );
      final bounded = redactIssueText('${'a' * 7999}\u{1f600}');
      expect(bounded.codeUnits.last, isNot(inInclusiveRange(0xd800, 0xdfff)));
    },
  );
  test(
    'formatter preserves original technical evidence and typed identifiers',
    () {
      const error = FunctionException(
        status: 422,
        details: {
          'message': 'Invalid native currency',
          'code': 'CURRENCY_MISMATCH',
          'requestId': 'request-123',
          'authorization': 'secret-value',
          'record': {'merchant': 'private merchant'},
        },
      );
      expect(issueErrorDetails(error), {
        'type': 'FunctionException',
        'original': 'Invalid native currency',
        'code': 'CURRENCY_MISMATCH',
        'requestId': 'request-123',
        'status': 422,
      });
      expect(
        issueErrorDetails(
          const PostgrestException(
            message: 'Missing relationship',
            code: 'PGRST200',
            details: 'private row',
          ),
        ),
        {
          'type': 'PostgrestException',
          'original': 'Missing relationship',
          'code': 'PGRST200',
        },
      );
    },
  );

  test(
    'privacy filters secrets, URLs, email, dumps and non-allowlisted context',
    () {
      for (final input in [
        'Failed Authorization: Bearer private-token',
        'Failed access_token=private-token refresh_token=private-refresh',
        'Failed Session(accessToken: private-token)',
        'Failed https://example.test?token=private-token',
        'Failed person@example.test',
        'Failed {"merchant":"private-merchant","amount":10}',
        'Failed [private-row]',
      ]) {
        final output = redactIssueText(input);
        expect(output, isNot(contains('private-')));
        expect(output, isNot(contains('person@example')));
        expect(output, isNot(contains('https://')));
      }
      expect(
        safeIssueContext({
          'operation': 'update',
          'requestBody': {'amount': 10},
          'session': 'secret',
          'merchant': 'private',
          'code': 'REJECTED',
        }),
        {'operation': 'update', 'code': 'REJECTED'},
      );
      expect(redactIssueText('x' * 9000).length, 8000);
      expect(redactIssueText('خطأ في الاتصال'), 'خطأ في الاتصال');
      expect(
        () => redactIssueText('Failed password=x Authorization=y'),
        returnsNormally,
      );
    },
  );

  test(
    'snapshot is deep-frozen and submitted unchanged after later mutations',
    () async {
      final source = <String, dynamic>{
        'error': {'original': 'original'},
        'selectedCurrencies': ['EUR'],
        'route': '/wallets',
        'actorId': 'A',
      };
      Map<String, dynamic>? sent;
      final report = IssueReport(
        actorId: 'A',
        snapshot: source,
        device: Future.value({'appVersion': '5+1'}),
        currentActor: () => 'A',
        submit: (data, actor) async {
          sent = data;
        },
      );
      (source['error'] as Map)['original'] = 'changed';
      (source['selectedCurrencies'] as List).add('USD');
      expect(
        () => (report.snapshot['error'] as Map)['original'] = 'changed',
        throwsUnsupportedError,
      );
      await report.send();
      expect(sent!['error']['original'], 'original');
      expect(sent!['selectedCurrencies'], ['EUR']);
      expect(report.value, IssueReportState.sent);
      expect(jsonEncode(sent), isNot(contains('changed')));
    },
  );

  test('duplicate taps and successful repeats send only once', () async {
    var calls = 0;
    final completion = Completer<void>();
    final report = IssueReport(
      actorId: 'A',
      snapshot: const {},
      device: Future.value({}),
      currentActor: () => 'A',
      submit: (_, _) {
        calls++;
        return completion.future;
      },
    );
    final first = report.send();
    await report.send();
    await Future<void>.delayed(Duration.zero);
    expect(calls, 1);
    completion.complete();
    await first;
    await report.send();
    expect(calls, 1);
  });

  test('failure is retryable without changing original snapshot', () async {
    var calls = 0;
    final report = IssueReport(
      actorId: 'A',
      snapshot: const {'original': 'failure'},
      device: Future.value({}),
      currentActor: () => 'A',
      submit: (_, _) async {
        if (++calls == 1) throw StateError('offline');
      },
    );
    await report.send();
    await Future<void>.delayed(Duration.zero);
    expect(report.value, IssueReportState.failed);
    await report.send();
    expect(report.value, IssueReportState.sent);
    expect(calls, 2);
  });

  test('signed out reports never bind to a later signed in actor', () async {
    var calls = 0;
    final report = IssueReport(
      actorId: null,
      snapshot: const {},
      device: Future.value({}),
      currentActor: () => 'B',
      submit: (_, _) async {
        calls++;
      },
    );
    await report.send();
    expect(report.value, IssueReportState.failed);
    expect(report.canSend, true);
    expect(calls, 0);
  });

  test('actor switch before and during collection prevents dispatch', () async {
    var actor = 'A';
    var calls = 0;
    final device = Completer<Map<String, dynamic>>();
    final report = IssueReport(
      actorId: 'A',
      snapshot: const {},
      device: device.future,
      currentActor: () => actor,
      submit: (_, _) async {
        calls++;
      },
    );
    final pending = report.send();
    actor = 'B';
    device.complete({});
    await pending;
    expect(report.value, IssueReportState.failed);
    expect(report.canSend, true);
    await report.send();
    expect(calls, 0);
  });

  test('late completion cannot claim success to a different actor', () async {
    var actor = 'A';
    final completion = Completer<void>();
    final report = IssueReport(
      actorId: 'A',
      snapshot: const {},
      device: Future.value({}),
      currentActor: () => actor,
      submit: (_, _) => completion.future,
    );
    final pending = report.send();
    await Future<void>.delayed(Duration.zero);
    actor = 'B';
    completion.complete();
    await pending;
    expect(report.value, IssueReportState.failed);
    expect(report.canSend, true);
  });

  test(
    'timeout shows generic failure and retry ignores an older late result',
    () async {
      final completion = Completer<void>();
      var calls = 0;
      final report = IssueReport(
        actorId: 'A',
        snapshot: const {},
        device: Future.value({}),
        currentActor: () => 'A',
        timeout: const Duration(milliseconds: 1),
        submit: (_, _) {
          calls++;
          return calls == 1 ? completion.future : Future.value();
        },
      );
      await report.send();
      expect(report.value, IssueReportState.failed);
      expect(report.canSend, true);
      await report.send();
      expect(calls, 2);
      expect(report.value, IssueReportState.sent);
      completion.completeError(StateError('connection lost'));
      await Future<void>.delayed(Duration.zero);
      expect(report.canSend, false);
      expect(report.value, IssueReportState.sent);
    },
  );
}
