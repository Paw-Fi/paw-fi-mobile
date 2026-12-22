import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/constants/category_constants.dart';
import 'package:moneko/features/home/presentation/constants/custom_category_style_overrides.dart';
import 'package:moneko/features/home/presentation/state/user_categories_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'o@x.test');
}

/// A user's own categories ("car", "vacation") must never be shown as built-in
/// look-alikes, also while their list is still loading or cannot be read.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Completer<void>? gate;
  var status = 200;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'fixture',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
      ),
      httpClient: MockClient((request) async {
        await gate?.future;
        final path = request.url.path;
        final body = path.endsWith('/user_transaction_categories')
            ? [
                {
                  'name': 'Vacation',
                  'transaction_type': 'expense',
                  'color_argb': null,
                  'icon_key': null,
                },
              ]
            : <Object>[];
        return http.Response(
          jsonEncode(status == 200 ? body : {'message': 'down'}),
          status,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  late SharedPreferences preferences;
  late ProviderContainer container;

  Future<void> start(Map<String, Object> stored) async {
    SharedPreferences.setMockInitialValues(stored);
    preferences = await SharedPreferences.getInstance();
    gate = null;
    status = 200;
    setUserCustomCategoryNames(const ['previous-account-name']);
    container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_Auth.new),
        sharedPreferencesProvider.overrideWithValue(preferences),
      ],
    );
    addTearDown(() {
      container.dispose();
      setUserCustomCategoryNames(const <String>[]);
    });
  }

  final key = userCustomCategoryNamesPreferenceKey('owner');

  test('saved names apply before the list is read, and replace the previous '
      "account's names", () async {
    await start({
      key: ['car'],
    });
    gate = Completer<void>();
    final config = container.read(userCategoryConfigProvider.future);
    await Future<void>.delayed(Duration.zero);

    expect(getUserCustomCategoryNames(), {'car'});
    expect(canonicalizeCategoryKey('car'), 'car');

    gate!.complete();
    await config;
    expect(getUserCustomCategoryNames(), {'vacation'});
    expect(preferences.getStringList(key), ['vacation']);
    expect(canonicalizeCategoryKey('vacation'), 'vacation');
  });

  test('a list that cannot be read keeps the saved names', () async {
    await start({
      key: ['car'],
    });
    status = 503;
    await expectLater(
      container.read(userCategoryConfigProvider.future),
      throwsA(anything),
    );
    expect(getUserCustomCategoryNames(), {'car'});
  });
}
