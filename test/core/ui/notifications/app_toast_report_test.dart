import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/services/support_ticket_service.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/core/ui/notifications/issue_report.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<void> _signIn(String actor) async {
  final claims = base64Url
      .encode(
        utf8.encode(
          jsonEncode({
            'sub': actor,
            'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
          }),
        ),
      )
      .replaceAll('=', '');
  await Supabase.instance.client.auth.recoverSession(
    jsonEncode({
      'access_token': 'header.$claims.signature',
      'refresh_token': 'refresh-$actor',
      'token_type': 'bearer',
      'expires_in': 3600,
      'user': {
        'id': actor,
        'app_metadata': {},
        'user_metadata': {},
        'aud': 'authenticated',
        'created_at': '2026-12-12T00:00:00Z',
      },
    }),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Future<http.Response> Function(http.Request) respond;
  final requests = <http.Request>[];

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://example.test',
      anonKey: 'test-key',
      debug: false,
      httpClient: MockClient((request) {
        requests.add(request);
        return respond(request);
      }),
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
        localStorage: EmptyLocalStorage(),
      ),
    );
  });
  tearDownAll(() => Supabase.instance.dispose());
  setUp(() async {
    requests.clear();
    respond = (_) async => http.Response(
      jsonEncode({'success': true, 'ticketId': 'ticket-123', 'status': 'open'}),
      200,
      headers: {'content-type': 'application/json'},
    );
    await _signIn('A');
  });

  Future<void> mount(
    WidgetTester tester,
    void Function(BuildContext) show, {
    bool fallback = false,
    Brightness brightness = Brightness.light,
  }) async {
    final button = Builder(
      builder: (context) => TextButton(
        onPressed: () => show(context),
        child: const Text('Trigger'),
      ),
    );
    final theme = ThemeData(brightness: brightness);
    final child = fallback
        ? Localizations(
            locale: const Locale('en'),
            delegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: MediaQuery(
                data: const MediaQueryData(
                  size: Size(320, 700),
                  textScaler: TextScaler.linear(1.8),
                ),
                child: Theme(
                  data: theme,
                  child: ScaffoldMessenger(child: Scaffold(body: button)),
                ),
              ),
            ),
          )
        : MaterialApp(
            theme: theme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.8)),
              child: child!,
            ),
            home: Scaffold(body: button),
          );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          issueReportDeviceProvider.overrideWithValue(
            () async => {
              'appVersion': '5.1.0+280',
              'platform': 'ios',
              'model': 'iPhone',
              'name': 'private-device-name',
              'data': {'session': 'private-session'},
            },
          ),
        ],
        child: child,
      ),
    );
    await tester.tap(find.text('Trigger'));
    await tester.pumpAndSettle();
  }

  Future<void> cleanup(WidgetTester tester) async {
    final dismiss = find.text('Dismiss');
    if (dismiss.evaluate().isNotEmpty) {
      await tester.ensureVisible(dismiss.first);
      await tester.tap(dismiss.first);
      await tester.pumpAndSettle();
    }
    await tester.pumpWidget(const SizedBox());
  }

  Future<void> report(WidgetTester tester) async {
    await tester.tap(find.text('Report issue'));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 1));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    await tester.pumpAndSettle();
  }

  for (final fallback in [false, true]) {
    for (final brightness in Brightness.values) {
      testWidgets('CTA and Retry preserved fallback=$fallback $brightness', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(320, 700);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        var retries = 0;
        await mount(
          tester,
          (context) => AppToast.action(
            context,
            'Load failed',
            actionLabel: 'Retry',
            onPressed: () {
              retries++;
            },
            type: AppToastType.error,
          ),
          fallback: fallback,
          brightness: brightness,
        );
        expect(
          find.widgetWithText(TextButton, 'Report issue'),
          findsOneWidget,
        );
        expect(find.widgetWithText(TextButton, 'Retry'), findsOneWidget);
        final semantics = tester.ensureSemantics();
        expect(
          tester
              .getSize(find.widgetWithText(TextButton, 'Report issue'))
              .height,
          greaterThanOrEqualTo(48),
        );
        expect(tester, meetsGuideline(androidTapTargetGuideline));
        semantics.dispose();
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('Retry'));
        await tester.pumpAndSettle();
        expect(retries, 1);
        await cleanup(tester);
      });
    }
  }

  testWidgets('error wrapper preserves original string before normalization', (
    tester,
  ) async {
    await mount(
      tester,
      (context) => AppToast.error(
        context,
        'FunctionException: Missing relationship status: 500',
        stackTrace: StackTrace.fromString(
          '#0 origin (package:moneko/source.dart:12:3)',
        ),
        diagnostics: {
          'operation': 'load',
          'requestBody': {'merchant': 'private'},
        },
      ),
    );
    expect(
      find.text('FunctionException: Missing relationship status: 500'),
      findsNothing,
    );
    await report(tester);
    expect(
      find.text('Report sent. Thank you!'),
      findsOneWidget,
      reason:
          '${tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).toList()} requests=$requests',
    );
    final payload = jsonDecode(requests.single.body) as Map<String, dynamic>;
    final diagnostics = payload['diagnostics'];
    expect(
      diagnostics['error']['original'],
      'FunctionException: Missing relationship status: 500',
    );
    expect(diagnostics['stackSource'], 'origin_or_catch');
    expect(diagnostics['stack'], contains('source.dart:12:3'));
    expect(payload['source'], 'mobile_error_toast');
    expect(payload['message'].length, greaterThanOrEqualTo(10));
    expect(jsonEncode(payload), isNot(contains('private')));
    expect(payload['appVersion'], '5.1.0+280');
    expect(
      requests.single.headers['authorization'],
      startsWith('Bearer header.'),
    );
    await cleanup(tester);
  });

  testWidgets('banner report submits successfully without losing Retry', (
    tester,
  ) async {
    await mount(
      tester,
      (context) => AppToast.action(
        context,
        'Load failed',
        actionLabel: 'Retry',
        onPressed: () {},
        type: AppToastType.error,
      ),
      fallback: true,
    );
    await report(tester);
    expect(find.text('Report sent. Thank you!'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Retry'), findsOneWidget);
    expect(requests.length, 1);
    await cleanup(tester);
  });

  testWidgets('pending submission disables Report and cannot dispatch twice', (
    tester,
  ) async {
    final completion = Completer<http.Response>();
    respond = (_) => completion.future;
    await mount(tester, (context) => AppToast.error(context, 'Load failed'));
    await report(tester);
    expect(find.text('Sending diagnostic report...'), findsOneWidget);
    expect(
      tester
          .widget<TextButton>(
            find.widgetWithText(TextButton, 'Report issue'),
          )
          .onPressed,
      isNull,
    );
    expect(requests.length, 1);
    completion.complete(
      http.Response(
        '{"success":true,"ticketId":"ok"}',
        200,
        headers: {'content-type': 'application/json'},
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 1));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    await tester.pumpAndSettle();
    expect(find.text('Report sent. Thank you!'), findsOneWidget);
    await cleanup(tester);
  });

  testWidgets(
    'show typed error captures stack honestly and allows retry after rejection',
    (tester) async {
      respond = (_) async => http.Response(
        '{"success":false,"error":"Rejected"}',
        200,
        headers: {'content-type': 'application/json'},
      );
      await mount(
        tester,
        (context) => AppToast.show(
          context,
          'Load failed',
          type: AppToastType.error,
          originalError: const FunctionException(
            status: 503,
            details: {'code': 'SERVER_ERROR', 'request_id': 'request-id'},
          ),
        ),
      );
      await report(tester);
      expect(
        find.text(
          "We couldn't confirm that your report was sent. Please try again.",
        ),
        findsOneWidget,
        reason:
            '${tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).toList()} requests=$requests',
      );
      expect(find.text('Report issue'), findsOneWidget);
      expect(
        jsonDecode(requests.single.body)['diagnostics']['stackSource'],
        'toast_capture_not_exception',
      );
      respond = (_) async => http.Response(
        '{"success":true,"ticketId":"ok"}',
        200,
        headers: {'content-type': 'application/json'},
      );
      await report(tester);
      expect(find.text('Report sent. Thank you!'), findsOneWidget);
      expect(requests.length, 2);
      await cleanup(tester);
    },
  );

  testWidgets('missing session shows generic retryable report failure', (
    tester,
  ) async {
    await tester.runAsync(
      () => Supabase.instance.client.auth.signOut(scope: SignOutScope.local),
    );
    requests.clear();
    await mount(tester, (context) => AppToast.error(context, 'Sign in failed'));
    await tester.tap(find.text('Report issue'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        "We couldn't confirm that your report was sent. Please try again.",
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<TextButton>(
            find.widgetWithText(TextButton, 'Report issue'),
          )
          .onPressed,
      isNotNull,
    );
    expect(requests, isEmpty);
    await cleanup(tester);
  });

  testWidgets('account switch between toast and tap sends nothing', (
    tester,
  ) async {
    await mount(
      tester,
      (context) => AppToast.error(context, 'Old account failed'),
    );
    await tester.runAsync(() => _signIn('B'));
    await tester.tap(find.text('Report issue'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        "We couldn't confirm that your report was sent. Please try again.",
      ),
      findsOneWidget,
    );
    expect(requests, isEmpty);
    await cleanup(tester);
  });

  testWidgets(
    'a late original-actor failure cannot be reported by the next account',
    (tester) async {
      await tester.runAsync(() => _signIn('B'));
      await mount(
        tester,
        (context) =>
            AppToast.error(context, 'Old request failed', originalActorId: 'A'),
      );
      await report(tester);
      expect(
        find.text(
          "We couldn't confirm that your report was sent. Please try again.",
        ),
        findsOneWidget,
      );
      expect(requests, isEmpty);
      await cleanup(tester);
    },
  );

  testWidgets('reporting failures opt out and normal info has no CTA', (
    tester,
  ) async {
    await mount(
      tester,
      (context) =>
          AppToast.error(context, 'Reporting failed', offerReport: false),
    );
    expect(find.text('Report issue'), findsNothing);
    await tester.pump(const Duration(seconds: 8));
    await cleanup(tester);
    await mount(tester, (context) => AppToast.info(context, 'Normal info'));
    expect(find.text('Report issue'), findsNothing);
    await tester.pump(const Duration(seconds: 8));
    await cleanup(tester);
  });

  test(
    'service rejects malformed success and prevents mismatched actor dispatch',
    () async {
      final service = SupportTicketService(Supabase.instance.client);
      await expectLater(
        service.submitTicket(
          type: SupportTicketType.bug,
          message: 'Enough detail here',
          expectedActorId: 'B',
        ),
        throwsA(isA<SupportTicketException>()),
      );
      expect(requests, isEmpty);
      for (final body in [
        '{}',
        '{"success":false}',
        '{"success":true}',
        '{"success":true,"ticketId":""}',
        '{"success":true,"ticketId":123}',
      ]) {
        respond = (_) async => http.Response(
          body,
          200,
          headers: {'content-type': 'application/json'},
        );
        await expectLater(
          service.submitTicket(
            type: SupportTicketType.bug,
            message: 'Enough detail here',
            expectedActorId: 'A',
          ),
          throwsA(isA<SupportTicketException>()),
        );
      }
    },
  );

  test(
    'service pins the captured JWT when auth changes before HTTP dispatch',
    () async {
      final service = SupportTicketService(Supabase.instance.client);
      final token = Supabase.instance.client.auth.currentSession!.accessToken;
      final pending = service.submitTicket(
        type: SupportTicketType.bug,
        message: 'Captured error report',
        expectedActorId: 'A',
      );
      await _signIn('B');
      await pending;
      expect(requests.single.headers['authorization'], 'Bearer $token');
    },
  );
}
