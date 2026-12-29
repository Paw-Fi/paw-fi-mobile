import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/app/router.dart';
import 'package:moneko/core/constants/deep_links.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/navigation/navigation_providers.dart';
import 'package:moneko/core/navigation/navigation_ready_provider.dart';
import 'package:moneko/core/navigation/pending_space_link.dart';
import 'package:moneko/core/notifications/notification_dedupe_store.dart';
import 'package:moneko/core/notifications/notification_intent.dart';
import 'package:moneko/core/notifications/notification_intent_resolver.dart';
import 'package:moneko/core/notifications/notification_pending_store.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/core/resources/lib/supabase.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/features/app_lock/presentation/app_lock_controller.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:moneko/features/home/presentation/state/home_page_command_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/households/presentation/widgets/budget_status_sheet.dart';
import 'package:moneko/features/households/presentation/widgets/household_invitation_sheet.dart';
import 'package:moneko/features/onboarding/data/onboarding_account_state.dart';
import 'package:moneko/features/onboarding/data/onboarding_preauth_draft_store.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_page_command_provider.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:moneko/features/utils/currency.dart';
import 'package:moneko/shared/widgets/transaction_details_sheet_router.dart';
import 'package:url_launcher/url_launcher.dart';

class NotificationDispatcher {
  NotificationDispatcher(
    this._ref, {
    NotificationIntentResolver? resolver,
    NotificationDedupeStore? dedupeStore,
    NotificationPendingStore? pendingStore,
    Future<bool> Function()? readinessOverride,
    String? Function()? userIdOverride,
    Future<void> Function(NotificationIntent intent)? executorOverride,
    Future<NotificationIntent> Function(NotificationIntent intent)?
        resolverOverride,
    ExpenseEntry? Function(String expenseId)? cacheLookupOverride,
    Future<ExpenseEntry?> Function(String expenseId)?
        directExpenseFetchOverride,
    void Function(ExpenseEntry expense)? cacheInjectionOverride,
    Future<ExpenseEntry?> Function(String expenseId, String userId)?
        rpcFetchOverride,
    Future<bool> Function(Uri uri, LaunchMode mode)?
        externalUrlLauncherOverride,
  })  : _resolver = resolver ?? NotificationIntentResolver(),
        _dedupeStore = dedupeStore ?? NotificationDedupeStore(),
        _pendingStore = pendingStore ?? NotificationPendingStore(),
        _readinessOverride = readinessOverride,
        _userIdOverride = userIdOverride,
        _executorOverride = executorOverride,
        _resolverOverride = resolverOverride,
        _cacheLookupOverride = cacheLookupOverride,
        _directExpenseFetchOverride = directExpenseFetchOverride,
        _cacheInjectionOverride = cacheInjectionOverride,
        _rpcFetchOverride = rpcFetchOverride,
        _externalUrlLauncher = externalUrlLauncherOverride ??
            ((uri, mode) => launchUrl(uri, mode: mode));

  final Ref? _ref;
  final NotificationIntentResolver _resolver;
  final NotificationDedupeStore _dedupeStore;
  final NotificationPendingStore _pendingStore;
  final Future<bool> Function()? _readinessOverride;
  final String? Function()? _userIdOverride;
  final Future<void> Function(NotificationIntent intent)? _executorOverride;
  final Future<NotificationIntent> Function(NotificationIntent intent)?
      _resolverOverride;
  final ExpenseEntry? Function(String expenseId)? _cacheLookupOverride;
  final Future<ExpenseEntry?> Function(String expenseId)?
      _directExpenseFetchOverride;
  final void Function(ExpenseEntry expense)? _cacheInjectionOverride;
  final Future<ExpenseEntry?> Function(String expenseId, String userId)?
      _rpcFetchOverride;
  final Future<bool> Function(Uri uri, LaunchMode mode) _externalUrlLauncher;

  final Queue<NotificationIntent> _queue = Queue<NotificationIntent>();
  bool _isProcessing = false;
  int _requestCounter = 0;

  Future<void> enqueueIntent(NotificationIntent intent,
      {String source = 'unknown'}) async {
    final ref = _ref;
    final link = spaceLinkFor(intent);
    if (ref != null && link != null) {
      final dedupeId = intent.dedupeId;
      if (dedupeId != null) {
        if (await _dedupeStore.hasHandled(dedupeId)) return;
        await _dedupeStore.markHandled(dedupeId);
      }
      // Kept on the device first: signing up, app lock or a restart may come
      // before the Space can open. The router moves on from here, except for
      // an invitation that a signed-in user sees over their current screen.
      await ref.read(pendingSpaceLinkProvider.notifier).open(link);
      await _showWaitingInvitation();
      return;
    }
    if (ref != null &&
        intent.action == NotificationIntentAction.openFileImport &&
        await _continueSetupWithImport(ref, intent)) {
      return;
    }
    _queue.add(intent);
    await _drainQueue();
  }

  /// The Space [intent] asks for when it is an invitation or a plain Space
  /// link. A notification about a Space opens for its signed-in recipient
  /// like any other notification.
  static PendingSpaceLink? spaceLinkFor(NotificationIntent intent) {
    if (intent.action ==
        NotificationIntentAction.openHouseholdInviteAcceptance) {
      final token = intent.inviteToken?.trim() ?? '';
      return token.isEmpty ? null : PendingSpaceLink.invite(token);
    }
    if (intent.action == NotificationIntentAction.openHouseholdDashboard &&
        intent.dedupeId == null) {
      final householdId = intent.householdId?.trim() ?? '';
      return householdId.isEmpty ? null : PendingSpaceLink.space(householdId);
    }
    return null;
  }

  /// An import link says what a new user came to do, so setup goes straight
  /// there. Returns false once someone has entered the app or already chose.
  ///
  /// Whether the account is new shows only after sign-in, so the link itself
  /// also waits: an account that has data opens the importer from it.
  Future<bool> _continueSetupWithImport(
      Ref ref, NotificationIntent intent) async {
    final userId = _currentUserId();
    final account = OnboardingAccountState(
        ref.read(sharedPreferencesProvider), userId ?? '');
    if (ref.read(previewModeProvider).isActive || account.hasEntered) {
      return false;
    }
    final store = ref.read(onboardingPreauthDraftStoreProvider);
    final draft = store.load();
    final isImportChosen = _isImportChosen(draft);
    if (account.isFirstActionDone ||
        (draft.intent.isNotEmpty && !isImportChosen)) {
      return false;
    }
    if (!account.isConfirmedNew) {
      await _forgetWaitingImport();
      await _pendingStore.add(intent);
    }
    if (isImportChosen) return true;
    await store.save(
      draft
          .withAnswer('first_action', OnboardingFirstAction.importTransactions)
          .copyWith(
            intent: OnboardingIntent.trackSpending,
            firstAction: OnboardingFirstAction.importTransactions,
            wantsStarterPockets: false,
          ),
    );
    await store.markPreauthCompleted();
    final context = rootNavigatorKey.currentContext;
    if (context != null && context.mounted) context.go('/splash');
    return true;
  }

  static bool _isImportChosen(OnboardingPreauthDraft draft) =>
      draft.intent == OnboardingIntent.trackSpending &&
      draft.firstAction == OnboardingFirstAction.importTransactions;

  /// Setup imports for an account that turned out to be new, so the waiting
  /// link has done its work.
  Future<void> settleImportForNewAccount() async {
    final store = _ref?.read(onboardingPreauthDraftStoreProvider);
    if (store != null && _isImportChosen(store.load())) {
      await _forgetWaitingImport();
    }
  }

  Future<void> _forgetWaitingImport() async {
    final pending = await _pendingStore.loadAll();
    if (!pending.any(_isImport)) return;
    await _pendingStore.clear();
    for (final intent in pending) {
      if (!_isImport(intent)) await _pendingStore.add(intent);
    }
  }

  static bool _isImport(NotificationIntent intent) =>
      intent.action == NotificationIntentAction.openFileImport;

  bool _isInvitationShown = false;

  Future<void> _showWaitingInvitation() async {
    final ref = _ref;
    if (ref == null || _isInvitationShown) return;
    while (true) {
      final link = ref.read(pendingSpaceLinkProvider);
      final userId = _currentUserId();
      final context = rootNavigatorKey.currentContext;
      if (link == null ||
          link.kind != PendingSpaceLinkKind.invite ||
          userId == null ||
          !OnboardingAccountState(ref.read(sharedPreferencesProvider), userId)
              .hasEntered ||
          !ref.read(navigationReadyProvider) ||
          ref.read(previewModeProvider).isActive ||
          ref.read(appLockControllerProvider).shouldBlockApp ||
          context == null ||
          !context.mounted) {
        return;
      }
      _isInvitationShown = true;
      try {
        final isDone =
            await showHouseholdInvitationSheet(context, token: link.value);
        if (!isDone) return;
        await ref.read(pendingSpaceLinkProvider.notifier).finish(link);
      } finally {
        _isInvitationShown = false;
      }
    }
  }

  Future<void> replayPendingIntents() async {
    final pending = await _pendingStore.loadAll();
    if (pending.isNotEmpty) {
      await _pendingStore.clear();
      for (final intent in pending) {
        _queue.add(intent);
      }
    }
    await _drainQueue();
    await _showWaitingInvitation();
  }

  @visibleForTesting
  Future<ExpenseEntry?> resolveExpenseForNotification({
    required String expenseId,
    required String userId,
  }) {
    return _findExpenseWithRetry(expenseId: expenseId, userId: userId);
  }

  Future<void> _drainQueue() async {
    if (_isProcessing) {
      return;
    }
    _isProcessing = true;

    try {
      while (_queue.isNotEmpty) {
        final isReady = await _awaitNavigationReady();
        if (!isReady) {
          break;
        }

        final intent = _queue.removeFirst();
        final dedupeId = intent.dedupeId;
        if (dedupeId != null && await _dedupeStore.hasHandled(dedupeId)) {
          continue;
        }

        final currentUserId = _currentUserId();
        if (intent.requiresAuth &&
            (currentUserId == null || currentUserId.isEmpty)) {
          await _pendingStore.add(intent);
          continue;
        }

        final resolved = _resolverOverride != null
            ? await _resolverOverride!(intent)
            : await _resolver.resolve(intent);

        await _execute(resolved);

        if (dedupeId != null) {
          await _dedupeStore.markHandled(dedupeId);
        }
      }
    } finally {
      _isProcessing = false;
    }
  }

  String? _currentUserId() {
    if (_userIdOverride != null) {
      return _userIdOverride!();
    }
    final user = _ref?.read(authProvider);
    if (user == null) {
      return null;
    }
    return user.uid.isEmpty ? null : user.uid;
  }

  Future<bool> _awaitNavigationReady() async {
    if (_readinessOverride != null) {
      return _readinessOverride!();
    }

    final timeoutAt = DateTime.now().add(const Duration(seconds: 8));
    while (DateTime.now().isBefore(timeoutAt)) {
      final ready = _ref?.read(navigationReadyProvider) ?? false;
      final navCtx = rootNavigatorKey.currentContext;
      if (ready && navCtx != null && navCtx.mounted) {
        return true;
      }
      await Future<void>.delayed(const Duration(milliseconds: 60));
    }
    return false;
  }

  Future<void> _execute(NotificationIntent intent) async {
    if (_executorOverride != null) {
      await _executorOverride!(intent);
      return;
    }

    switch (intent.action) {
      case NotificationIntentAction.openExpenseSheet:
        await _openExpenseSheet(intent);
        return;
      case NotificationIntentAction.openBudgetStatus:
        await _openBudgetStatus(intent);
        return;
      case NotificationIntentAction.openHouseholdDashboard:
        await _openHouseholdDashboard(intent);
        return;
      case NotificationIntentAction.openHouseholdInvites:
        await _openHouseholdInvites(intent);
        return;
      case NotificationIntentAction.openSettlementHistory:
        await _openSettlementHistory(intent);
        return;
      case NotificationIntentAction.openRecurringEditor:
      case NotificationIntentAction.openRecurringOccurrenceConfirmation:
        await _openRecurringEditor(intent);
        return;
      case NotificationIntentAction.openRecurringPage:
        await _openRecurringPage(intent);
        return;
      case NotificationIntentAction.openLogExpenseQuickEntry:
        await _openLogExpenseDrawer(intent);
        return;
      case NotificationIntentAction.openFileImport:
        await _ensureDashboard();
        final context = rootNavigatorKey.currentContext;
        if (context != null && context.mounted) context.push('/import');
        return;
      case NotificationIntentAction.openImportReview:
        await _openImportReview(intent);
        return;
      case NotificationIntentAction.openBankConnections:
        await _openBankConnections(intent);
        return;
      case NotificationIntentAction.openPocketsPage:
        await _openPocketsPage(intent);
        return;
      case NotificationIntentAction.openInsightsPage:
        await _openInsightsPage(intent);
        return;
      case NotificationIntentAction.openExternalPricingPage:
        await _openExternalPricingPage(intent);
        return;
      // Never queued: see [spaceLinkFor].
      case NotificationIntentAction.openHouseholdInviteAcceptance:
      case NotificationIntentAction.unknown:
        return;
    }
  }

  Future<void> _openExternalPricingPage(NotificationIntent intent) async {
    final uri = Uri.tryParse(intent.externalUrl ?? '');
    if (uri == null || !DeepLinks.isPricingPage(uri)) {
      return;
    }

    final launched = await _externalUrlLauncher(
      uri,
      LaunchMode.externalApplication,
    );
    if (!launched) {
      await _externalUrlLauncher(uri, LaunchMode.inAppBrowserView);
    }
  }

  Future<void> _ensureDashboard() async {
    final context = rootNavigatorKey.currentContext;
    if (context == null || !context.mounted) {
      return;
    }
    context.go('/dashboard');
  }

  Future<void> _selectHouseholdIfNeeded(String? householdId) async {
    if (householdId == null || householdId.isEmpty) {
      return;
    }
    _ref?.read(viewModeProvider.notifier).setMode(ViewMode.household);
    await _ref
        ?.read(selectedHouseholdProvider.notifier)
        .selectHousehold(householdId);
  }

  Future<void> _openExpenseSheet(NotificationIntent intent) async {
    await _ensureDashboard();
    await _selectHouseholdIfNeeded(intent.householdId);
    _ref?.read(mainShellTabIndexProvider.notifier).state = 0;

    final user = _ref?.read(authProvider);
    if (user == null) {
      return;
    }

    final context = rootNavigatorKey.currentContext;
    if (context == null || !context.mounted) {
      return;
    }

    final expenseId = intent.expenseId;
    if (expenseId == null || expenseId.isEmpty) {
      if (intent.householdId != null && intent.householdId!.isNotEmpty) {
        await _openHouseholdDashboard(intent);
      }
      return;
    }

    await _ensureValidSession();

    final expense = await _findExpenseWithRetry(
      expenseId: expenseId,
      userId: user.uid,
    );

    final currentContext = rootNavigatorKey.currentContext;
    if (currentContext == null || !currentContext.mounted) {
      return;
    }

    if (expense == null) {
      if (intent.eventType == 'expense_deleted') {
        AppToast.info(currentContext, currentContext.l10n.errorTransactionGone);
      } else {
        AppToast.info(currentContext, currentContext.l10n.errorTransactionGone);
      }
      return;
    }

    if (user.uid.isNotEmpty) {
      unawaited(
        _ref
            ?.read(analyticsProvider.notifier)
            .loadData(user.uid, forceReload: true),
      );
    }

    final recurringScopeId = _normalizedHouseholdId(expense.householdId);
    final recurringNotifier =
        _ref?.read(recurringTransactionsProvider(recurringScopeId).notifier);
    var recurringState = _ref?.read(recurringTransactionsProvider(
      recurringScopeId,
    ));
    if (recurringState?.data.valueOrNull == null && recurringNotifier != null) {
      await recurringNotifier.loadRecurringTransactions(user.uid);
      recurringState = _ref?.read(recurringTransactionsProvider(
        recurringScopeId,
      ));
    }
    final recurringTransactions =
        recurringState?.data.valueOrNull ?? const <RecurringTransaction>[];
    final recurringTransactionsById = <String, RecurringTransaction>{
      for (final transaction in recurringTransactions)
        transaction.id: transaction,
    };
    final occurrenceResolution = await _resolveNotificationOccurrence(
      userId: user.uid,
      householdId: recurringScopeId,
      expense: expense,
      recurringTransactions: recurringTransactions,
    );

    if (!currentContext.mounted) {
      return;
    }
    await showTransactionDetailsSheet(
      currentContext,
      expense: expense,
      recurringTransactionsById: recurringTransactionsById,
      recurringOccurrence:
          occurrenceResolution.occurrencesByActualTransactionId[expense.id],
      recurringIdForOccurrence:
          occurrenceResolution.recurringIdsByActualTransactionId[expense.id],
    );
  }

  String? _normalizedHouseholdId(String? householdId) {
    final normalized = householdId?.trim();
    return normalized == null || normalized.isEmpty ? null : normalized;
  }

  Future<RecurringOccurrenceProjectionResolution>
      _resolveNotificationOccurrence({
    required String userId,
    required String? householdId,
    required ExpenseEntry expense,
    required List<RecurringTransaction> recurringTransactions,
  }) async {
    // The direct notification lookup can return an older cached row without
    // recurring provenance. Resolve the ledger for that occurrence date before
    // routing so it cannot fall through to the ordinary transaction editor.
    if (userId.isEmpty ||
        recurringTransactions.isEmpty ||
        expense.parentRecurringId?.trim().isNotEmpty == true) {
      return const RecurringOccurrenceProjectionResolution();
    }
    final occurrenceDate = expense.scheduledOccurrenceDate ?? expense.date;
    final dateOnly = DateTime(
      occurrenceDate.year,
      occurrenceDate.month,
      occurrenceDate.day,
    );
    final query = RecurringOccurrenceProjectionResolutionQuery(
      userId: userId,
      householdId: householdId,
      startDate: dateOnly,
      endDate: dateOnly,
    );
    return loadRecurringOccurrenceProjectionResolution(
      query: query,
      recurringTransactions: recurringTransactions,
      loadOccurrences: (timelineQuery) =>
          _ref?.read(
              recurringOccurrenceTimelineProvider(timelineQuery).future) ??
          Future.value(const <RecurringOccurrenceTimelineItem>[]),
    );
  }

  Future<ExpenseEntry?> _findExpenseWithRetry({
    required String expenseId,
    required String userId,
  }) async {
    if (userId.isEmpty) {
      return null;
    }

    final fromCache = _findExpenseInAnalyticsCache(expenseId);
    if (fromCache != null) {
      return fromCache;
    }

    final fromDevice = await _findExpenseOnDevice(expenseId);
    if (fromDevice != null) {
      return fromDevice;
    }

    final directFetch = await _fetchExpenseDirectly(expenseId);
    if (directFetch != null) {
      _injectIntoCache(directFetch);
      return directFetch;
    }

    final rpcFetch = await _fetchExpenseViaRpc(expenseId, userId);
    if (rpcFetch != null) {
      _injectIntoCache(rpcFetch);
      return rpcFetch;
    }

    await _ensureValidSession();

    final retryDirectFetch = await _fetchExpenseDirectly(expenseId);
    if (retryDirectFetch != null) {
      _injectIntoCache(retryDirectFetch);
      return retryDirectFetch;
    }

    return null;
  }

  Future<ExpenseEntry?> _fetchExpenseViaRpc(
      String expenseId, String userId) async {
    if (_rpcFetchOverride != null) {
      return _rpcFetchOverride!(expenseId, userId);
    }

    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final rpcResponse = await supabase.rpc(
          'get_user_expense_by_id_v2',
          params: {
            'p_user_id': userId,
            'p_expense_id': expenseId,
          },
        );

        if (rpcResponse is Map<String, dynamic>) {
          return ExpenseEntry.fromJson(rpcResponse);
        }

        if (attempt < 1) {
          await Future<void>.delayed(const Duration(seconds: 1));
          await _ensureValidSession();
        }
      } catch (e) {
        if (attempt < 1) {
          await Future<void>.delayed(const Duration(seconds: 1));
          await _ensureValidSession();
        }
      }
    }

    return null;
  }

  void _injectIntoCache(ExpenseEntry expense) {
    if (_cacheInjectionOverride != null) {
      _cacheInjectionOverride!(expense);
    } else {
      _ref?.read(analyticsProvider.notifier).addOptimisticTransaction(expense);
      final notifier =
          _ref?.read(transactionsFeedRefreshSignalProvider.notifier);
      if (notifier != null) {
        notifier.state += 1;
      }
    }
  }

  ExpenseEntry? _findExpenseInAnalyticsCache(String expenseId) {
    if (_cacheLookupOverride != null) {
      return _cacheLookupOverride!(expenseId);
    }

    final analytics = _ref?.read(analyticsProvider);
    if (analytics == null) {
      return null;
    }

    for (final entry in analytics.pendingExpenses) {
      if (entry.id == expenseId) {
        return entry;
      }
    }

    return null;
  }

  /// The row as SQLite holds it. The analytics state keeps only rows that
  /// are not confirmed yet, so a synced row is found here.
  Future<ExpenseEntry?> _findExpenseOnDevice(String expenseId) async {
    final ref = _ref;
    if (ref == null) {
      return null;
    }

    try {
      final database = await ref.read(localDatabaseProvider.future);
      return await database.getTransactionByIdOrClientRecordId(
        expenseId,
        visibleOnly: true,
      );
    } catch (_) {
      return null;
    }
  }

  Future<ExpenseEntry?> _fetchExpenseDirectly(String expenseId) async {
    if (_directExpenseFetchOverride != null) {
      return _directExpenseFetchOverride!(expenseId);
    }

    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final response = await supabase
            .from('expenses')
            .select(
                'id,contact_id,user_id,date,amount_cents,currency,category,category_icon_key,created_at,raw_text,merchant,merchant_id,merchant_structured_name,merchants(domain, logo_identifier),breakdown,receipt_image_url,household_id,split_group_id,parent_recurring_id,scheduled_occurrence_date,recurring_confirmed_at,recurring_confirmation_source,account_id,type,is_recurring')
            .eq('id', expenseId)
            .isFilter('deleted_at', null)
            .maybeSingle();

        if (response != null) {
          return ExpenseEntry.fromJson(response);
        }

        if (attempt < 1) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
      } catch (e) {
        if (attempt < 1) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
      }
    }

    return null;
  }

  Future<void> _ensureValidSession() async {
    try {
      await supabase.auth.refreshSession();
    } catch (_) {
      // Non-blocking: session refresh failure is not fatal.
    }
  }

  Future<void> _openBudgetStatus(NotificationIntent intent) async {
    await _ensureDashboard();
    await _selectHouseholdIfNeeded(intent.householdId);
    _ref?.read(mainShellTabIndexProvider.notifier).state = 0;

    final context = rootNavigatorKey.currentContext;
    if (context == null || !context.mounted) {
      return;
    }

    final spentCents =
        int.tryParse(intent.args['spent_cents']?.toString() ?? '0') ?? 0;
    final budgetCents =
        int.tryParse(intent.args['budget_cents']?.toString() ?? '0') ?? 0;
    final percent = intent.args['percentage_used']?.toString() ?? '0';
    final budgetName =
        intent.args['budget_name']?.toString() ?? context.l10n.budget;

    final detail = '${formatAmount(spentCents / 100)} / '
        '${formatAmount(budgetCents / 100)} ($percent%)';

    await showBudgetStatusSheet(
      context,
      title: budgetName,
      status:
          intent.eventType == 'budget_alert'
              ? context.l10n.overBudget
              : context.l10n.budgetWarning,
      detail: detail,
      onViewBudget: () {
        _ref?.read(mainShellTabIndexProvider.notifier).state = 2;
      },
      onOpenHousehold: () {
        _openHouseholdDashboard(intent);
      },
    );
  }

  Future<void> _openHouseholdDashboard(NotificationIntent intent) async {
    await _ensureDashboard();
    await _selectHouseholdIfNeeded(intent.householdId);
    _ref?.read(mainShellTabIndexProvider.notifier).state = 0;

    final context = rootNavigatorKey.currentContext;
    if (context == null || !context.mounted) {
      return;
    }

    // Says why the tap opens the Space and not the transaction.
    if (intent.eventType == 'expense_deleted') {
      AppToast.info(context, context.l10n.transactionDeleted);
    }
  }

  Future<void> _openHouseholdInvites(NotificationIntent intent) async {
    await _ensureDashboard();
    await _selectHouseholdIfNeeded(intent.householdId);

    final context = rootNavigatorKey.currentContext;
    if (context == null || !context.mounted) {
      return;
    }

    final householdId = intent.householdId;
    if (householdId == null || householdId.isEmpty) {
      return;
    }
    context.push('/households/$householdId/invites');
  }

  Future<void> _openSettlementHistory(NotificationIntent intent) async {
    await _ensureDashboard();
    await _selectHouseholdIfNeeded(intent.householdId);

    final context = rootNavigatorKey.currentContext;
    if (context == null || !context.mounted) {
      return;
    }

    final householdId = intent.householdId;
    if (householdId == null || householdId.isEmpty) {
      return;
    }
    context.push('/households/$householdId/settlements');
  }

  Future<void> _openImportReview(NotificationIntent intent) async {
    await _ensureDashboard();
    final context = rootNavigatorKey.currentContext;
    final reviewId = intent.reviewId;
    if (context == null || !context.mounted || reviewId == null) return;
    context.push('/import-review/$reviewId');
  }

  /// Lists the banks of every Space, so none has to be selected first.
  Future<void> _openBankConnections(NotificationIntent intent) async {
    await _ensureDashboard();
    final context = rootNavigatorKey.currentContext;
    if (context == null || !context.mounted) return;
    context.push(
      Uri(
        path: '/bank-connections',
        queryParameters: {
          if (intent.connectionId != null)
            'connection_id': intent.connectionId!,
        },
      ).toString(),
    );
  }

  Future<void> _openRecurringEditor(NotificationIntent intent) async {
    await _ensureDashboard();
    await _selectHouseholdIfNeeded(intent.householdId);

    final recurringId = intent.recurringId;
    if (recurringId == null || recurringId.isEmpty) {
      return;
    }

    _ref?.read(mainShellTabIndexProvider.notifier).state = 1;
    _requestCounter += 1;
    _ref?.read(recurringPageCommandProvider.notifier).state =
        RecurringPageCommand(
      recurringId: recurringId,
      recurringType: intent.recurringType,
      scheduledOccurrenceDate: intent.scheduledOccurrenceDate,
      requestId: _requestCounter,
    );
  }

  Future<void> _openRecurringPage(NotificationIntent intent) async {
    await _ensureDashboard();
    // A push is about payments of any kind, in Personal if it names no Space.
    // A plain link, as from the widget, keeps what is open.
    if (intent.eventType != null) {
      if (intent.householdId == null) {
        _ref?.read(viewModeProvider.notifier).setPersonalMode();
      }
      _requestCounter += 1;
      _ref?.read(recurringPageCommandProvider.notifier).state =
          RecurringPageCommand(recurringId: null, requestId: _requestCounter);
    }
    await _selectHouseholdIfNeeded(intent.householdId);
    _ref?.read(mainShellTabIndexProvider.notifier).state = 1;
    // Changing the tab ends such a visit, so this comes last.
    _ref?.read(recurringPushVisitProvider.notifier).state =
        intent.currencies.isEmpty
            ? null
            : RecurringPushVisit(
                householdId: intent.householdId,
                currencies: intent.currencies,
              );
  }

  Future<void> _openLogExpenseDrawer(NotificationIntent intent) async {
    await _ensureDashboard();
    await _selectHouseholdIfNeeded(intent.householdId);

    _ref?.read(mainShellTabIndexProvider.notifier).state = 0;
    _requestCounter += 1;
    _ref?.read(homePageCommandProvider.notifier).state = HomePageCommand(
        HomePageCommandType.showLogExpenseDrawer,
        requestId: _requestCounter);
  }

  Future<void> _openPocketsPage(NotificationIntent intent) async {
    await _ensureDashboard();
    await _selectHouseholdIfNeeded(intent.householdId);
    _ref?.read(mainShellTabIndexProvider.notifier).state = 2;
  }

  Future<void> _openInsightsPage(NotificationIntent intent) async {
    await _ensureDashboard();
    await _selectHouseholdIfNeeded(intent.householdId);
    _ref?.read(mainShellTabIndexProvider.notifier).state = 4;
  }
}

final notificationDispatcherProvider = Provider<NotificationDispatcher>((ref) {
  return NotificationDispatcher(ref);
});
