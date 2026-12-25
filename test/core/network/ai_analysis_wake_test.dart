import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/network/ai_analysis_wake.dart';
import 'package:moneko/core/network/function_region.dart';

void main() {
  late DateTime now;
  late AiAnalysisWake wake;
  late List<http.Request> sent;

  setUp(() {
    dotenv.testLoad(fileInput: 'SUPABASE_URL=https://x.supabase.co');
    now = DateTime(2026, 12, 25, 12);
    wake = AiAnalysisWake(now: () => now);
    sent = [];
  });

  test('it starts the function where entries are read, and tells it nothing '
      'about the user', () async {
    wake.client = FunctionRegionClient(
      MockClient((request) async {
        sent.add(request);
        return http.Response('ok', 200);
      }),
      region: FunctionRegion(),
    );

    await wake.wake();

    expect(sent, hasLength(1));
    expect(sent.single.method, 'OPTIONS');
    expect(
      '${sent.single.url}',
      'https://x.supabase.co/functions/v1/analyze-expense',
    );
    expect(sent.single.headers, {'x-region': functionRegion});
    expect(sent.single.bodyBytes, isEmpty);
  });

  test('it is asked at most once a minute', () async {
    wake.client = MockClient((request) async {
      sent.add(request);
      return http.Response('ok', 200);
    });

    await wake.wake();
    now = now.add(const Duration(seconds: 59));
    await wake.wake();
    expect(sent, hasLength(1));

    now = now.add(const Duration(seconds: 1));
    await wake.wake();
    expect(sent, hasLength(2));
  });

  test('no connection, or no client yet, disturbs nobody', () async {
    await wake.wake();
    wake.client = MockClient((_) => throw http.ClientException('offline'));
    await wake.wake();
  });
}
