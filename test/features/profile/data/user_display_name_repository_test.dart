import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/profile/data/user_display_name_repository.dart';

import '../../../helpers/counting_backend.dart';
import '../../../helpers/session_json.dart';

void main() {
  group('validateUsername', () {
    test('accepts names in any script within the length bounds', () {
      for (final name in [
        'Al',
        'さくら',
        'Иван',
        'محمد',
        'ณัฐ',
        '김민준',
        'Zoë_88',
      ]) {
        expect(validateUsername(name), UsernameValidation.valid, reason: name);
      }
    });

    test('trims whitespace before checking the minimum length', () {
      expect(validateUsername(''), UsernameValidation.tooShort);
      expect(validateUsername('   '), UsernameValidation.tooShort);
      expect(validateUsername(' a '), UsernameValidation.tooShort);
      expect(validateUsername('猫'), UsernameValidation.tooShort);
    });

    test('rejects names longer than the maximum length', () {
      expect(
        validateUsername('a' * kUsernameMaxLength),
        UsernameValidation.valid,
      );
      expect(
        validateUsername('a' * (kUsernameMaxLength + 1)),
        UsernameValidation.tooLong,
      );
      expect(
        validateUsername('名' * (kUsernameMaxLength + 1)),
        UsernameValidation.tooLong,
      );
    });

    test('allows 50 visible characters, including long real-world names', () {
      expect(kUsernameMaxLength, 50);
      expect(
        validateUsername('María Fernanda de los Ángeles García Rodríguez'),
        UsernameValidation.valid,
      );
      expect(
        validateUsername('ศรีสุวรรณ' * 5),
        UsernameValidation.valid,
        reason: 'Thai vowel and tone marks count with their base letter',
      );
      expect(
        validateUsername('👨‍👩‍👧' * kUsernameMaxLength),
        UsernameValidation.valid,
        reason: 'a joined emoji counts as one character',
      );
      expect(
        validateUsername('👨‍👩‍👧' * (kUsernameMaxLength + 1)),
        UsernameValidation.tooLong,
      );
    });
  });

  group('profileNeedsUsername', () {
    test('requires a username only for existing profiles without a name', () {
      expect(profileNeedsUsername(hasProfile: true), isTrue);
      expect(profileNeedsUsername(hasProfile: true, fullName: '  '), isTrue);
      expect(profileNeedsUsername(hasProfile: true, fullName: 'Kai'), isFalse);
      expect(profileNeedsUsername(hasProfile: false), isFalse);
    });
  });

  test('a new name is saved with two writes', () async {
    final backend = CountingBackend(
      (request) => request.url.path == '/auth/v1/user'
          ? sessionJson('user', name: 'Mia')['user']
          : null,
    );
    addTearDown(backend.client.dispose);
    await backend.client.auth.recoverSession(jsonEncode(sessionJson('user')));

    final saved = await UserDisplayNameRepository(
      backend.client,
    ).save(userId: 'user', name: '  Mia ');

    expect(saved, 'Mia');
    expect(
      [
        for (final request in backend.requests)
          '${request.method} ${request.url.path}',
      ],
      ['PUT /auth/v1/user', 'PATCH /rest/v1/users'],
    );
    final [account, profile] = [
      for (final request in backend.requests) jsonDecode(request.body) as Map,
    ];
    expect(account['data'], {'full_name': 'Mia', 'name': 'Mia'});
    expect(profile['full_name'], 'Mia');
    expect(backend.requests.last.url.queryParameters['id'], 'eq.user');
  });
}
