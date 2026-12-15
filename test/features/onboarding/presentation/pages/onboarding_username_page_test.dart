import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/auth/domain/app_user.dart';
import 'package:moneko/features/auth/presentation/states/auth.dart';
import 'package:moneko/features/onboarding/presentation/pages/onboarding_username_page.dart';
import 'package:moneko/features/profile/data/user_display_name_repository.dart';
import 'package:moneko/features/profile/presentation/providers/user_profile_provider.dart';
import 'package:moneko/l10n/app_localizations.dart';

class _TestAuth extends Auth {
  @override
  AppUser build() =>
      const AppUser(uid: 'u1', email: 'x7f2@privaterelay.appleid.com');
}

class _FakeRepository implements UserDisplayNameRepository {
  final saved = <String>[];
  Completer<void>? gate;
  Object? failure;

  @override
  Future<String> save({required String userId, required String name}) async {
    await gate?.future;
    if (failure != null) throw failure!;
    saved.add(name.trim());
    return name.trim();
  }
}

Future<void> _pump(
  WidgetTester tester, {
  required Future<UserProfile?> Function() profile,
  required _FakeRepository repository,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authProvider.overrideWith(_TestAuth.new),
        userProfileProvider('u1').overrideWith((ref) => profile()),
        userDisplayNameRepositoryProvider.overrideWithValue(repository),
      ],
      child: MaterialApp(
        theme: ThemeData.light(useMaterial3: true),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const OnboardingUsernameGate(child: Text('post-auth-flow')),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('accounts with a name go straight to the post-auth flow', (
    tester,
  ) async {
    final repository = _FakeRepository();
    await _pump(
      tester,
      profile: () async => UserProfile(fullName: 'Kai'),
      repository: repository,
    );

    expect(find.text('post-auth-flow'), findsOneWidget);
    expect(find.text('What should we call you?'), findsNothing);
  });

  testWidgets('an unreadable profile does not block onboarding', (
    tester,
  ) async {
    await _pump(
      tester,
      profile: () async => throw Exception('offline'),
      repository: _FakeRepository(),
    );

    expect(find.text('post-auth-flow'), findsOneWidget);
  });

  testWidgets('a nameless account must save a username before continuing', (
    tester,
  ) async {
    final repository = _FakeRepository();
    await _pump(
      tester,
      profile: () async => UserProfile(fullName: null),
      repository: repository,
    );

    expect(find.text('What should we call you?'), findsOneWidget);
    expect(find.text('post-auth-flow'), findsNothing);
    expect(find.textContaining('privaterelay'), findsNothing);
    expect(find.text('Nickname'), findsOneWidget);
    expect(find.textContaining('@'), findsNothing);

    await tester.enterText(find.byType(TextField), 'a');
    await tester.pump();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(
      find.text('Nickname must be at least 2 characters long'),
      findsOneWidget,
    );
    expect(repository.saved, isEmpty);

    await tester.enterText(find.byType(TextField), '  さくら ');
    await tester.pump();
    await tester.pump();

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(repository.saved, ['さくら']);
    expect(find.text('post-auth-flow'), findsOneWidget);
  });

  testWidgets('a failed save keeps the user on the username step', (
    tester,
  ) async {
    final repository = _FakeRepository()..failure = Exception('rejected');
    await _pump(
      tester,
      profile: () async => UserProfile(fullName: ''),
      repository: repository,
    );

    await tester.enterText(find.byType(TextField), 'Kai');
    await tester.pump();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(
      find.text("Couldn't save your nickname. Please try again."),
      findsOneWidget,
    );
    expect(find.text('post-auth-flow'), findsNothing);
  });

  testWidgets('the continue button shows a pending state while saving', (
    tester,
  ) async {
    final repository = _FakeRepository()..gate = Completer<void>();
    await _pump(
      tester,
      profile: () async => UserProfile(fullName: null),
      repository: repository,
    );

    await tester.enterText(find.byType(TextField), 'Kai');
    await tester.pump();
    await tester.tap(find.text('Continue'));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('post-auth-flow'), findsNothing);

    repository.gate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('post-auth-flow'), findsOneWidget);
  });
}
