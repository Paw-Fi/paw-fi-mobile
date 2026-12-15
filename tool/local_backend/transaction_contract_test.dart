import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test(
    'local Auth and production Mobile feed page through native EUR rows',
    () async {
      final env = Platform.environment;
      final api = Uri.parse(env['MONEKO_LOCAL_API'] ?? '');
      if (api.scheme != 'http' ||
          api.host != '127.0.0.1' ||
          !api.hasPort ||
          (api.path.isNotEmpty && api.path != '/') ||
          api.userInfo.isNotEmpty ||
          api.hasQuery ||
          api.hasFragment) {
        throw StateError('Run against the disposable Local Supabase fixture');
      }
      final client = SupabaseClient(
        api.origin,
        env['MONEKO_LOCAL_ANON_KEY']!,
        authOptions: const AuthClientOptions(autoRefreshToken: false),
      );
      addTearDown(client.dispose);
      final signedIn = await client.auth.signInWithPassword(
        email: env['MONEKO_LOCAL_EMAIL'],
        password: env['MONEKO_LOCAL_PASSWORD']!,
      );
      expect(signedIn.session, isNotNull);
      final query = TransactionsFeedQuery(
        userId: signedIn.user!.id,
        householdId: null,
        selectedCurrency: 'EUR',
        selectedCurrencies: const ['EUR'],
        selectedCategory: null,
        selectedType: 'all',
        searchQuery: '',
        startDate: DateTime(2026, 10, 4),
        endDate: DateTime(2026, 10, 4),
        pageSize: 1,
      );
      final service = SupabaseTransactionsFeedService(client);
      final first = await service.fetchPage(query);
      expect(first.hasMore, isTrue);
      expect(first.nextCursor, isNotNull);
      final second = await service.fetchPage(query, cursor: first.nextCursor);
      expect(second.hasMore, isFalse);
      expect(second.nextCursor, isNull);
      final rows = [first.items.single, second.items.single];
      expect(rows.map((row) => row.id).toSet(), hasLength(2));
      expect(rows.map((row) => row.amountCents), unorderedEquals([1234, 2025]));
      expect(rows.map((row) => row.currency), everyElement('EUR'));
      expect(rows.map((row) => row.walletId), everyElement(isNull));
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
