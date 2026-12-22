import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/data/repositories/ai_input_capture_repository.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/providers/ai_input_capture_provider.dart';
import 'package:moneko/features/home/presentation/widgets/pending_ai_input_rows.dart';
import 'package:moneko/features/home/presentation/widgets/recent_transactions_card.dart';
import 'package:moneko/l10n/app_localizations.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'owner@example.com');
}

/// Support tickets: a held AI input showed nowhere in the lists, so users
/// entered the same expense again (one user six times). It must be visibly
/// pending where entries are listed, exactly once: an input whose
/// transactions exist is shown by those transactions, never also as waiting.
/// Everything here runs through the real capture, activity and reachability
/// providers on a real local database.
void main() {
  late Directory root;
  late MonekoDatabase database;
  late AiInputCaptureRepository repository;

  setUp(() {
    root = Directory.systemTemp.createTempSync('moneko-pending-rows-');
    database = MonekoDatabase.inMemory();
    repository = AiInputCaptureRepository(
      database,
      directory: () async => root,
    );
  });
  tearDown(() async {
    await database.close();
    root.deleteSync(recursive: true);
  });

  Future<void> hold(
    WidgetTester tester,
    String id,
    String text, {
    Map<String, dynamic> extra = const {},
  }) async {
    await tester.runAsync(
      () => database.enqueueAiInput(
        clientMutationId: 'mobile:$id',
        entityId: id,
        payload: {
          'captureVersion': 1,
          'userId': 'owner',
          'target': {'accountType': 'personal', 'spaceLabel': 'Personal'},
          'body': {'userId': 'owner', 'text': text},
          ...extra,
        },
      ),
    );
  }

  /// An analysed input whose transaction is written locally and queued.
  Future<ExpenseEntry> handOff(WidgetTester tester, String id) async {
    final entry = ExpenseEntry(
      id: 'optimistic_${id}_0',
      userId: 'owner',
      date: DateTime(2026, 12, 21),
      createdAt: DateTime(2026, 12, 21, 8),
      amountCents: 320,
      currency: 'EUR',
      type: 'expense',
      category: 'food',
      merchant: 'Café',
    );
    await tester.runAsync(() async {
      await database.enqueueAiInput(
        clientMutationId: 'mobile:$id',
        entityId: id,
        payload: {
          'captureVersion': 1,
          'userId': 'owner',
          'body': {'userId': 'owner', 'text': 'Café 3,20 €'},
        },
      );
      await database.upsertTransactions([entry]);
      await database.enqueueMutation(
        clientMutationId: 'child-$id',
        entityType: 'transaction',
        entityId: entry.id,
        operation: 'create',
        payload: {
          'aiCaptureId': id,
          'requestBody': {'userId': 'owner'},
          'transaction': entry.toJson(),
        },
      );
      await database.markMutationSynced('mobile:$id');
    });
    return entry;
  }

  Future<ProviderContainer> show(
    WidgetTester tester, {
    required bool online,
    List<ExpenseEntry> expenses = const [],
  }) async {
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_Auth.new),
        aiInputCaptureRepositoryProvider.overrideWith(
          (ref) async => repository,
        ),
        networkReachabilityProvider.overrideWith((ref) => Stream.value(online)),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => Scaffold(
              body: SingleChildScrollView(
                child: buildRecentTransactionsCard(
                  context,
                  Theme.of(context).colorScheme,
                  expenses,
                  null,
                  onViewAll: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await settleProviders(tester);
    return container;
  }

  AppLocalizations l10nOf(WidgetTester tester) =>
      AppLocalizations.of(tester.element(find.byType(Scaffold)))!;

  testWidgets('offline, an input whose transaction is already written is not '
      'also listed as waiting', (tester) async {
    await hold(tester, 'ai_input_waiting', 'Phở bò 50.000₫');
    // Analysed, transactions about to be written.
    await hold(
      tester,
      'ai_input_ready',
      'Bánh mì',
      extra: {
        'readyResponse': {
          'success': true,
          'data': {'items': []},
        },
      },
    );
    final saved = await handOff(tester, 'ai_input_saved');
    await show(tester, online: false, expenses: [saved]);
    final l10n = l10nOf(tester);

    expect(find.text('Phở bò 50.000₫'), findsOneWidget);
    expect(
      find.text('${l10n.aiInputWaitingToAnalyze} · Personal'),
      findsOneWidget,
    );
    expect(find.text('Bánh mì'), findsNothing);
    // Only its own transaction row, not a second "waiting" row above it.
    expect(find.text('Café'), findsOneWidget);
    expect(find.byIcon(Icons.cloud_off_outlined), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an input still retrying automatically shows as waiting; only '
      'one past its automatic attempts shows as failed', (tester) async {
    const error = 'This took too long. Please try again.';
    await hold(
      tester,
      'ai_input_retrying',
      'Mua sắm 120.000₫',
      extra: {
        'analysisError': error,
        'requiresAnalysisRetry': true,
        'autoRetryAnalysis': true,
        'failedAutomaticAnalyses': 1,
      },
    );
    await hold(
      tester,
      'ai_input_exhausted',
      'Einkauf 12,40 €',
      extra: {
        'analysisError': error,
        'requiresAnalysisRetry': true,
        'failedAutomaticAnalyses': 3,
      },
    );
    await show(tester, online: true);
    final l10n = l10nOf(tester);
    Finder statusOf(String title) => find.descendant(
      of: find.ancestor(of: find.text(title), matching: find.byType(ListTile)),
      matching: find.textContaining(' · Personal'),
    );
    expect(
      tester.widget<Text>(statusOf('Mua sắm 120.000₫')).data,
      '${l10n.aiInputWaitingToAnalyze} · Personal',
    );
    expect(
      tester.widget<Text>(statusOf('Einkauf 12,40 €')).data,
      '${l10n.failedToAnalyze} · Personal',
    );
  });

  testWidgets('a waiting input can be removed from its row; one being '
      'analysed cannot', (tester) async {
    await hold(tester, 'ai_input_waiting', 'Kaffee 3,50 €');
    await hold(
      tester,
      'ai_input_retrying',
      'Mua sắm 120.000₫',
      extra: {
        'analysisError': 'This took too long. Please try again.',
        'requiresAnalysisRetry': true,
        'autoRetryAnalysis': true,
        'failedAutomaticAnalyses': 1,
      },
    );
    await hold(tester, 'ai_input_running', '朝食 800円');
    final container = await show(tester, online: true);
    final l10n = l10nOf(tester);
    expect(
      container
          .read(aiInputResumeControllerProvider)
          .tryStart('ai_input_running'),
      isTrue,
    );
    container.read(aiInputResumeSignalProvider.notifier).state++;
    await settleProviders(tester);
    Finder removeOf(String title) => find.descendant(
      of: find.ancestor(of: find.text(title), matching: find.byType(ListTile)),
      matching: find.byTooltip(l10n.remove),
    );
    expect(removeOf('Kaffee 3,50 €'), findsOneWidget);
    expect(removeOf('Mua sắm 120.000₫'), findsOneWidget);
    expect(removeOf('朝食 800円'), findsNothing);

    await tester.tap(removeOf('Mua sắm 120.000₫'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await settleProviders(tester);
    final left = (await tester.runAsync(() => repository.pending('owner')))!;
    expect(left.map((capture) => capture.id), [
      'ai_input_waiting',
      'ai_input_running',
    ]);
    expect(find.text('Mua sắm 120.000₫'), findsNothing);
    container.read(aiInputResumeControllerProvider).finish('ai_input_running');
  });

  testWidgets('screen readers can open a waiting or failed row, not one being '
      'analysed, and remove only a discardable one', (tester) async {
    final semantics = tester.ensureSemantics();
    await hold(tester, 'ai_input_waiting', 'Kaffee 3,50 €');
    await hold(
      tester,
      'ai_input_failed',
      'Einkauf 12,40 €',
      extra: {
        'analysisError': 'This took too long. Please try again.',
        'requiresAnalysisRetry': true,
        'failedAutomaticAnalyses': 3,
      },
    );
    await hold(tester, 'ai_input_running', '朝食 800円');
    final container = await show(tester, online: true);
    final l10n = l10nOf(tester);
    final controller = container.read(aiInputResumeControllerProvider);
    expect(controller.tryStart('ai_input_running'), isTrue);
    container.read(aiInputResumeSignalProvider.notifier).state++;
    await settleProviders(tester);

    SemanticsData row(String title) =>
        tester.getSemantics(find.text(title)).getSemanticsData();
    List<String> customActions(SemanticsData data) => [
      for (final id in data.customSemanticsActionIds ?? const <int>[])
        CustomSemanticsAction.getAction(id)!.label!,
    ];
    for (final title in ['Kaffee 3,50 €', 'Einkauf 12,40 €']) {
      final data = row(title);
      expect(data.hasAction(SemanticsAction.tap), isTrue, reason: title);
      expect(data.flagsCollection.isButton, isTrue, reason: title);
      expect(customActions(data), [l10n.remove], reason: title);
    }
    final running = row('朝食 800円');
    expect(running.hasAction(SemanticsAction.tap), isFalse);
    expect(customActions(running), isEmpty);

    controller.finish('ai_input_running');
    semantics.dispose();
  });

  testWidgets('a waiting input changes status in place and its row shrinks '
      'away when it resolves', (tester) async {
    await hold(tester, 'ai_input_waiting', '朝食 800円');
    final container = await show(tester, online: true);
    final l10n = l10nOf(tester);
    expect(
      find.text('${l10n.aiInputWaitingToAnalyze} · Personal'),
      findsOneWidget,
    );

    final controller = container.read(aiInputResumeControllerProvider);
    expect(controller.tryStart('ai_input_waiting'), isTrue);
    container.read(aiInputResumeSignalProvider.notifier).state++;
    await settleProviders(tester);
    expect(find.text('${l10n.analyzingExpense} · Personal'), findsOneWidget);
    expect(find.text('朝食 800円'), findsOneWidget);
    controller.finish('ai_input_waiting');

    final before = tester.getSize(find.byType(PendingAiInputRows)).height;
    final capture = (await tester.runAsync(() => repository.pending('owner')))!;
    await tester.runAsync(() => repository.cancel(capture.single));
    await deliver(tester);
    await tester.pump(const Duration(milliseconds: 100));
    final midway = tester.getSize(find.byType(PendingAiInputRows)).height;
    await tester.pumpAndSettle();
    expect(midway, inExclusiveRange(0, before));
    expect(find.text('朝食 800円'), findsNothing);
    expect(find.text(l10n.noTransactionsFound), findsOneWidget);
  });

  testWidgets('the empty state and pending rows cross-fade instead of '
      'swapping', (tester) async {
    await show(tester, online: true);
    final l10n = l10nOf(tester);
    expect(find.text(l10n.noTransactionsFound), findsOneWidget);

    await hold(tester, 'ai_input_waiting', 'Taxi 120 kr');
    await deliver(tester);
    await tester.pump(const Duration(milliseconds: 100));
    // Mid-transition both are on screen, the empty state fading out.
    expect(find.text(l10n.noTransactionsFound), findsOneWidget);
    expect(find.text('Taxi 120 kr'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text(l10n.noTransactionsFound), findsNothing);
    expect(find.text('Taxi 120 kr'), findsOneWidget);
  });

  testWidgets('pending inputs sit above saved transactions', (tester) async {
    final date = DateTime(2026, 12, 21);
    await hold(tester, 'ai_input_waiting', 'ラーメン 900円');
    await show(
      tester,
      online: true,
      expenses: [
        ExpenseEntry(
          id: 'saved-row',
          date: date,
          createdAt: date,
          amountCents: 1200,
          currency: 'JPY',
          category: 'food',
          rawText: 'カレー',
        ),
      ],
    );
    expect(
      tester.getTopLeft(find.text('ラーメン 900円')).dy,
      lessThan(tester.getTopLeft(find.text('カレー')).dy),
    );
  });

  testWidgets('tapping a waiting input while offline says it is saved on '
      'this device', (tester) async {
    await hold(tester, 'ai_input_waiting', 'Kaffee 3,50 €');
    await show(tester, online: false);
    final l10n = l10nOf(tester);
    await tester.tap(find.text('Kaffee 3,50 €'));
    await tester.pump();
    expect(find.text(l10n.aiInputSavedForLater), findsOneWidget);
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
  });

  testWidgets('tapping a waiting input while another is analysed says it '
      'will follow', (tester) async {
    await hold(tester, 'ai_input_waiting', 'Kaffee 3,50 €');
    final container = await show(tester, online: true);
    final l10n = l10nOf(tester);
    expect(
      container
          .read(aiInputResumeControllerProvider)
          .tryStart('ai_input_other'),
      isTrue,
    );
    await tester.tap(find.text('Kaffee 3,50 €'));
    await tester.pump();
    expect(find.text(l10n.aiInputBusyWithAnotherInput), findsOneWidget);
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
  });
}

/// Lets the database-backed providers deliver, then settles animations.
Future<void> settleProviders(WidgetTester tester) async {
  await deliver(tester);
  await tester.pump(const Duration(milliseconds: 400));
}

/// Lets the database-backed providers deliver, without advancing animations.
Future<void> deliver(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
}
