import 'dart:async';
import 'dart:convert';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/features/home/data/repositories/ai_input_capture_repository.dart';
import 'package:moneko/features/home/presentation/providers/ai_input_capture_provider.dart';

enum ExpenseActivityStatus {
  queued,
  analyzing,
  saving,
  offline,
  review,
  retry,
  rejected,
  added,
}

enum ExpenseActivitySource { text, receipt, audio, file }

typedef ExpenseActivity = ({
  ExpenseActivityStatus status,
  ExpenseActivitySource source,
  String? imagePath,
  String? imageUrl,
  bool canDiscard,
  String? title,
  String? space,
  int saved,
  double? amount,
  String? currency,
  bool showConfirmation,
});

bool needsExpenseAttention(ExpenseActivityStatus status) => switch (status) {
  ExpenseActivityStatus.review ||
  ExpenseActivityStatus.retry ||
  ExpenseActivityStatus.rejected => true,
  _ => false,
};

final expenseActivityProvider = StreamProvider.autoDispose
    .family<Map<String, ExpenseActivity>, String>((ref, userId) async* {
      final database = (await ref.watch(
        aiInputCaptureRepositoryProvider.future,
      )).database;
      final resume = ref.watch(aiInputResumeControllerProvider);
      yield* Stream.multi((events) {
        Timer? expiry;
        void refresh() {
          expiry?.cancel();
          final now = DateTime.now();
          const recent = Duration(seconds: 45);
          const confirmation = Duration(seconds: 3);
          DateTime? nextExpiry;
          void expireAt(DateTime time) {
            if (time.isAfter(now) &&
                (nextExpiry == null || time.isBefore(nextExpiry!))) {
              nextExpiry = time;
            }
          }

          try {
            final offline =
                ref.read(networkReachabilityProvider).valueOrNull == false;
            final activity = <String, ExpenseActivity>{};
            for (final row in database.readAiExpenseActivity(
              userId,
              now.subtract(recent),
            )) {
              final capture = AiInputCapture(row.capture);
              final payload = capture.payload;
              // Its transactions are in the local lists and the outbox.
              final handedOff =
                  row.capture.status == localMutationStatusSynced;
              final complete = handedOff && row.pending == 0;
              // What the analysis returned, before any of it is in the outbox.
              final readyData = capture.readyResponse?['data'];
              final readyItems = readyData is Map && readyData['items'] is List
                  ? (readyData['items'] as List).whereType<Map>().toList()
                  : const <Map>[];
              // An entry counts as added from the moment its analysis is
              // back: the running entry is about to appear in the lists, and
              // syncing it to the backend happens quietly afterwards. Only an
              // analysis or save that fails turns it into an error. Offline,
              // it stays "saved for later" rather than claiming it is added.
              final analyzed =
                  handedOff ||
                  (readyItems.isNotEmpty && resume.activeId == capture.id);
              // A save held for review (its Pocket refused it) needs the
              // user, before and after the other items finish.
              final status = row.held > 0
                  ? ExpenseActivityStatus.review
                  : handedOff && row.failed > 0
                  ? ExpenseActivityStatus.rejected
                  : complete
                  ? ExpenseActivityStatus.added
                  : payload['requiresAnalysisRetry'] == true ||
                        payload['analysisError'] != null
                  ? ExpenseActivityStatus.retry
                  : payload['question'] != null || payload['clockIssue'] != null
                  ? ExpenseActivityStatus.review
                  : offline
                  ? ExpenseActivityStatus.offline
                  : analyzed
                  ? ExpenseActivityStatus.added
                  : row.pending > 0 || capture.readyResponse != null
                  ? ExpenseActivityStatus.saving
                  : resume.activeId == capture.id
                  ? ExpenseActivityStatus.analyzing
                  : ExpenseActivityStatus.queued;
              final isAdded = status == ExpenseActivityStatus.added;
              // Until its transactions exist, an added entry is timed from
              // when its analysis came back.
              final updated =
                  row.lastChildUpdate ??
                  (isAdded ? row.capture.updatedAt : null);
              // Transactions this entry produced: saved ones and, while it
              // counts as added, the ones still syncing or about to be
              // written.
              final written = row.saved + (isAdded ? row.pending : 0);
              final added = written > 0 || !isAdded
                  ? written
                  : readyItems.length;
              if (status == ExpenseActivityStatus.added) {
                if (added == 0 ||
                    updated == null ||
                    !updated.add(recent).isAfter(now))
                  continue;
                expireAt(updated.add(recent));
                expireAt(updated.add(confirmation));
              }
              final transaction = row.transactionJson != null
                  ? jsonDecode(row.transactionJson!) as Map?
                  : isAdded && readyItems.length == 1
                  ? readyItems.single
                  : null;
              final attachments = payload['localAttachments'];
              final firstFile = attachments is List && attachments.isNotEmpty
                  ? attachments.first
                  : null;
              final title =
                  _displayText(transaction?['merchant']) ??
                  _displayText(transaction?['description']) ??
                  _displayText(capture.body['text']) ??
                  (firstFile is Map
                      ? _displayText(firstFile['filename'])
                      : null);
              final target = payload['target'];
              final sourceImagePath = _displayText(payload['localImagePath']);
              activity[capture.id] = (
                status: status,
                source: sourceImagePath != null
                    ? ExpenseActivitySource.receipt
                    : payload['localAudioPath'] != null
                    ? ExpenseActivitySource.audio
                    : firstFile != null
                    ? ExpenseActivitySource.file
                    : ExpenseActivitySource.text,
                imagePath: handedOff
                    ? row.localReceiptImagePath
                    : sourceImagePath,
                imageUrl: row.receiptImageUrl,
                canDiscard:
                    status == ExpenseActivityStatus.retry &&
                    resume.activeId != capture.id &&
                    capture.completedDestinations.isEmpty,
                title: title,
                space: target is Map
                    ? _displayText(target['spaceLabel'])
                    : null,
                saved: added,
                amount: added == 1
                    ? (transaction?['amount'] as num?)?.toDouble()
                    : null,
                currency: transaction?['currency'] as String?,
                showConfirmation:
                    status == ExpenseActivityStatus.added &&
                    updated!.add(confirmation).isAfter(now),
              );
            }
            events.add(activity);
            if (nextExpiry != null)
              expiry = Timer(nextExpiry!.difference(now), refresh);
          } catch (error, stack) {
            events.addError(error, stack);
          }
        }

        final subscriptions = [
          database.aiInputChanges.listen((_) => refresh()),
          database.transactionChanges.listen((_) => refresh()),
          database.outboxAttemptChanges.listen((_) => refresh()),
        ];
        final network = ref.listen(networkReachabilityProvider, (_, __) {
          refresh();
        });
        final finished = ref.listen(aiInputResumeSignalProvider, (_, __) {
          refresh();
        });
        events.onCancel = () async {
          expiry?.cancel();
          network.close();
          finished.close();
          for (final subscription in subscriptions) {
            await subscription.cancel();
          }
        };
        refresh();
      });
    });

String? _displayText(Object? value) =>
    value is String && value.trim().isNotEmpty ? value.trim() : null;
