import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/home/presentation/services/interactive_ai_analysis.dart';
import 'package:moneko/features/home/presentation/widgets/home_ai_fab.dart';
import 'package:moneko/l10n/app_localizations.dart';

Map<String, dynamic> ready() => {
  'success': true,
  'data': {
    'interactiveVersion': 1,
    'requireCorrection': false,
    'items': [
      {
        'type': 'expense',
        'amount': 12,
        'category': 'groceries',
        'currency': 'EUR',
        'currencySymbol': '€',
        'date': '2026-12-10',
        'destination': {
          'householdId': null,
          'accountId': 'cash',
          'accountCurrency': 'EUR',
          'isPortfolio': false,
          'spaceLabel': 'Personal',
        },
      },
    ],
  },
};

Map<String, dynamic> walletConflict() => {
  'question': 'You selected Card, but your input mentions Cash.',
  'choices': ['Card', 'Cash', 'No wallet'],
  'allowCustomResponse': true,
  'destinationConflict': {
    'kind': 'wallet',
    'currency': null,
    'selectedLabel': 'Card',
    'requestedLabel': 'Cash',
    'choices': [
      {
        'label': 'Card',
        'destination': {'walletId': 'card'},
      },
      {
        'label': 'Cash',
        'destination': {'walletId': 'cash'},
      },
      {
        'label': 'No wallet',
        'destination': {'walletId': null},
      },
    ],
  },
};

Map<String, dynamic> conflictResponse(Map<String, dynamic> correction) => {
  'success': true,
  'data': {
    'interactiveVersion': 1,
    'requireCorrection': true,
    'items': [],
    'correction': correction,
  },
};

void main() {
  group('destination conflicts', () {
    test('parse only when every choice matches the server destinations', () {
      final question = AiAnalysisQuestion.fromJson(walletConflict());
      expect(question.destinationConflict?.kind, 'wallet');
      expect(question.destinationConflict?.choiceFor('Cash')?.destination, {
        'walletId': 'cash',
      });
      expect(question.toJson()['destinationConflict'], isNotNull);

      final mismatched = walletConflict()
        ..['choices'] = ['Card', 'Wallet B', 'No wallet'];
      expect(
        () => AiAnalysisQuestion.fromJson(mismatched),
        throwsFormatException,
      );
      final invalid = walletConflict();
      ((invalid['destinationConflict'] as Map)['choices'] as List)[0] = {
        'label': 'Card',
        'destination': {'walletId': 7},
      };
      expect(() => AiAnalysisQuestion.fromJson(invalid), throwsFormatException);
    });

    test('the chosen destination is sent as structured data, never as '
        'answer text, and survives a checkpoint', () async {
      final requests = <Map<String, dynamic>>[];
      List<Map<String, String>>? saved;
      final result = await runInteractiveAiAnalysis(
        body: {'text': 'Lunch 12 paid with cash'},
        invoke: (request) async {
          requests.add(request);
          return requests.length == 1
              ? conflictResponse(walletConflict())
              : ready();
        },
        ask: (_) async => 'Cash',
        checkpoint: (answers, question, clock) async => saved = answers,
        retry: (_) async => false,
        isActive: () => true,
      );
      expect(result, isNotNull);
      final interactive = requests.last['interactive'] as Map;
      expect(interactive['resolvedDestination'], {'walletId': 'cash'});
      expect(interactive['answers'], [
        {
          'question': 'You selected Card, but your input mentions Cash.',
          'answer': 'Cash',
        },
      ]);
      expect(saved?.single['destination'], isNotNull);

      // A restart resumes from the saved answers with the same destination.
      final resumed = <Map<String, dynamic>>[];
      await runInteractiveAiAnalysis(
        body: {'text': 'Lunch 12 paid with cash'},
        initialAnswers: saved!,
        invoke: (request) async {
          resumed.add(request);
          return ready();
        },
        ask: (_) async => fail('already answered'),
        retry: (_) async => false,
        isActive: () => true,
      );
      expect((resumed.single['interactive'] as Map)['resolvedDestination'], {
        'walletId': 'cash',
      });
    });

    test('later answers override earlier ones; unreadable ones are '
        'ignored', () {
      expect(
        resolvedAiDestination([
          {'question': 'q1', 'answer': 'a', 'destination': '{"walletId":"w1"}'},
          {'question': 'q2', 'answer': 'b', 'destination': 'not json'},
          {'question': 'q3', 'answer': 'c', 'destination': '{"walletId":null}'},
        ]),
        {'walletId': null},
      );
      expect(
        resolvedAiDestination([
          {'question': 'q', 'answer': 'a'},
        ]),
        isNull,
      );
    });
  });

  testWidgets('conflicts are shown with the app copy and the same choices', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (value) {
            context = value;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    final l10n = AppLocalizations.of(context)!;
    final wallet = localizedAiQuestion(
      context,
      AiAnalysisQuestion.fromJson(walletConflict()),
    );
    expect(wallet.question, contains('Card'));
    expect(wallet.question, contains('Cash'));
    expect(wallet.choices, ['Card', 'Cash', l10n.noWallet]);

    // Logging follows the Home Space: a Space is never a conflict, and a
    // choice only ever carries the wallet.
    expect(
      () => AiAnalysisQuestion.fromJson({
        'question': 'Saved in Home, but the input mentions Trip.',
        'choices': ['Home', 'Cancel'],
        'allowCustomResponse': true,
        'destinationConflict': {
          'kind': 'space',
          'selectedLabel': 'Home',
          'requestedLabel': 'Trip',
          'choices': [
            {
              'label': 'Home',
              'destination': {'spaceId': 'home'},
            },
            {'label': 'Cancel', 'destination': null},
          ],
        },
      }),
      throwsFormatException,
    );
    final scoped = walletConflict();
    ((scoped['destinationConflict'] as Map)['choices'] as List)[0] = {
      'label': 'Card',
      'destination': {'spaceId': 'trip', 'walletId': 'card'},
    };
    expect(
      AiAnalysisQuestion.fromJson(
        scoped,
      ).destinationConflict!.choices.first.destination,
      {'walletId': 'card'},
    );

    final plain = AiAnalysisQuestion.fromJson({
      'question': 'Which day?',
      'choices': ['Today', 'Yesterday'],
      'allowCustomResponse': true,
    });
    expect(localizedAiQuestion(context, plain), same(plain));
  });
}
