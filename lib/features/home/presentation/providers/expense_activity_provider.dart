import 'dart:async';
import 'dart:convert';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/mobile_sync_provider.dart';
import 'package:moneko/features/home/data/repositories/ai_input_capture_repository.dart';
import 'package:moneko/features/home/data/repositories/expense_activity_transaction_repository.dart';
import 'package:moneko/features/home/presentation/providers/ai_input_capture_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Finds the transaction an activity entry advertises; see
/// [ExpenseActivityTransactionRepository].
final expenseActivityTransactionRepositoryProvider =
    FutureProvider<ExpenseActivityTransactionRepository>((ref) async {
      final sync = await ref.watch(mobileSyncServiceProvider.future);
      // Read when a lookup runs: opening a row found locally needs no client.
      SupabaseClient client() => ref.read(mobileOutboxSupabaseClientProvider);
      return ExpenseActivityTransactionRepository(
        database: sync.database,
        fetchRows: sync.fetchRows,
        findBySaveKeys: ({required userId, required saveKeys}) =>
            supabaseExpenseSaveKeyLookup(
              client(),
              userId: userId,
              saveKeys: saveKeys,
            ),
        isSpaceMember: ({required userId, required householdId}) =>
            supabaseSpaceMembershipLookup(
              client(),
              userId: userId,
              householdId: householdId,
            ),
      );
    });

/// The capture whose transaction the pill is opening, if any.
final expenseActivityOpeningProvider = StateProvider.autoDispose
    .family<String?, String>((ref, userId) => null);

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

typedef ExpenseActivityTransactionVisual = ({
  String? category,
  String? categoryIconKey,
  String? merchant,
  String? merchantId,
  String? merchantDomain,
  String? merchantLogoUrl,
  String? merchantStructuredName,
  String? householdId,
});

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
  String? transactionId,
  bool transactionIsRecurring,
  ExpenseActivityTransactionVisual? transactionVisual,
  bool showConfirmation,
  // Nothing to save yet: no transaction is written, queued, held or saved
  // for it, and no analysis result is waiting to be written.
  bool awaitingAnalysis,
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
                  // Still retried automatically: it waits, without attention,
                  // until its automatic attempts run out.
                  : payload['autoRetryAnalysis'] != true &&
                        (payload['requiresAnalysisRetry'] == true ||
                            payload['analysisError'] != null)
                  ? ExpenseActivityStatus.retry
                  : capture.needsAnswer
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
              // An added entry is timed from when it was added: the later of
              // its hand-off and the server's first confirmation of its
              // saves, never from later bookkeeping on their rows. Until its
              // transactions exist, from when its analysis came back.
              final updated =
                  row.addedAt ?? (isAdded ? row.capture.updatedAt : null);
              // Transactions this entry produced: saved ones and, while it
              // counts as added, the ones still syncing or about to be
              // written.
              final written = row.saved + (isAdded ? row.pending : 0);
              final added = written > 0 || !isAdded
                  ? written
                  : readyItems.length;
              if (status == ExpenseActivityStatus.added) {
                // Never expires while any of its saves is still pending.
                if (added == 0 ||
                    updated == null ||
                    (complete && !updated.add(recent).isAfter(now)))
                  continue;
                if (complete) expireAt(updated.add(recent));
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
                  _displayText(transaction?['raw_text']) ??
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
                // Any input not being analysed that has saved nothing.
                canDiscard:
                    !handedOff &&
                    resume.activeId != capture.id &&
                    capture.completedDestinations.isEmpty,
                title: title,
                space: target is Map
                    ? _displayText(target['spaceLabel'])
                    : null,
                saved: added,
                amount: added == 1 ? _transactionAmount(transaction) : null,
                currency: transaction?['currency'] as String?,
                transactionId: added == 1
                    ? _displayText(transaction?['id']) ??
                          _displayText(transaction?['client_record_id']) ??
                          (isAdded && readyItems.length == 1
                              ? capture.transactionId(0)
                              : null)
                    : null,
                transactionIsRecurring:
                    _transactionIsRecurring(transaction) ||
                    (added == 1 &&
                        readyItems.length == 1 &&
                        _transactionIsRecurring(readyItems.single)),
                transactionVisual: added != 1 || transaction == null
                    ? null
                    : (
                        category: _displayText(transaction['category']),
                        categoryIconKey:
                            _displayText(transaction['category_icon_key']) ??
                            _displayText(transaction['categoryIconKey']),
                        merchant: _displayText(transaction['merchant']),
                        merchantId:
                            _displayText(transaction['merchant_id']) ??
                            _displayText(transaction['merchantId']),
                        merchantDomain:
                            _displayText(transaction['merchant_domain']) ??
                            _displayText(transaction['merchantDomain']),
                        merchantLogoUrl:
                            _displayText(transaction['merchant_logo_url']) ??
                            _displayText(transaction['merchantLogoUrl']),
                        merchantStructuredName:
                            _displayText(
                              transaction['merchant_structured_name'],
                            ) ??
                            _displayText(transaction['merchantStructuredName']),
                        householdId:
                            _displayText(transaction['household_id']) ??
                            _displayText(transaction['householdId']),
                      ),
                showConfirmation:
                    status == ExpenseActivityStatus.added &&
                    updated!.add(confirmation).isAfter(now),
                awaitingAnalysis:
                    !handedOff &&
                    row.pending == 0 &&
                    row.held == 0 &&
                    row.saved == 0 &&
                    (capture.readyResponse == null ||
                        capture.currencyRows != null),
              );
            }
            // Every other save held for review (manual, income, recurring).
            // Its Space may be gone, so no transaction list shows it.
            // An import on its way is shown nowhere else.
            for (final (held, isHeld) in [
              for (final held in database.readReviewedTransactionCreates(
                userId,
              ))
                (held, true),
              for (final batch in database.readPendingImportBatches(userId))
                (batch, false),
            ]) {
              final payload = jsonDecode(held.payloadJson) as Map;
              if (activity.containsKey(payload['aiCaptureId'])) continue;
              final body = payload['requestBody'] as Map? ?? const {};
              final imagePath = _displayText(payload['localReceiptImagePath']);
              final isImport = held.entityType == importBatchEntityType;
              activity[held.clientMutationId] = (
                status: isHeld
                    ? ExpenseActivityStatus.review
                    : offline
                    ? ExpenseActivityStatus.offline
                    : ExpenseActivityStatus.saving,
                source: isImport
                    ? ExpenseActivitySource.file
                    : imagePath == null
                    ? ExpenseActivitySource.text
                    : ExpenseActivitySource.receipt,
                imagePath: imagePath,
                imageUrl: null,
                canDiscard: false,
                title:
                    _displayText(body['merchant']) ??
                    _displayText(body['description']),
                space: null,
                saved: 0,
                amount: _transactionAmount(body),
                currency: _displayText(body['currency']),
                transactionId: null,
                transactionIsRecurring: _transactionIsRecurring(body),
                transactionVisual: null,
                showConfirmation: false,
                awaitingAnalysis: false,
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

double? _transactionAmount(Map? transaction) {
  if (transaction == null) return null;
  final amount = transaction['amount'];
  if (amount is num) return amount.toDouble();
  final amountCents = transaction['amount_cents'];
  if (amountCents is num) return amountCents.toDouble() / 100;
  return null;
}

bool _transactionIsRecurring(Map? transaction) {
  if (transaction == null) return false;
  final value = transaction['is_recurring'] ?? transaction['isRecurring'];
  if (value is bool) return value;
  if (value is num) return value != 0;
  if (value is String) {
    final normalized = value.trim().toLowerCase();
    return normalized == 'true' || normalized == '1' || normalized == 'yes';
  }
  return false;
}
