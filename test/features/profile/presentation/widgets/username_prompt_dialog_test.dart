import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/profile/data/user_display_name_repository.dart';
import 'package:moneko/features/profile/presentation/providers/user_profile_provider.dart';
import 'package:moneko/features/profile/presentation/widgets/username_prompt_dialog.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeRepository implements UserDisplayNameRepository {
  final saved = <String>[];

  @override
  Future<String> save({required String userId, required String name}) async {
    saved.add(name.trim());
    return name.trim();
  }
}

Future<void> _pump(
  WidgetTester tester, {
  required SharedPreferences prefs,
  required UserProfile? profile,
  required _FakeRepository repository,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        userProfileProvider('u1').overrideWith((ref) async => profile),
        userDisplayNameRepositoryProvider.overrideWithValue(repository),
      ],
      child: MaterialApp(
        theme: ThemeData.light(useMaterial3: true),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Consumer(
          builder: (context, ref, _) => Scaffold(
            body: TextButton(
              onPressed: () => maybePromptForUsername(
                context: context,
                ref: ref,
                userId: 'u1',
              ),
              child: const Text('enter-main'),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('prompts a nameless existing account only once', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final repository = _FakeRepository();
    await _pump(
      tester,
      prefs: prefs,
      profile: UserProfile(fullName: null),
      repository: repository,
    );

    await tester.tap(find.text('enter-main'));
    await tester.pumpAndSettle();
    expect(find.text('What should we call you?'), findsOneWidget);
    expect(prefs.getBool(usernamePromptShownKey('u1')), isTrue);

    await tester.tap(find.text('Not Now'));
    await tester.pumpAndSettle();
    expect(find.text('What should we call you?'), findsNothing);

    await tester.tap(find.text('enter-main'));
    await tester.pumpAndSettle();
    expect(find.text('What should we call you?'), findsNothing);
    expect(repository.saved, isEmpty);
  });

  testWidgets('saving from the prompt stores the username and closes it', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final repository = _FakeRepository();
    await _pump(
      tester,
      prefs: prefs,
      profile: UserProfile(fullName: '  '),
      repository: repository,
    );

    await tester.tap(find.text('enter-main'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Иван');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(repository.saved, ['Иван']);
    expect(find.text('What should we call you?'), findsNothing);
  });

  testWidgets('accounts that already have a name are never prompted', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await _pump(
      tester,
      prefs: prefs,
      profile: UserProfile(fullName: 'Kai'),
      repository: _FakeRepository(),
    );

    await tester.tap(find.text('enter-main'));
    await tester.pumpAndSettle();
    expect(find.text('What should we call you?'), findsNothing);
    expect(prefs.getBool(usernamePromptShownKey('u1')), isTrue);
  });
}
