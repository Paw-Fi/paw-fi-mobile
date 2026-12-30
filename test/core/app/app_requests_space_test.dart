import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../helpers/whole_app.dart';

// In a file of its own: the app keeps the Space in memory for its whole run.
void main() {
  testWidgets('the balances of a Space do not wait for the news', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync('moneko_app');
    addTearDown(() => directory.deleteSync(recursive: true));
    // High enough to show all cards of the Space at once.
    final app = WholeApp(tester, directory, withSpace: true)..height = 6000;
    List<int> asked() => [
      for (final request in app.requests)
        if (request.target == 'households_get_pairwise_settlement_balances_v2')
          request.sentAt,
    ];

    await app.run(() async {
      await app.open();
      await app.pass(const Duration(seconds: 9));
      await app.close();

      app.forget();
      await app.open();
      await app.pass(const Duration(seconds: 9));
      expect(asked(), hasLength(1));

      await app.comeBack();
      await app.pass(const Duration(seconds: 6));
      expect(asked(), [lessThan(200)]);

      // Someone saves an entry in the Space.
      app.server.addEntry(appSpaceId);
      await app.comeBack();
      await app.pass(const Duration(seconds: 6));
      expect(asked(), [lessThan(200), greaterThanOrEqualTo(200)]);
      await app.close();
    });
  });
}
