import 'dart:async';
import 'dart:convert';

import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/transaction_write_refusal.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/core/ui/widgets/transaction_date_picker.dart';
import 'package:moneko/core/ui/widgets/transaction_selection_sheet.dart';
import 'package:moneko/features/home/presentation/widgets/ai_input_target.dart';
import 'package:moneko/features/home/presentation/widgets/ai_input_target_selector.dart';
import 'package:moneko/features/home/presentation/widgets/unified_transaction_sheet.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/pockets/presentation/pockets_v2_l10n.dart';
import 'package:moneko/features/utils/currency.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:moneko/shared/widgets/moneko_disclosure_row.dart';
import 'package:moneko/shared/widgets/moneko_input.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';

/// A save held because its explicitly selected Pocket could not accept it.
/// Everything that was entered or captured is kept: the user changes the
/// date or the Pocket, or clears it, then saves again; or discards the draft.
/// An entry refused for another reason is corrected in the entry form.
/// A Pocket opened from Pocket Details is never swapped for another one, but
/// the draft can still be saved without it.
class PocketSaveReviewSheet extends ConsumerStatefulWidget {
  const PocketSaveReviewSheet({super.key, required this.mutation});

  final LocalMutationOutboxData mutation;

  static Future<void> show(
    BuildContext context,
    LocalMutationOutboxData mutation,
  ) {
    return MonekoBottomSheet.show<void>(
      context: context,
      isScrollControlled: true,
      title: context.l10n.pocketSaveReviewTitle,
      builder: (_) => PocketSaveReviewSheet(mutation: mutation),
    );
  }

  /// Opens the review for a held save, if [transactionId] or
  /// [clientMutationId] refers to one. Returns whether it did.
  static Future<bool> showIfHeld(
    BuildContext context, {
    String? transactionId,
    String? clientMutationId,
  }) async {
    final mutation = await ProviderScope.containerOf(context, listen: false)
        .read(pocketSaveReviewProvider)
        .find(transactionId: transactionId, clientMutationId: clientMutationId);
    if (mutation == null || !context.mounted) return false;
    await show(context, mutation);
    return true;
  }

  @override
  ConsumerState<PocketSaveReviewSheet> createState() =>
      _PocketSaveReviewSheetState();
}

class _PocketSaveReviewSheetState extends ConsumerState<PocketSaveReviewSheet> {
  late final Map<String, dynamic> _body;
  late final int _settledImportRows;
  late final AiInputPocket? _requestedPocket;
  late DateTime _date;
  AiInputPocket? _pocket;
  bool _isBusy = false;

  @override
  void initState() {
    super.initState();
    final payload = _decode(widget.mutation.payloadJson);
    _body = Map<String, dynamic>.from(
      payload['requestBody'] as Map? ?? const {},
    );
    _settledImportRows = (payload['outcomes'] as Map?)?.length ?? 0;
    final requested = AiInputPocket.fromJson(payload['pocketSelection']);
    final pocketId = _body['pocketId']?.toString();
    _requestedPocket =
        requested ??
        (pocketId == null ? null : AiInputPocket(id: pocketId, name: ''));
    _pocket = _requestedPocket;
    _date =
        DateTime.tryParse(_body['date']?.toString() ?? '') ?? DateTime.now();
  }

  bool get _isImport => widget.mutation.entityType == importBatchEntityType;

  /// The batch also holds the rows the server already has or skipped.
  int get _heldImportRows =>
      (_body['transactions'] as List).length - _settledImportRows;

  bool get _isFixed => _requestedPocket?.isFixed == true;

  /// The user left the draft's Space: it can only go to Personal, without
  /// that Space's Pockets.
  bool get _isSpaceAccessRevoked =>
      widget.mutation.lastError == spaceAccessRevokedCode;

  /// The entry itself was refused: it is corrected in the entry form.
  bool get _isRefused => widget.mutation.lastError == saveRefusedCode;

  void _edit() {
    final navigator = Navigator.of(context)..pop();
    unawaited(showHeldTransactionSheet(navigator.context, widget.mutation));
  }

  AiInputSpace get _space {
    final householdId = _body['householdId']?.toString();
    if (householdId == null || householdId.isEmpty) {
      return (accountType: ActiveWalletType.personal, householdId: null);
    }
    return (
      accountType: _body['isPortfolio'] == true
          ? ActiveWalletType.portfolio
          : ActiveWalletType.household,
      householdId: householdId,
    );
  }

  Future<void> _pickDate() async {
    final lastDate = PocketSaveReview.lastStartDate(_body);
    final picked = await showTransactionDatePicker(
      context: context,
      currentDate: lastDate?.isBefore(_date) == true ? lastDate! : _date,
      lastDate: lastDate,
    );
    if (picked != null && mounted) setState(() => _date = picked);
  }

  Future<void> _pickPocket(List<AiInputPocket> pockets) async {
    final none = AiInputPocket(id: '', name: context.l10n.aiPocketNone);
    final items = [none, ...pockets];
    final selected = await showTransactionSelectionSheet<AiInputPocket>(
      context: context,
      items: items,
      getLabel: (pocket) => pocket.name,
      initial: items.firstWhere(
        (pocket) => pocket.id == (_pocket?.id ?? ''),
        orElse: () => none,
      ),
    );
    if (selected == null || !mounted) return;
    setState(() => _pocket = selected.id.isEmpty ? null : selected);
  }

  Future<void> _save() async {
    if (_isBusy) return;
    if (PocketSaveReview.lastStartDate(_body)?.isBefore(_date) == true) {
      AppToast.error(context, context.l10n.recurringEndsBeforeStart);
      return;
    }
    setState(() => _isBusy = true);
    final container = ProviderScope.containerOf(context, listen: false);
    try {
      final saved = await ref
          .read(pocketSaveReviewProvider)
          .retry(
            widget.mutation,
            date: _date,
            pocket: _isSpaceAccessRevoked ? null : _pocket,
            toPersonal: _isSpaceAccessRevoked,
          );
      if (!mounted) return;
      Navigator.of(context).maybePop();
      if (saved) {
        scheduleMobileOutboxDrain(container, maxMutations: 5);
      } else {
        // Another correction or a discard already replaced this review.
        AppToast.info(context, context.l10n.pocketSaveReviewStale);
      }
    } catch (_) {
      if (mounted) AppToast.error(context, context.l10n.errorLoadingData);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _discard() async {
    if (_isBusy) return;
    setState(() => _isBusy = true);
    try {
      final discarded = await ref
          .read(pocketSaveReviewProvider)
          .discard(widget.mutation);
      if (!mounted) return;
      Navigator.of(context).maybePop();
      if (!discarded) {
        AppToast.info(context, context.l10n.pocketSaveReviewStale);
      }
    } catch (_) {
      if (mounted) AppToast.error(context, context.l10n.errorLoadingData);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final amount = (_body['amount'] as num?)?.toDouble() ?? 0;
    final currency = _body['currency']?.toString() ?? '';
    final label = [_body['merchant'], _body['description']]
        .whereType<String>()
        .map((value) => value.trim())
        .firstWhere((value) => value.isNotEmpty, orElse: () => '');
    final requested = _requestedPocket;
    final pockets = _isSpaceAccessRevoked
        ? const <AiInputPocket>[]
        : _isFixed && requested != null
        ? [requested]
        // The Pockets of the (corrected) date's cycle.
        : aiInputPocketOptions(ref, _space, at: _date)?.pockets ??
              const <AiInputPocket>[];
    final pocketName = _pocket?.name.isNotEmpty == true
        ? _pocket!.name
        : pockets
                  .where((pocket) => pocket.id == _pocket?.id)
                  .map((pocket) => pocket.name)
                  .firstOrNull ??
              l10n.aiPocketNone;
    final code = widget.mutation.lastError;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _isSpaceAccessRevoked
                  ? l10n.spaceAccessSaveReviewMessage
                  : l10n.pocketSaveReviewMessage(code),
              style: TextStyle(
                fontSize: 14,
                color: colorScheme.mutedForeground,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              _isImport
                  ? l10n.importSeriesTransactionCount(_heldImportRows)
                  : [
                      formatCurrency(amount, currency, context: context),
                      if (label.isNotEmpty) label,
                      if (_isRefused)
                        DateFormat.yMMMd(
                          Localizations.localeOf(context).toLanguageTag(),
                        ).format(_date),
                    ].join(' · '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: colorScheme.onSurface,
              ),
            ),
            if (!_isImport && !_isRefused) ...[
              const SizedBox(height: 12),
              MonekoInput(
                child: Column(
                  children: [
                    MonekoDisclosureRow(
                      label: l10n.date,
                      value: DateFormat.yMMMd(
                        Localizations.localeOf(context).toLanguageTag(),
                      ).format(_date),
                      onTap: _isBusy ? null : () => unawaited(_pickDate()),
                      isFirst: true,
                      isLast: _isSpaceAccessRevoked,
                    ),
                    if (!_isSpaceAccessRevoked) ...[
                      Divider(height: 1, color: colorScheme.sheetBorder),
                      MonekoDisclosureRow(
                        label: l10n.aiPocketOptional,
                        value: pocketName,
                        isValuePlaceholder: _pocket == null,
                        onTap: _isBusy || pockets.isEmpty
                            ? null
                            : () => unawaited(_pickPocket(pockets)),
                        isLast: true,
                      ),
                    ],
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),
            PrimaryAdaptiveButton(
              onPressed: _isBusy
                  ? null
                  : _isRefused
                  ? _edit
                  : () => unawaited(_save()),
              child: Text(
                _isRefused
                    ? l10n.edit
                    : _isSpaceAccessRevoked
                    ? l10n.spaceAccessSaveToPersonal
                    : l10n.save,
              ),
            ),
            const SizedBox(height: 4),
            AdaptiveButton(
              onPressed: _isBusy ? null : () => unawaited(_discard()),
              style: AdaptiveButtonStyle.plain,
              label: l10n.pocketSaveReviewDiscard,
            ),
          ],
        ),
      ),
    );
  }
}

Map<String, dynamic> _decode(String payloadJson) {
  try {
    final decoded = jsonDecode(payloadJson);
    return decoded is Map ? Map<String, dynamic>.from(decoded) : const {};
  } catch (_) {
    return const {};
  }
}
