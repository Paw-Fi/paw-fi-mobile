import 'dart:async';

import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/app/locale_provider.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/state.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/import/data/file_import_jobs.dart';
import 'package:moneko/features/import/domain/import_source_app.dart';
import 'package:moneko/features/import/presentation/state/import_wizard_state.dart';
import 'package:moneko/features/privacy/presentation/ai_processing_consent_dialog.dart';

class BackgroundFileImport extends ConsumerStatefulWidget {
  const BackgroundFileImport(
      {super.key,
      required this.state,
      required this.personalOnly,
      this.source});
  final ImportWizardState state;
  final bool personalOnly;
  final ImportSourceApp? source;
  @override
  ConsumerState<BackgroundFileImport> createState() =>
      _BackgroundFileImportState();
}

class _BackgroundFileImportState extends ConsumerState<BackgroundFileImport> {
  bool uploading = false;
  int? uploadPercent;
  String? message;
  Future<void> pick([FileImportJob? interrupted]) async {
    if (uploading) return;
    final uid = ref.read(authProvider).uid;
    final settings = widget.state;
    final personalOnly = widget.personalOnly;
    final currency = ref.read(homeFilterProvider).selectedCurrency ??
        ref.read(analyticsProvider).preferredCurrency;
    if (currency == null || currency.trim().isEmpty) {
      // Never assume a currency: the user chooses one first.
      setState(() => message =
          context.l10n.importBackgroundChooseCurrency);
      return;
    }
    final language =
        (ref.read(localeProvider) ?? Localizations.localeOf(context))
            .toLanguageTag();
    final chooseFile = context.l10n.importBackgroundChooseFile;
    final service = ref.read(fileImportJobsProvider);
    setState(() {
      uploading = true;
      uploadPercent = null;
      message = null;
    });
    try {
      final file = await FilePickerPlatform.instance.pickFile(
          type: FileType.custom,
          allowedExtensions: interrupted == null
              ? (widget.source == null
                  ? supportedImportExtensions
                  : importSourceSpecFor(widget.source!).allowedExtensions)
              : [interrupted['format'] as String]);
      if (file == null) return;
      final format = file.extension?.toLowerCase() ?? '';
      final maxMB = format == 'pdf' ? 20 : 50;
      final fileSize = await file.length();
      if (fileSize != null &&
          (fileSize <= 0 || fileSize > maxMB * 1024 * 1024)) {
        throw FormatException(chooseFile(maxMB));
      }
      if (!mounted || uid != ref.read(authProvider).uid) return;
      final bytes = await file.readAsBytes();
      if (!mounted || uid != ref.read(authProvider).uid) return;
      if (bytes.isEmpty || bytes.length > maxMB * 1024 * 1024) {
        throw FormatException(chooseFile(maxMB));
      }
      // AI reads a PDF.
      if (format == 'pdf' &&
          (!await ensureAiProcessingConsent(context, ref) ||
              !mounted ||
              uid != ref.read(authProvider).uid)) {
        return;
      }
      final status = await service.upload(
          userId: uid,
          name: file.name,
          format: format,
          bytes: bytes,
          householdId: personalOnly ? null : settings.targetHouseholdId,
          portfolio: !personalOnly && settings.targetIsPortfolio,
          accountId: settings.targetAccountId,
          accountCurrency: settings.targetAccountCurrency,
          currency: currency,
          language: language,
          preferredTimezone: ref.read(appPreferredTimezoneProvider),
          interrupted: interrupted,
          progress: (sent, total) {
            if (mounted && uid == ref.read(authProvider).uid) {
              setState(() => uploadPercent = (100 * sent / total).floor());
            }
          });
      if (!mounted || uid != ref.read(authProvider).uid) return;
      ref.invalidate(fileImportHistoryProvider(uid));
      AppToast.success(
          context,
          switch (status) {
            'completed' => context.l10n.importBackgroundAlreadyImported,
            'failed' => context.l10n.importBackgroundNeedsAttention,
            _ => context.l10n.importBackgroundAccepted
          });
    } catch (e) {
      if (mounted && uid == ref.read(authProvider).uid) {
        setState(() => message = e is FormatException
            ? e.message
            : e is PostgrestException &&
                    e.message.startsWith('Background import is unavailable')
                ? e.message
                : context.l10n.importBackgroundUnconfirmed);
      }
    } finally {
      if (mounted) setState(() => uploading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final uid = ref.watch(authProvider.select((user) => user.uid));
    ref.listen(fileImportHistoryProvider(uid), (previous, next) {
      final rows = next.valueOrNull;
      final old = previous?.valueOrNull;
      if (rows != null &&
          rows.any((row) =>
              row['status'] == 'completed' &&
              !(old ?? const []).any((before) =>
                  before['id'] == row['id'] &&
                  before['status'] == 'completed'))) {
        // The server saved the rows: they are fetched before the lists refresh,
        // as after an import review.
        unawaited(ref.read(serverSavedRowsPullProvider)());
      }
    });
    final history = ref.watch(fileImportHistoryProvider(uid));
    final scope = ref.watch(householdScopeProvider);
    final destination =
        widget.personalOnly || widget.state.targetHouseholdId == null
            ? context.l10n.personal
            : scope.selected.household?.name ?? context.l10n.importBackgroundSelectedSpace;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      FilledButton.icon(
          onPressed: uploading ? null : () => pick(),
          icon: const Icon(Icons.cloud_upload_outlined),
          label: Text(uploading
              ? (uploadPercent == null
                  ? context.l10n.importBackgroundUploading
                  : context.l10n
                      .importBackgroundUploadingPercent('$uploadPercent'))
              : context.l10n.importBackgroundAction)),
      Text(
          context.l10n.importBackgroundHint(destination)),
      if (message != null)
        Text(message!,
            style: TextStyle(color: Theme.of(context).colorScheme.error)),
      ...history.when(
          data: (rows) => [
                for (final row in rows)
                  ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(row['file_name'] as String),
                      subtitle: Text(switch (row['status']) {
                        'uploading' =>
                          context.l10n.importBackgroundUploadPending,
                        'queued' =>
                          context.l10n.importBackgroundQueued,
                        'processing' => row['total'] == null
                            ? context.l10n.importBackgroundProcessing
                            : context.l10n.importBackgroundProgress(
                                '${row['processed']}', '${row['total']}'),
                        'completed' =>
                          context.l10n.importBackgroundResult(
                              '${row['imported']}', '${row['skipped']}'),
                        'failed' when row['files_removed'] == true =>
                          '${context.l10n.failed} · ${context.l10n.importBackgroundFileExpired}',
                        _ =>
                          "${context.l10n.failed} · ${row['error_message'] ?? context.l10n.importBackgroundCheckFile}"
                      }),
                      trailing: row['status'] == 'uploading'
                          ? TextButton(
                              onPressed: uploading ? null : () => pick(row),
                              child: Text(context.l10n.retry))
                          : row['retryable'] == true &&
                                  row['files_removed'] != true
                              ? TextButton(
                                  onPressed: () async {
                                    if (row['format'] == 'pdf' &&
                                        (!await ensureAiProcessingConsent(
                                                context, ref) ||
                                            !mounted)) {
                                      return;
                                    }
                                    try {
                                      await ref
                                          .read(fileImportJobsProvider)
                                          .retry(row['id'] as String);
                                      if (mounted) {
                                        ref.invalidate(
                                            fileImportHistoryProvider(uid));
                                      }
                                    } catch (_) {
                                      if (context.mounted) {
                                        AppToast.error(context,
                                            context.l10n.importBackgroundRestartFailed);
                                      }
                                    }
                                  },
                                  child: Text(context.l10n.retry))
                              : null)
              ],
          loading: () => const <Widget>[],
          error: (_, __) => [
                TextButton(
                    onPressed: () =>
                        ref.invalidate(fileImportHistoryProvider(uid)),
                    child: Text(context.l10n.importBackgroundReload))
              ]),
    ]);
  }
}
