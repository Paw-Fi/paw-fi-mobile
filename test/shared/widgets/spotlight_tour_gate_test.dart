import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/spotlight/spotlight_controller.dart';
import 'package:moneko/shared/widgets/spotlight/spotlight_target.dart';
import 'package:moneko/shared/widgets/spotlight/spotlight_tour_gate.dart';
import 'package:moneko/shared/widgets/trial_welcome_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A tab that asks for its tour whenever it is built, like the app's pages.
class _Tab extends StatelessWidget {
  const _Tab(this.name, this.controller, this.isSelected);

  final String name;
  final SpotlightTourController controller;
  final bool isSelected;

  @override
  Widget build(BuildContext context) {
    if (isSelected) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) controller.start(context);
      });
    }
    return Center(
      child: SpotlightTarget(
        controller: controller,
        id: name,
        title: '$name tour',
        description: '',
        child: Text(name),
      ),
    );
  }
}

class _Shell extends StatefulWidget {
  const _Shell();

  @override
  State<_Shell> createState() => _ShellState();
}

class _ShellState extends State<_Shell> {
  final tours = [
    for (final name in ['Home', 'Pockets'])
      SpotlightTourController(tourId: name),
  ];
  int tab = 0;
  bool isReady = false;
  int account = 0;

  void show({int? tab, bool? isReady, int? account}) => setState(() {
    this.account = account ?? this.account;
    this.tab = tab ?? this.tab;
    this.isReady = isReady ?? this.isReady;
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Stack(
      children: [
        IndexedStack(
          key: ValueKey(account),
          index: tab,
          children: [
            _Tab('Home', tours[0], tab == 0),
            _Tab('Pockets', tours[1], tab == 1),
          ],
        ),
        SpotlightTourGate(isReady: isReady),
      ],
    ),
  );
}

Future<_ShellState> _open(WidgetTester tester) async {
  await tester.pumpWidget(
    const MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: _Shell(),
    ),
  );
  return tester.state<_ShellState>(find.byType(_Shell));
}

Future<void> _finishTour(WidgetTester tester) async {
  await tester.tap(find.text('Done'));
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester) async {
  // Longer than a tour waits for the parts it points at.
  await tester.pump(const Duration(seconds: 2));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SpotlightTourController.isClear.value = false;
  });

  testWidgets('a tour waits until the trial pop-up is dismissed', (
    tester,
  ) async {
    final shell = await _open(tester);
    // Opens in the same frame in which the page asks for its tour.
    TrialWelcomeDialog.show(shell.context);
    shell.show(isReady: true);
    await _settle(tester);
    expect(find.byType(TrialWelcomeDialog), findsOneWidget);
    expect(find.text('Home tour'), findsNothing);

    Navigator.of(shell.context).pop();
    await _settle(tester);
    expect(find.byType(TrialWelcomeDialog), findsNothing);
    expect(find.text('Home tour'), findsOneWidget);
    await _finishTour(tester);
  });

  testWidgets('a tour waits while another pop-up may still open', (
    tester,
  ) async {
    final shell = await _open(tester);
    await _settle(tester);
    expect(find.text('Home tour'), findsNothing);

    shell.show(isReady: true);
    await _settle(tester);
    expect(find.text('Home tour'), findsOneWidget);
    await _finishTour(tester);
  });

  testWidgets('a pop-up hides a running tour until it is dismissed', (
    tester,
  ) async {
    final shell = await _open(tester);
    shell.show(isReady: true);
    await _settle(tester);
    expect(find.text('Home tour'), findsOneWidget);

    showDialog<void>(
      context: shell.context,
      builder: (context) => AlertDialog(
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
    await _settle(tester);
    expect(find.text('Home tour'), findsNothing);

    // The hidden tour does not catch the tap either.
    await tester.tap(find.text('Close'));
    await _settle(tester);
    expect(find.text('Home tour'), findsOneWidget);

    await _finishTour(tester);
    expect(find.text('Home tour'), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('onboarding_tour_completed_Home'), isTrue);
  });

  testWidgets('a tour opens on the page that replaced the waiting one', (
    tester,
  ) async {
    final shell = await _open(tester);
    await _settle(tester);
    // Someone signs in again: the page is new, the tour is the same.
    shell.show(account: 1);
    await _settle(tester);

    // Only the pop-ups are done; the page itself is not built again.
    SpotlightTourController.isClear.value = true;
    await _settle(tester);
    expect(find.text('Home tour'), findsOneWidget);
    await _finishTour(tester);
  });

  testWidgets('a tour that waited never opens over another tab', (
    tester,
  ) async {
    final shell = await _open(tester);
    shell.show(tab: 1);
    await _settle(tester);
    shell.show(isReady: true);
    await _settle(tester);
    expect(find.text('Home tour'), findsNothing);
    expect(find.text('Pockets tour'), findsOneWidget);

    await _finishTour(tester);
    shell.show(tab: 0);
    await _settle(tester);
    expect(find.text('Home tour'), findsOneWidget);
    await _finishTour(tester);
  });
}
