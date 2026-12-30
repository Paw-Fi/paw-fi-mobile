import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/features/app_lock/data/app_lock_repository.dart';
import 'package:moneko/features/app_lock/domain/app_lock_passcode_hasher.dart';
import 'package:moneko/features/app_lock/presentation/app_lock_controller.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/data/repositories/ai_input_capture_repository.dart';
import 'package:moneko/features/home/presentation/providers/ai_input_capture_provider.dart';
import 'package:moneko/features/home/presentation/providers/expense_activity_provider.dart';
import 'package:moneko/features/home/presentation/models/user_contact.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/home/presentation/widgets/ai_document_currency_sheet.dart';
import 'package:moneko/features/home/presentation/widgets/home_ai_fab.dart';
import 'package:moneko/features/home/presentation/widgets/pending_ai_input_rows.dart';
import 'package:moneko/features/home/presentation/widgets/ai_input_target.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/privacy/data/ai_processing_consent_repository.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../helpers/fake_ai_consent.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'owner@example.com');
}

class _Store implements AppLockKeyValueStore {
  @override
  Future<void> delete(String key) async {}
  @override
  Future<String?> read(String key) async => null;
  @override
  Future<void> write(String key, String value) async {}
}

class _Biometrics implements AppLockBiometricService {
  @override
  Future<bool> authenticate() async => false;
  @override
  Future<AppLockBiometricAvailability> getAvailability() async =>
      const AppLockBiometricAvailability.unavailable();
}

class _PausedDrainer extends MobileOutboxDrainer {
  _PausedDrainer()
    : super(() async => throw StateError('network disabled in fixture'));
  @override
  Future<int> drain({int maxMutations = 20}) async => 0;
}

Map<String, Object?> _row(Object? currency, String description, num amount) => {
  'type': 'expense',
  'amount': amount,
  'category': 'food',
  'currency': currency,
  'currencySymbol': currency,
  'date': '2026-12-21',
  'description': description,
  'needsReview': currency != 'EUR',
};

Map<String, Object?> _reply(List<Map<String, Object?>> items) => {
  'success': true,
  'data': {'items': items},
};

/// What builds before the review stored: a guessed USD looks like a choice.
const _olderBody = <String, Object?>{
  'userId': 'owner',
  'currency': 'USD',
  'captureContext': {'version': 1, 'date': '2026-12-20', 'currency': 'USD'},
};

/// One app on one device: its stored captures survive [restart].
class _App {
  _App(this.tester);

  final WidgetTester tester;
  final root = Directory.systemTemp.createTempSync('moneko-ai-currency-');
  final requests = <Map<String, dynamic>>[];
  late http.Response Function(Map<String, dynamic> body) respond;
  late SharedPreferences preferences;
  late MonekoDatabase database;
  late AiInputCaptureRepository repository;
  late ProviderContainer container;
  late BuildContext context;
  late WidgetRef ref;
  late Future<void> processing;

  /// The loaded profile; null while it is not.
  UserContact? contact;

  Future<void> start({String? chosen, bool isChosen = true}) async {
    preferences = await SharedPreferences.getInstance();
    database = MonekoDatabase.fromExistingDatabaseForTesting(
      sqlite.sqlite3.open('${root.path}/capture.sqlite'),
    );
    repository = AiInputCaptureRepository(
      database,
      directory: () async => root,
    );
    container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_Auth.new),
        sharedPreferencesProvider.overrideWithValue(preferences),
        aiProcessingConsentRepositoryProvider.overrideWithValue(
          FakeAiConsent(true),
        ),
        appUserContactProvider.overrideWithValue(contact),
        localDatabaseProvider.overrideWith((ref) async => database),
        aiInputCaptureRepositoryProvider.overrideWith(
          (ref) async => repository,
        ),
        networkReachabilityProvider.overrideWith((ref) => Stream.value(true)),
        mobileOutboxDrainerProvider.overrideWith((ref) => _PausedDrainer()),
        appLockControllerProvider.overrideWith(
          (ref) => AppLockController(
            userId: 'owner',
            repository: AppLockRepository(store: _Store()),
            hasher: AppLockPasscodeHasher(),
            biometricService: _Biometrics(),
            isEnabledFlagSet: false,
            setEnabledFlag: (_) async {},
          ),
        ),
      ],
    );
    choose(chosen, isChosen: isChosen);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Consumer(
            builder: (context, ref, _) {
              this.context = context;
              this.ref = ref;
              return const Scaffold(body: SizedBox());
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await container.read(networkReachabilityProvider.future);
  }

  /// The app's own fallback when nothing was chosen is a USD that
  /// `hasExplicitCurrency` does not back.
  void choose(String? currency, {bool isChosen = true}) => container
      .read(homeFilterProvider.notifier)
      .setAccountDefaults(
        HomeFilterState(
          selectedCurrency: currency ?? 'USD',
          hasExplicitCurrency: currency != null && isChosen,
        ),
      );

  Future<void> stop() async {
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      container.dispose();
      await database.close();
    });
  }

  Future<void> restart({String? chosen}) async {
    await stop();
    await start(chosen: chosen);
  }

  Future<http.Response> answer(http.Request request) async {
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    requests.add(body);
    return respond(body);
  }

  /// Runs [action] on the real event loop; its requests reach [respond].
  Future<void> run(Future<void> Function() action) async {
    await tester.runAsync(
      () => http.runWithClient(
        action,
        () => MockClient(answer),
      ),
    );
    await tester.pump(const Duration(seconds: 2));
  }

  /// Shares a file into the app, which starts without a prompt.
  Future<void> share(String name, String contentType) async {
    final file = File('${root.path}/$name')..writeAsStringSync('abc');
    await run(
      () => handleSharedAiInputFiles(
        context,
        ref,
        files: [
          AiSharedInputFile(path: file.path, name: name, mimeType: contentType),
        ],
      ),
    );
  }

  /// A document kept from an earlier run of the app.
  Future<AiInputCapture> keep(
    Map<String, Object?> body, {
    Map<String, Object?> target = const {'accountType': 'personal'},
    Map<String, Object?>? analyzed,
  }) async => (await tester.runAsync(() async {
    final capture = await repository.capture(
      userId: 'owner',
      body: {
        ...body,
        'attachments': [
          {
            'filename': 'a.pdf',
            'contentType': 'application/pdf',
            'data': 'YWJj',
          },
        ],
      },
      target: target,
      capturedAt: DateTime.utc(2026, 12, 20, 10),
    );
    if (analyzed == null) return capture;
    return repository.checkpoint(capture, {
      'readyResponse': analyzed,
      'destinationKeys': ['default'],
      'completedDestinations': <String>[],
    });
  }))!;

  Future<void> resumeInBackground() =>
      run(() => resumePendingAiInputs(context, ref, backgroundOnly: true));

  /// Opens the waiting document as its row does, until [shown] appears.
  Future<void> open(Finder shown) async {
    final id = (await repository.pending('owner')).single.id;
    await run(() async {
      processing = resumePendingAiInputs(context, ref, captureId: id);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await until(shown);
  }

  Future<void> until(Finder shown) async {
    for (var turn = 0; turn < 40 && shown.evaluate().isEmpty; turn++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pump(const Duration(milliseconds: 400));
    expect(shown, findsOneWidget);
  }

  Finder rowOf(String label) =>
      find.ancestor(of: find.text(label), matching: find.byType(Row)).first;

  /// What the picker of [label] shows.
  String shownCurrency(String label) => tester
      .widget<Text>(
        find.descendant(
          of: find.descendant(
            of: rowOf(label),
            matching: find.byType(OutlinedButton),
          ),
          matching: find.byType(Text),
        ),
      )
      .data!;

  Future<void> pickCurrency(String code) async {
    final option = find.widgetWithText(ListTile, _option(code));
    await tester.scrollUntilVisible(
      option,
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(option);
    await tester.pumpAndSettle();
  }

  Future<void> chooseFor(String label, String code) async {
    await tester.tap(
      find.descendant(of: rowOf(label), matching: find.byType(OutlinedButton)),
    );
    await tester.pumpAndSettle();
    await pickCurrency(code);
  }

  bool get canContinue =>
      tester
          .widget<PrimaryAdaptiveButton>(find.byType(PrimaryAdaptiveButton))
          .onPressed !=
      null;

  Future<void> finish() async {
    await tester.pump(const Duration(milliseconds: 400));
    await tester.runAsync(() => processing);
    await tester.pump(const Duration(seconds: 2));
  }

  /// The bodies an offline replay sends.
  Future<List<Map>> queued() async => [
    for (final row in await database.getOutboxMutations())
      if (row.entityType == 'transaction')
        (jsonDecode(row.payloadJson) as Map)['requestBody'] as Map,
  ];

  Future<Map<String?, (String, String?)>> saved() async => {
    for (final entry in await database.getRecentTransactions(
      userId: 'owner',
      householdId: null,
    ))
      entry.rawText: (entry.currency ?? '', entry.walletId),
  };

  /// What the list of waiting inputs shows. Read on the real event loop, where
  /// its providers were created.
  Future<ExpenseActivityStatus> status() async =>
      (await tester.runAsync(() async {
        final inputs = container.listen(
          pendingAiInputsActivityProvider,
          (_, _) {},
        );
        for (var turn = 0; turn < 40 && inputs.read().isEmpty; turn++) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        final status = inputs.read().single.activity.status;
        inputs.close();
        return status;
      }))!;
}

String _option(String code) => switch (code) {
  'EUR' => 'EUR  €',
  'SGD' => r'SGD  S$',
  'GBP' => 'GBP  £',
  'THB' => 'THB  ฿',
  _ => throw ArgumentError(code),
};

void main() {
  late _App app;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    dotenv.testLoad(fileInput: 'SUPABASE_URL=http://localhost');
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'anon',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
        autoRefreshToken: false,
      ),
      httpClient: MockClient(
        (request) => request.url.path.endsWith('/analyze-expense')
            ? app.answer(request)
            : Future.value(http.Response('[]', 200)),
      ),
    );
    String part(Map<String, Object?> json) =>
        base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
    final expiry = DateTime.utc(2100).millisecondsSinceEpoch ~/ 1000;
    await Supabase.instance.client.auth.setInitialSession(
      jsonEncode({
        'access_token':
            '${part({'alg': 'HS256'})}.${part({'sub': 'owner', 'exp': expiry})}.c2ln',
        'token_type': 'bearer',
        'expires_in': 3600,
        'expires_at': expiry,
        'refresh_token': 'refresh',
        'user': {
          'id': 'owner',
          'aud': 'authenticated',
          'created_at': '2026-01-01T00:00:00Z',
          'app_metadata': <String, Object?>{},
          'user_metadata': <String, Object?>{},
        },
      }),
    );
  });

  Future<_App> launch(WidgetTester tester, {String? chosen}) async {
    SharedPreferences.setMockInitialValues({});
    app = _App(tester);
    await app.start(chosen: chosen);
    addTearDown(() => app.root.deleteSync(recursive: true));
    return app;
  }

  http.Response complete(Map<String, Object?> reply) => http.Response.bytes(
    utf8.encode('event: complete\ndata: ${jsonEncode(reply)}\n\n'),
    200,
    headers: {'content-type': 'text/event-stream; charset=utf-8'},
  );

  /// Only documents are streamed.
  http.Response plain(Map<String, Object?> reply) => http.Response.bytes(
    utf8.encode(jsonEncode(reply)),
    200,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  final sheet = find.byType(AiDocumentCurrencySheet);

  Map<String, Object?> entry(String currency, {bool isGuess = false}) => {
    'type': 'expense',
    'amount': 12,
    'category': 'food',
    'currency': currency,
    if (isGuess) 'currencyIsFallback': true,
    'date': '2026-12-21',
    'description': 'タクシー',
    'destination': {
      'householdId': null,
      'isPortfolio': false,
      'accountId': null,
      'accountCurrency': null,
      'spaceLabel': 'Personal',
    },
  };
  Map<String, Object?> verified(Map<String, Object?> item) => {
    'success': true,
    'data': {
      'interactiveVersion': 1,
      'requireCorrection': false,
      'preferredTimezone': 'Asia/Tokyo',
      'items': [item],
    },
  };

  for (final (picked, preferred, isLoaded, sent) in [
    (null, null, false, null),
    (null, null, true, null),
    (null, 'EUR', true, 'EUR'),
    ('GBP', 'EUR', true, 'GBP'),
    ('USD', null, true, 'USD'),
  ]) {
    testWidgets('a photo is read in the currency its user chose (picked: '
        '$picked, preferred: $preferred, profile loaded: $isLoaded)', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      app = _App(tester)
        ..contact = isLoaded
            ? UserContact(
                id: 'contact',
                verified: true,
                preferredCurrency: preferred,
              )
            : null;
      await app.start(chosen: picked);
      addTearDown(() => app.root.deleteSync(recursive: true));
      // The photo is kept with its queued save.
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      final messenger = tester.binding.defaultBinaryMessenger
        ..setMockMethodCallHandler(paths, (_) async => app.root.path);
      addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
      app.respond = (_) => plain(
        verified(entry(sent ?? 'USD', isGuess: sent == null)),
      );
      await app.share('receipt.jpg', 'image/jpeg');

      final request = app.requests.single;
      expect(request.containsKey('reviewMissingCurrency'), isFalse);
      for (final fields in [request, request['captureContext'] as Map]) {
        expect(fields.containsKey('currency'), sent != null);
        expect(fields['currency'], sent);
      }
      final body = (await app.queued()).single;
      expect(body['currency'], sent ?? 'USD');
      expect(body['currencyIsFallback'], sent == null ? isTrue : isNull);
      await app.stop();
    });
  }

  // Home shows its own guessed USD throughout.
  for (final (isDocument, spaceCurrency, preferred, sent) in [
    (false, 'SGD', 'EUR', 'SGD'),
    (true, 'SGD', 'EUR', 'SGD'),
    (false, null, 'EUR', 'EUR'),
    (false, null, null, null),
    (true, null, null, null),
  ]) {
    testWidgets('${isDocument ? 'a document' : 'speech'} for a Space picked in '
        'the drawer is read in its currency ($spaceCurrency, preferred: '
        '$preferred)', (tester) async {
      SharedPreferences.setMockInitialValues({});
      app = _App(tester)
        ..contact = UserContact(
          id: 'contact',
          verified: true,
          preferredCurrency: preferred,
        );
      await app.start();
      addTearDown(() => app.root.deleteSync(recursive: true));
      app.respond = (_) => isDocument
          ? complete(_reply([_row('USD', 'Diner', 5)]))
          : http.Response('{"success":false}', 503);
      final target = AiInputTarget(
        accountType: ActiveWalletType.portfolio,
        householdId: '11111111-1111-4111-8111-111111111111',
        isPortfolio: true,
        accountId: null,
        accountCurrency: null,
        defaultCurrency: spaceCurrency,
        isSpaceLocked: true,
      );
      final bytes = Uint8List.fromList([1, 2, 3]);
      await app.run(
        () => isDocument
            ? handleAiDocumentInput(
                app.context,
                app.ref,
                bytes: bytes,
                filename: 'statement.pdf',
                inputTarget: target,
              )
            : handleAiAudioBytes(
                app.context,
                app.ref,
                audioBytes: bytes,
                contentType: 'audio/m4a',
                inputTarget: target,
              ),
      );

      final request = app.requests.first;
      expect(request['householdId'], target.householdId);
      for (final fields in [request, request['captureContext'] as Map]) {
        expect(fields.containsKey('currency'), sent != null);
        expect(fields['currency'], sent);
      }
      await app.stop();
    });
  }

  for (final isGuess in [true, false]) {
    testWidgets('an analyzed entry keeps whether its currency was a guess '
        'across a restart (guess: $isGuess)', (tester) async {
      final app = await launch(tester);
      await tester.runAsync(() async {
        final capture = await app.repository.capture(
          userId: 'owner',
          body: {'userId': 'owner', 'text': 'タクシー 12'},
          target: {'accountType': 'personal'},
        );
        await app.repository.checkpoint(capture, {
          'readyResponse': verified(entry('USD', isGuess: isGuess)),
          'destinationKeys': [
            jsonEncode([null, false, null, null]),
          ],
          'completedDestinations': <String>[],
        });
      });
      await app.restart();
      await app.resumeInBackground();

      expect(app.requests, isEmpty);
      final body = (await app.queued()).single;
      expect(body['currencyIsFallback'], isGuess ? isTrue : isNull);
      await app.stop();
    });
  }

  for (final chosen in [null, 'USD']) {
    testWidgets('text an older build had analyzed keeps no guess as a choice '
        '(chosen: $chosen)', (tester) async {
      final app = await launch(tester, chosen: chosen);
      await tester.runAsync(() async {
        final capture = await app.repository.capture(
          userId: 'owner',
          body: {..._olderBody, 'text': 'タクシー 12'},
          target: {'accountType': 'personal'},
        );
        await app.repository.checkpoint(capture, {
          'readyResponse': verified(entry('USD')),
          'destinationKeys': [
            jsonEncode([null, false, null, null]),
          ],
          'completedDestinations': <String>[],
        });
      });
      await app.resumeInBackground();

      expect(app.requests, isEmpty);
      final body = (await app.queued()).single;
      expect(body['currencyIsFallback'], chosen == null ? isTrue : isNull);
      await app.stop();
    });
  }

  // Builds before the mark stored a guessed USD like a choice.
  for (final (chosen, sent) in [
    (null, null),
    ('USD', 'USD'),
    ('EUR', 'USD'),
  ]) {
    testWidgets('typed text held by an older build is sent in $sent once its '
        'user has chosen $chosen', (tester) async {
      final app = await launch(tester, chosen: chosen);
      await tester.runAsync(
        () => app.repository.capture(
          userId: 'owner',
          body: {..._olderBody, 'text': 'タクシー 12'},
          target: {'accountType': 'personal'},
        ),
      );
      app.respond = (_) => plain(verified(entry('USD')));
      await app.resumeInBackground();

      final request = app.requests.single;
      expect(request.containsKey('reviewMissingCurrency'), isFalse);
      for (final fields in [request, request['captureContext'] as Map]) {
        expect(fields['currency'], sent);
      }
      expect(await app.saved(), {'タクシー': ('USD', null)});
      await app.stop();
    });
  }

  testWidgets('a document of a user without a currency is reviewed before '
      'anything is saved', (tester) async {
    final app = await launch(tester);
    app.respond = (_) => complete(
      _reply([
        _row('', 'Käsekuchen', 1234.5),
        _row('EUR', 'Bäckerei', 5),
        _row(r'$', 'タクシー', 12),
        _row('XYZ', 'مخبز', 7),
        _row('', 'Чай', 3),
      ]),
    );
    await app.share('statement.pdf', 'application/pdf');

    final request = app.requests.single;
    expect(request['reviewMissingCurrency'], isTrue);
    expect(request.containsKey('currency'), isFalse);
    expect((request['captureContext'] as Map).containsKey('currency'), isFalse);
    expect(await app.saved(), isEmpty);
    expect(await app.status(), ExpenseActivityStatus.review);

    // Background work never saves, drops or analyzes it again.
    await app.restart();
    await app.resumeInBackground();
    expect(await app.saved(), isEmpty);
    expect(await app.status(), ExpenseActivityStatus.review);

    await app.open(sheet);
    expect(find.text('Bäckerei'), findsNothing);
    expect(find.textContaining('1,234.50'), findsOneWidget);
    expect(find.textContaining(r'$ 12'), findsOneWidget);
    expect(find.textContaining('XYZ 7'), findsOneWidget);
    expect(find.textContaining('Dec 21'), findsNWidgets(4));
    for (final label in ['Käsekuchen', 'タクシー', 'مخبز', 'Чай']) {
      expect(app.shownCurrency(label), 'Select Currency');
    }
    expect(app.canContinue, isFalse);

    await app.chooseFor('タクシー', 'SGD');
    expect(app.shownCurrency('Käsekuchen'), 'SGD');
    expect(app.shownCurrency('Чай'), 'SGD');
    expect(app.shownCurrency('مخبز'), 'Select Currency');
    expect(app.canContinue, isFalse);
    await app.chooseFor('Чай', 'THB');
    await app.chooseFor('مخبز', 'GBP');
    expect(app.shownCurrency('Käsekuchen'), 'SGD');
    expect(app.shownCurrency('Чай'), 'THB');
    expect(app.canContinue, isTrue);
    await tester.tap(find.byType(PrimaryAdaptiveButton));
    await app.finish();

    expect(await app.saved(), {
      'Käsekuchen': ('SGD', null),
      'Bäckerei': ('EUR', null),
      'タクシー': ('SGD', null),
      'مخبز': ('GBP', null),
      'Чай': ('THB', null),
    });
    expect(app.requests, hasLength(1));
    expect(await app.repository.pending('owner'), isEmpty);
    await app.stop();
  });

  for (final (name, type) in [
    ('statement.csv', 'text/csv'),
    (
      'statement.xlsx',
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    ),
    ('statement.xls', 'application/vnd.ms-excel'),
  ]) {
    testWidgets('$name names no currency its user never chose', (tester) async {
      final app = await launch(tester);
      // The document names USD itself: nothing to review.
      app.respond = (_) => complete(_reply([_row('USD', 'Diner', 5)]));
      await app.share(name, type);
      expect(app.requests.single['reviewMissingCurrency'], isTrue);
      expect(app.requests.single.containsKey('currency'), isFalse);
      expect(await app.saved(), {'Diner': ('USD', null)});
      await app.stop();
    });
  }

  testWidgets('a chosen currency is sent with a document as before', (
    tester,
  ) async {
    final app = await launch(tester, chosen: 'USD');
    app.respond = (_) => complete(_reply([_row('USD', 'Diner', 5)]));
    await app.share('statement.pdf', 'application/pdf');
    final request = app.requests.single;
    expect(request['currency'], 'USD');
    expect((request['captureContext'] as Map)['currency'], 'USD');
    expect(request['reviewMissingCurrency'], isFalse);
    expect(await app.saved(), {'Diner': ('USD', null)});
    await app.stop();
  });

  testWidgets('a wallet is used only for the rows in its currency', (
    tester,
  ) async {
    final app = await launch(tester);
    await app.keep(
      {'userId': 'owner', 'reviewMissingCurrency': true},
      target: {
        'accountType': 'personal',
        'accountId': 'eur-wallet',
        'accountCurrency': 'EUR',
      },
      analyzed: _reply([_row('', 'Pâtisserie', 5), _row(r'$', 'Taxi', 7)]),
    );
    await app.open(sheet);
    await app.chooseFor('Pâtisserie', 'EUR');
    await app.chooseFor('Taxi', 'SGD');
    await tester.tap(find.byType(PrimaryAdaptiveButton));
    await app.finish();
    expect(await app.saved(), {
      'Pâtisserie': ('EUR', 'eur-wallet'),
      'Taxi': ('SGD', null),
    });
    await app.stop();
  });

  testWidgets('closing the review keeps the document, cancel removes it', (
    tester,
  ) async {
    final app = await launch(tester);
    await app.keep({
      'userId': 'owner',
      'reviewMissingCurrency': true,
    }, analyzed: _reply([_row('', 'Чай', 3)]));
    await app.open(sheet);
    Navigator.of(tester.element(sheet)).pop();
    await app.finish();
    expect(await app.status(), ExpenseActivityStatus.review);
    expect(await app.saved(), isEmpty);

    await app.open(sheet);
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await app.finish();
    expect(await app.repository.pending('owner'), isEmpty);
    expect(await app.saved(), isEmpty);
    await app.stop();
  });

  group('a document held by an older build', () {
    testWidgets('is analyzed without its guessed currency', (tester) async {
      final app = await launch(tester);
      await app.keep(_olderBody);
      app.respond = (_) => complete(
        _reply([_row('USD', 'Diner', 5), _row('', 'Pâtisserie', 7)]),
      );
      await app.resumeInBackground();
      final request = app.requests.single;
      expect(request['reviewMissingCurrency'], isTrue);
      expect(request.containsKey('currency'), isFalse);
      expect(request['captureContext'], {'version': 1, 'date': '2026-12-20'});
      expect(await app.saved(), isEmpty);

      await app.open(sheet);
      // The document names USD itself on the first row.
      expect(find.text('Diner'), findsNothing);
      await app.chooseFor('Pâtisserie', 'EUR');
      await tester.tap(find.byType(PrimaryAdaptiveButton));
      await app.finish();
      expect(await app.saved(), {
        'Diner': ('USD', null),
        'Pâtisserie': ('EUR', null),
      });
      expect(app.requests, hasLength(1));
      await app.stop();
    });

    testWidgets('has its USD confirmed once its user chose another currency', (
      tester,
    ) async {
      final app = await launch(tester, chosen: 'EUR');
      await app.keep(_olderBody);
      app.respond = (_) => complete(
        _reply([_row('USD', 'Diner', 5), _row('EUR', 'Bäckerei', 7)]),
      );
      await app.resumeInBackground();
      // Without it the server would read the rows in the saved EUR.
      expect(app.requests.single['currency'], 'USD');
      expect(await app.saved(), isEmpty);
      await app.open(sheet);
      expect(find.text('Bäckerei'), findsNothing);
      expect(app.shownCurrency('Diner'), 'Select Currency');
      await app.chooseFor('Diner', 'GBP');
      await tester.tap(find.byType(PrimaryAdaptiveButton));
      await app.finish();
      expect(await app.saved(), {
        'Diner': ('GBP', null),
        'Bäckerei': ('EUR', null),
      });
      await app.stop();
    });

    for (final (currency, chosen) in [
      // The older request made the server fill in USD.
      ('USD', null),
      // Never a currency, whatever the user chose.
      (r'$', 'USD'),
      ('', 'USD'),
    ]) {
      testWidgets('that was already analyzed is reviewed before it is saved '
          '("$currency", chosen: $chosen)', (tester) async {
        final app = await launch(tester, chosen: chosen);
        app.respond = (_) => throw StateError('It must not be analyzed again.');
        await app.keep(
          _olderBody,
          analyzed: _reply([
            _row(currency, 'Bakkerij', 5),
            _row('EUR', 'Kiosk', 7),
          ]),
        );
        await app.resumeInBackground();
        expect(await app.saved(), isEmpty);
        expect(await app.status(), ExpenseActivityStatus.review);
        await app.open(sheet);
        await app.chooseFor('Bakkerij', 'GBP');
        await tester.tap(find.byType(PrimaryAdaptiveButton));
        await app.finish();
        expect(await app.saved(), {
          'Bakkerij': ('GBP', null),
          'Kiosk': ('EUR', null),
        });
        expect(app.requests, isEmpty);
        await app.stop();
      });
    }

    testWidgets('keeps a USD its user still has', (tester) async {
      final app = await launch(tester, chosen: 'USD');
      await app.keep(_olderBody);
      app.respond = (_) => complete(_reply([_row('USD', 'Diner', 5)]));
      await app.resumeInBackground();
      expect(app.requests.single['currency'], 'USD');
      expect(await app.saved(), {'Diner': ('USD', null)});
      await app.stop();
    });
  });

  testWidgets('a document refused for its currency is read again only in '
      'another one', (tester) async {
    final app = await launch(tester, chosen: 'EUR');
    app.respond = (body) => body['currency'] == 'EUR'
        ? http.Response(
            jsonEncode({
              'success': false,
              'code': 'CURRENCY_UNRESOLVED',
              'error': 'server text',
            }),
            422,
            headers: {'content-type': 'application/json'},
          )
        : complete(_reply([_row('SGD', 'Taxi', 7)]));
    await app.share('statement.pdf', 'application/pdf');
    expect(await app.status(), ExpenseActivityStatus.retry);
    await app.restart(chosen: 'EUR');
    await app.resumeInBackground();
    expect(app.requests, hasLength(1));

    final picker = find.widgetWithText(ListTile, 'AED  د.إ');
    final message = find.textContaining("doesn't match the one it was read in");
    await app.open(message);
    expect(find.text('Retry'), findsNothing);
    await tester.tap(find.text('Select Currency'));
    await app.until(picker);
    // The refused currency would only be refused again.
    expect(find.widgetWithText(ListTile, _option('EUR')), findsNothing);
    Navigator.of(tester.element(find.byType(ListTile).first)).pop();
    await tester.pumpAndSettle();
    await app.finish();
    expect(app.requests, hasLength(1));
    expect(await app.status(), ExpenseActivityStatus.retry);

    await app.open(message);
    await tester.tap(find.text('Select Currency'));
    await app.until(picker);
    await app.pickCurrency('SGD');
    await app.finish();
    expect(app.requests, hasLength(2));
    expect(app.requests.last['currency'], 'SGD');
    expect((app.requests.last['captureContext'] as Map)['currency'], 'SGD');
    expect(await app.saved(), {'Taxi': ('SGD', null)});
    expect(await app.repository.pending('owner'), isEmpty);
    await app.stop();
  });
}
