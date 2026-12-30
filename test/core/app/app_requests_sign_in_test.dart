import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../helpers/whole_app.dart';

// In a file of its own: the app keeps the Space in memory for its whole run.
void main() {
  testWidgets('while the first sync fills an empty phone, each Pocket month is '
      'asked for at its start and at its end', (tester) async {
    final directory = Directory.systemTemp.createTempSync('moneko_app');
    addTearDown(() => directory.deleteSync(recursive: true));
    final app = WholeApp(tester, directory, withSpace: true);
    // Older entries, so the first sync comes in several pages.
    app.server.rows.addAll([
      for (var n = 0; n < 2500; n++) app.server.entry(400 + n, id: 1000 + n),
    ]);

    await app.run(
      stored: {
        'notifications_prompted:$appUserId': true,
        'moneko_view_mode': 'household',
        'selected_household_id:$appUserId': appSpaceId,
      },
      () async {
        await app.open();
        await app.pass(const Duration(seconds: 3));
        app.forget();
        unawaited(
          Supabase.instance.client.auth.signInWithPassword(
            email: 'mia@example.com',
            password: 'secret',
          ),
        );
        await app.pass(const Duration(seconds: 12));

        List<Map<String, dynamic>> sent(String target) => [
          for (final request in app.requests)
            if (request.target == target)
              jsonDecode(request.request.body) as Map<String, dynamic>,
        ];
        expect(sent('mobile_sync_pull_v1').length, greaterThan(2));

        final asked = [
          for (final request in sent('read_pocket_months_v1'))
            (request['p_months'] as List).cast<Map<String, dynamic>>(),
        ];
        final months = <String, int>{};
        for (final month in asked.expand((months) => months)) {
          final name = '${month['household_id']} ${month['budget_month']}';
          months[name] = (months[name] ?? 0) + 1;
        }
        // The rings of Home and the month of each home-screen widget.
        expect(months, hasLength(7));
        expect(months.values, everyElement(2));
        // At the start the month on screen, and all others together.
        expect(asked.take(2).map((months) => months.length), [1, 6]);
        expect(asked.first.single['household_id'], appSpaceId);
        // At the end some may still wait for the list of their own month.
        expect(asked.length, lessThanOrEqualTo(5));

        // Home has read this month whole: nobody reads its expenses again.
        final expenses = [
          for (final request in sent('get_user_transactions_page_v6'))
            if (request['p_type'] == 'expense') request['p_start_date'],
        ];
        expect(expenses, hasLength(5));
        expect(expenses.toSet(), hasLength(5));
        final today = DateTime.now().toUtc().toIso8601String();
        expect(
          expenses,
          everyElement(isNot(startsWith(today.substring(0, 7)))),
        );
        await app.close();
      },
    );
  });
}
