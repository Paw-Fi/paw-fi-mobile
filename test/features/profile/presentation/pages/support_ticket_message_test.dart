import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/services/support_ticket_service.dart';
import 'package:moneko/features/profile/presentation/pages/settings_page.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/l10n/app_localizations_ja.dart';
import 'package:package_info_plus/package_info_plus.dart';

class _Tickets extends Fake implements SupportTicketService {
  final messages = <String>[];

  @override
  Future<SupportTicketSubmissionResult> submitTicket({
    required SupportTicketType type,
    required String message,
    Map<String, dynamic>? diagnostics,
    Map<String, dynamic>? metadata,
    List<SupportTicketAttachment> attachments = const [],
    String? appVersion,
    String? platform,
    String source = 'mobile',
    String? expectedActorId,
  }) async {
    messages.add(message);
    return const SupportTicketSubmissionResult(success: true, ticketId: 't1');
  }
}

/// The server takes a message from 4 characters: a whole report in Chinese,
/// Japanese or Korean.
void main() {
  testWidgets('a support message needs 4 characters', (tester) async {
    PackageInfo.setMockInitialValues(
      appName: 'Moneko',
      packageName: 'moneko',
      version: '1',
      buildNumber: '1',
      buildSignature: '',
    );
    final tickets = _Tickets();
    final l10n = AppLocalizationsJa();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [supportTicketServiceProvider.overrideWithValue(tickets)],
        child: MaterialApp(
          locale: const Locale('ja'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => showReportBugFlow(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.submitATicket));
    await tester.pumpAndSettle();
    // Reading the device needs a real one.
    await tester.ensureVisible(find.byType(Switch));
    await tester.tap(find.byType(Switch));

    Future<void> submit(String message) async {
      await tester.enterText(find.byType(TextField), message);
      await tester.pump();
      await tester.ensureVisible(find.text(l10n.submit));
      await tester.tap(find.text(l10n.submit));
      await tester.pump(const Duration(milliseconds: 500));
    }

    await submit('落ちる');
    expect(find.text(l10n.supportMessageTooShort(4)), findsOneWidget);
    expect(tickets.messages, isEmpty);

    await submit('動かない');
    expect(tickets.messages, ['動かない']);
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
  });
}
