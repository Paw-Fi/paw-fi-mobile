import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/plaid/pages/plaid_sync_walkthrough_page.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  // plaid-exchange-public-token answers 409 when the linked accounts already
  // belong to a connection; functions_client raises it as FunctionException.
  test('a duplicate bank link keeps the connection to open', () {
    final reply = duplicateBankConnectionReply(
      const FunctionException(
        status: 409,
        details: {
          'error': 'These accounts are already connected.',
          'errorCode': 'duplicate_item_accounts',
          'existingConnectionId': 'connection-1',
          'duplicateConnectionIds': ['connection-1'],
        },
      ),
    );

    expect(reply?['existingConnectionId'], 'connection-1');
  });

  test('other link failures are not duplicates', () {
    expect(
      duplicateBankConnectionReply(
        const FunctionException(
          status: 500,
          details: {'errorCode': 'plaid_exchange_failed'},
        ),
      ),
      isNull,
    );
    expect(duplicateBankConnectionReply(StateError('offline')), isNull);
  });
}
