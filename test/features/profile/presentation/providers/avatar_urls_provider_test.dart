import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/utils/household_ui_utils.dart';
import 'package:moneko/features/profile/presentation/providers/avatar_urls_provider.dart';
import 'package:moneko/features/profile/presentation/providers/user_profile_provider.dart';
import 'package:moneko/shared/widgets/moneko_avatar.dart';
import 'package:moneko/shared/widgets/user_avatar.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../helpers/counting_backend.dart';

const _me = '11111111-1111-4111-8111-111111111111';
const _ana = '22222222-2222-4222-8222-222222222222';
const _ben = '33333333-3333-4333-8333-333333333333';
const _cem = '44444444-4444-4444-8444-444444444444';
const _spaceId = '55555555-5555-4555-8555-555555555555';

String _url(String name) => 'https://example.test/$name.jpg';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: _me, email: 'me@example.com');

  void become(String uid) => state = AppUser(uid: uid, email: 'x@example.com');
}

void main() {
  late CountingBackend backend;
  late ProviderContainer container;
  late StreamController<bool> online;
  late int profileReads;
  late Map<String, String?> stored;
  late Set<String> hidden;

  /// The people a request asked for.
  Set<String> askedFor(http.Request request) => {
    for (final id in stored.keys)
      if ((request.url.queryParameters['id'] ?? '').contains(id)) id,
  };

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    online = StreamController<bool>.broadcast();
    addTearDown(online.close);
    profileReads = 0;
    hidden = {};
    stored = {
      _me: _url('me'),
      _ana: _url('ana'),
      _ben: _url('ben'),
      _cem: null,
    };
    backend = CountingBackend((request) {
      if (request.url.pathSegments.last == 'users') {
        return [
          for (final id in askedFor(request))
            if (!hidden.contains(id)) {'id': id, 'avatar_url': stored[id]},
        ];
      }
      if (request.url.pathSegments.last == 'get_household_home_members_v1') {
        return [
          for (final id in [_me, _ana, _ben])
            {
              'id': 'member-$id',
              'household_id': _spaceId,
              'user_id': id,
              'role': 'member',
              'joined_at': '2026-01-01T00:00:00Z',
              'created_at': '2026-01-01T00:00:00Z',
              'updated_at': '2026-01-01T00:00:00Z',
              'users': {'id': id, 'avatar_url': stored[id]},
            },
        ];
      }
      return null;
    });
    container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_Auth.new),
        supabaseClientProvider.overrideWithValue(backend.client),
        networkReachabilityProvider.overrideWith((ref) => online.stream),
        for (final viewer in [_me, _cem])
          userProfileProvider(viewer).overrideWith((ref) async {
            profileReads++;
            return UserProfile(fullName: 'Me', avatarUrl: stored[viewer]);
          }),
      ],
    );
    addTearDown(container.dispose);
  });

  Future<void> show(WidgetTester tester, List<Widget> avatars) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: SingleChildScrollView(child: Column(children: avatars)),
        ),
      ),
    );
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
  }

  List<String> shown(WidgetTester tester) => [
    for (final image in tester.widgetList<CachedNetworkImage>(
      find.byType(CachedNetworkImage),
    ))
      image.imageUrl,
  ];

  testWidgets('a redrawn page asks nothing again', (tester) async {
    for (var draw = 0; draw < 10; draw++) {
      await show(tester, [
        MonekoAvatar.supabaseUser(size: 44, userId: _me),
        for (var row = 0; row < 12; row++)
          UserAvatar(name: 'Row $row', userId: [_ana, _ben, _cem][row % 3]),
      ]);
    }

    // The own picture came with the own profile, the three others together.
    expect(profileReads, 1);
    expect(backend.requests, hasLength(1));
    expect(askedFor(backend.requests.single), {_ana, _ben, _cem});
    expect(shown(tester).toSet(), {_url('me'), _url('ana'), _url('ben')});
    // Someone without a picture keeps their initials.
    expect(find.text('R2'), findsWidgets);
  });

  testWidgets('another page asks only for people not seen before', (
    tester,
  ) async {
    await show(tester, [const UserAvatar(name: 'Ana', userId: _ana)]);
    await show(tester, [
      const UserAvatar(name: 'Ana', userId: _ana, size: 24),
      MonekoAvatar.supabaseUser(size: 24, userId: _ben),
    ]);

    expect(backend.requests.map(askedFor), [
      {_ana},
      {_ben},
    ]);
    expect(shown(tester), [_url('ana'), _url('ben')]);
  });

  testWidgets('the members of a Space bring their pictures along', (
    tester,
  ) async {
    container.listen(householdMembersProvider(_spaceId), (_, __) {});
    await tester.pump();
    await tester.pump();
    final members = container.read(householdMembersProvider(_spaceId)).value!;
    await show(tester, [
      for (final member in members) ...[
        UserAvatar(name: 'Name', userId: member.userId),
        MemberAvatar(
          role: member.role,
          userId: member.userId,
          avatarUrl: member.avatarUrl,
        ),
      ],
    ]);

    expect(backend.to('users'), isEmpty);
    expect(shown(tester).toSet(), {_url('me'), _url('ana'), _url('ben')});
  });

  test('a stored member keeps the picture for the next start', () {
    final member = HouseholdMember.fromJson({
      'id': 'm',
      'household_id': _spaceId,
      'user_id': _ana,
      'role': 'member',
      'joined_at': '2026-01-01T00:00:00Z',
      'created_at': '2026-01-01T00:00:00Z',
      'updated_at': '2026-01-01T00:00:00Z',
      'users': {'id': _ana, 'avatar_url': _url('ana')},
    });
    expect(HouseholdMember.fromJson(member.toJson()).avatarUrl, _url('ana'));
  });

  testWidgets('opened again, everyone shown is asked for once and keeps the '
      'picture until the answer', (tester) async {
    final page = [
      MonekoAvatar.supabaseUser(size: 44, userId: _me),
      const UserAvatar(name: 'Ana', userId: _ana),
      UserAvatar(name: 'Ben', userId: _ben, avatarUrl: _url('ben')),
    ];
    await show(tester, page);
    // Ben's picture came along with the page.
    expect(backend.requests.map(askedFor), [
      {_ana},
    ]);

    stored[_me] = _url('me-2');
    stored[_ana] = _url('ana-2');
    stored[_ben] = _url('ben-2');
    final answer = Completer<void>();
    final reply = backend.reply!;
    backend.reply = (request) async {
      await answer.future;
      return reply(request);
    };
    container.read(avatarUrlsProvider.notifier).askAgain();
    await tester.pump();
    await tester.pump();
    expect(shown(tester).skip(1), [_url('ana'), _url('ben')]);

    answer.complete();
    await tester.pump();
    await tester.pump();
    expect(shown(tester), [_url('me-2'), _url('ana-2'), _url('ben-2')]);
    expect(profileReads, 2);
    expect(backend.requests.map(askedFor), [
      {_ana},
      {_ana, _ben},
    ]);
  });

  testWidgets('a new own picture shows everywhere without a request', (
    tester,
  ) async {
    await show(tester, [
      MonekoAvatar.supabaseUser(size: 44, userId: _me),
      UserAvatar(name: 'Me', userId: _me, avatarUrl: _url('me')),
      MemberAvatar(
        role: HouseholdRole.owner,
        userId: _me,
        avatarUrl: _url('me'),
      ),
    ]);
    container.read(avatarUrlsProvider.notifier).remember({_me: _url('new')});
    await tester.pump();

    expect(shown(tester), [_url('new'), _url('new')]);
    expect(
      tester.widget<CircleAvatar>(find.byType(CircleAvatar)).backgroundImage,
      CachedNetworkImageProvider(_url('new')),
    );
    expect(backend.requests, isEmpty);
    expect(profileReads, 1);
  });

  testWidgets('a failed read is not "has none": asked again when shown next, '
      'and not by a redraw', (tester) async {
    final reply = backend.reply!;
    backend.reply = (_) => throw http.ClientException('offline');
    await show(tester, [const UserAvatar(name: 'Ana', userId: _ana)]);
    // The client library itself repeats a read without a connection for a few
    // seconds.
    await tester.pump(const Duration(seconds: 10));
    final failed = backend.requests.length;
    for (var draw = 0; draw < 5; draw++) {
      await show(tester, [const UserAvatar(name: 'Ana', userId: _ana)]);
    }
    expect(find.text('A'), findsOneWidget);
    expect(backend.requests, hasLength(failed));

    backend.reply = reply;
    await show(tester, const []);
    await show(tester, [const UserAvatar(name: 'Ana', userId: _ana)]);
    expect(shown(tester), [_url('ana')]);
  });

  testWidgets('started offline, the pictures come with the connection', (
    tester,
  ) async {
    final reply = backend.reply!;
    backend.reply = (_) => throw http.ClientException('offline');
    await show(tester, [const UserAvatar(name: 'Ana', userId: _ana)]);
    online.add(false);
    await tester.pump(const Duration(seconds: 10));
    expect(shown(tester), isEmpty);

    backend
      ..reply = reply
      ..requests.clear();
    online.add(true);
    for (var frame = 0; frame < 4; frame++) {
      await tester.pump(Duration.zero);
    }
    expect(shown(tester), [_url('ana')]);
    expect(backend.requests, hasLength(1));

    // A connection that never went away asks nothing.
    online.add(true);
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    expect(backend.requests, hasLength(1));
  });

  testWidgets('an answer from before the app was opened again does not count '
      'as new', (tester) async {
    final before = Completer<void>();
    final reply = backend.reply!;
    final old = stored[_ana];
    backend.reply = (request) async {
      await before.future;
      return [
        {'id': _ana, 'avatar_url': old},
      ];
    };
    await show(tester, [const UserAvatar(name: 'Ana', userId: _ana)]);

    stored[_ana] = _url('ana-2');
    backend.reply = reply;
    container.read(avatarUrlsProvider.notifier).askAgain();
    before.complete();
    for (var frame = 0; frame < 4; frame++) {
      await tester.pump(Duration.zero);
    }

    expect(shown(tester), [_url('ana-2')]);
    expect(backend.requests, hasLength(2));
  });

  testWidgets('another account starts with nothing, and a late answer of the '
      'account before is dropped', (tester) async {
    const page = [
      UserAvatar(name: 'Ana', userId: _ana),
      UserAvatar(name: 'Ben', userId: _ben),
    ];
    await show(tester, [page.first]);
    expect(shown(tester), [_url('ana')]);

    final answer = Completer<void>();
    final reply = backend.reply!;
    backend.reply = (request) async {
      await answer.future;
      return reply(request);
    };
    await show(tester, page);
    expect(askedFor(backend.requests.last), {_ben});

    // The next account may not see either of them.
    hidden = {_ana, _ben};
    backend.reply = (request) => reply(request);
    (container.read(authProvider.notifier) as _Auth).become(_cem);
    await tester.pump();
    await tester.pump();
    answer.complete();
    await tester.pump();
    await tester.pump();

    expect(shown(tester), isEmpty);
    expect(askedFor(backend.requests.last), {_ana, _ben});
    expect(
      container.read(avatarUrlsProvider).urls.values.whereType<String>(),
      isEmpty,
    );
  });

  testWidgets('ids the server does not know are never asked for', (
    tester,
  ) async {
    await show(tester, const [
      UserAvatar(name: 'Preview', userId: 'preview-user'),
      UserAvatar(name: 'Nobody', userId: ''),
      UserAvatar(name: 'Ana', userId: _ana),
    ]);
    expect(backend.requests.map(askedFor), [
      {_ana},
    ]);
    expect(
      backend.requests.single.url.queryParameters['id'],
      isNot(contains('preview')),
    );
  });
}
