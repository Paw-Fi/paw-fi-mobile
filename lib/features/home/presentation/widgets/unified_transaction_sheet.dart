// Unified transaction detail/confirmation sheet
// Handles BOTH existing expenses (ExpenseEntry) and new expenses (ParsedExpense)
// Always shows household sharing option

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/core.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:path_provider/path_provider.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/theme/widget_text_styles.dart';
import 'package:moneko/core/utils/calendar_days.dart';
import 'package:moneko/features/bank_payments/domain/bank_payment_kind.dart';
import 'package:moneko/features/bank_payments/presentation/bank_payment_l10n.dart';
import 'package:moneko/features/bank_payments/presentation/providers/bank_payment_questions_provider.dart';
import 'package:moneko/features/bank_payments/presentation/providers/stored_transaction_provider.dart';
import 'package:moneko/features/bank_payments/presentation/widgets/bank_payment_kind_sheet.dart';
import 'package:moneko/features/bank_payments/presentation/widgets/bank_payment_match_row.dart';
import 'package:moneko/features/income/domain/models/income_entry.dart';
import 'package:moneko/features/income/presentation/providers/income_providers.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/models/transaction_update_projection.dart';
import 'package:moneko/features/pockets/presentation/widgets/transaction_pocket_membership_section.dart';
import 'package:moneko/features/home/presentation/models/parsed_expense.dart';
import 'package:moneko/features/home/presentation/state/ai_quick_log.dart';
import 'package:moneko/features/home/presentation/models/user_contact.dart';
import 'package:moneko/features/home/presentation/state/transaction_edit_notifier.dart';
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';
import 'package:moneko/features/home/presentation/state/dashboard_user_context_provider.dart';
import 'package:moneko/features/home/presentation/state/expense_save_providers.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:moneko/features/home/presentation/state/user_categories_provider.dart';
import 'package:moneko/features/home/presentation/utils/payer_resolver.dart';
import 'package:moneko/features/home/presentation/utils/transaction_edit_intent.dart';
import 'package:moneko/features/home/presentation/widgets/custom_split_config_codec.dart';
import 'package:moneko/features/home/presentation/widgets/custom_split_sheet.dart';
import 'package:moneko/features/home/presentation/widgets/remember_category_prompt.dart';
import 'package:moneko/features/home/presentation/widgets/transaction_receipt_image.dart';
import 'package:moneko/features/home/presentation/constants/category_constants.dart';
import 'package:moneko/features/home/presentation/widgets/ai_input_target.dart';
import 'package:moneko/features/home/presentation/widgets/ai_input_target_selector.dart';
import 'package:moneko/features/pockets/presentation/constants/pocket_icon_constants.dart';
import 'package:moneko/features/pockets/presentation/constants/pocket_style_constants.dart';
import 'package:moneko/features/utils/currency.dart';
import 'package:moneko/features/utils/number_format_utils.dart';
import 'package:moneko/shared/widgets/destructive_text_button.dart';
import 'package:moneko/features/households/presentation/providers/household_optimistic_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/space_transaction_permissions_provider.dart';
import 'package:moneko/features/households/presentation/utils/space_default_split.dart';
import 'package:moneko/features/households/presentation/utils/optimistic_split_group_builder.dart';
import 'package:moneko/features/households/presentation/utils/household_split_update_intent.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/core/utils/intl_locale.dart';
import 'package:moneko/core/utils/image_picker_guard.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/core/utils/money_parser.dart';

import 'package:moneko/core/ui/notifications/app_toast.dart';

import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/households/domain/entities/expense_split.dart'
    as household_split;
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/ui/widgets/transaction_category_picker.dart';
import 'package:moneko/core/ui/widgets/transaction_currency_picker.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/core/ui/widgets/transaction_selection_sheet.dart';
import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:moneko/shared/widgets/calculator_keypad.dart';
import 'package:moneko/shared/widgets/moneko_alert_dialog.dart';
import 'package:moneko/shared/widgets/moneko_input.dart';
import 'package:moneko/shared/widgets/moneko_disclosure_row.dart';
import 'package:moneko/shared/widgets/blocking_processing_dialog.dart';
import 'package:moneko/shared/widgets/moneko_action_sheet.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:moneko/shared/widgets/merchant_entry_sheet.dart';
import 'package:moneko/shared/widgets/merchant_logo.dart';
import 'package:moneko/features/home/presentation/pages/merchant_selection_page.dart';
import 'package:moneko/features/home/presentation/pages/merchant_bulk_update_page.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';

/// Format date with relative terms
String _formatRelativeDate(DateTime date, DateTime now, BuildContext context) {
  final today = DateTime(now.year, now.month, now.day);
  final yesterday = calendarDay(today, -1);
  final dateOnly = DateTime(date.year, date.month, date.day);
  final localeName = intlSafeLocaleName(Localizations.localeOf(context));

  if (dateOnly == today) {
    return context.l10n.today;
  } else if (dateOnly == yesterday) {
    return context.l10n.yesterday;
  } else if (dateOnly.isAfter(calendarDay(today, -7))) {
    // Use localized date formatter for day names
    return DateFormat.EEEE(localeName).format(dateOnly);
  } else {
    // Use localized date formatter for full date
    return DateFormat.yMMMMd(localeName).format(dateOnly);
  }
}

class _AccountOption {
  final ActiveWalletType type;
  final String? householdId;
  final String label;
  final bool isPortfolio;

  const _AccountOption({
    required this.type,
    required this.label,
    this.householdId,
    this.isPortfolio = false,
  });

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! _AccountOption) return false;
    return type == other.type && householdId == other.householdId;
  }

  @override
  int get hashCode => Object.hash(type, householdId);
}

class _AccountTarget {
  final String? householdId;
  final bool isPortfolio;

  const _AccountTarget({required this.householdId, required this.isPortfolio});
}

enum _ReceiptPhotoSource { camera, gallery, cancel }

/// Shows unified transaction sheet
/// For existing expenses: shows details with option to change sharing
/// For new expenses: shows confirmation with option to choose sharing
Future<bool?> showUnifiedTransactionSheet(
  BuildContext context, {
  ExpenseEntry? existingExpense,
  ParsedExpense? newExpense,
  UserContact? contact,
  String? localImagePath,
  AiInputPocketContext? pocketContext,
  HeldTransactionSave? heldSave,
}) {
  assert(
    existingExpense != null || newExpense != null,
    'Must provide either existingExpense or newExpense',
  );

  return showModalBottomSheet<bool>(
    context: context,
    barrierColor: Theme.of(context).colorScheme.scrim.withValues(alpha: 0.5),
    enableDrag: true,
    useSafeArea: true,
    isScrollControlled: true,
    isDismissible: true,
    builder: (context) => _UnifiedTransactionSheetV2(
      existingExpense: existingExpense,
      newExpense: newExpense,
      contact: contact,
      localImagePath: localImagePath,
      pocketContext: pocketContext,
      heldSave: heldSave,
    ),
  );
}

/// A refused new entry and its local row, which has any later offline edit.
typedef HeldTransactionSave = ({
  LocalMutationOutboxData mutation,
  ExpenseEntry entry,
});

/// Opens a save the server refused in the entry form, as last entered.
/// Saving corrects the held entry in place, under the same save key.
Future<void> showHeldTransactionSheet(
  BuildContext context,
  LocalMutationOutboxData mutation,
) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final database = await container.read(localDatabaseProvider.future);
  final entry = await database.getTransactionByIdOrClientRecordId(
    mutation.entityId,
  );
  if (entry == null || !context.mounted) return;
  final payload = jsonDecode(mutation.payloadJson) as Map<String, dynamic>;
  final body = payload['requestBody'] as Map<String, dynamic>;
  final currency = entry.currency ?? body['currency'] as String;
  final savedAt = toEffectiveWallTime(
    utcOrLocalInstant: entry.createdAt,
    preferredTimezone: container.read(appPreferredTimezoneProvider),
  );
  await showUnifiedTransactionSheet(
    context,
    heldSave: (mutation: mutation, entry: entry),
    localImagePath:
        entry.localReceiptImagePath ??
        payload['localReceiptImagePath'] as String?,
    newExpense: ParsedExpense(
      isIncome: payload['functionName'] == 'save-income',
      amount: entry.amountCents / 100,
      category: entry.category ?? body['category'] as String,
      categoryIconKey: entry.categoryIconKey,
      currency: currency,
      currencySymbol: resolveCurrencySymbol(currency),
      currencyIsFallback:
          body['currencyIsFallback'] == true && currency == body['currency'],
      date: entry.date,
      transactionTime: DateFormat('HH:mm:ss', 'en').format(savedAt),
      description: entry.rawText,
      merchant: entry.merchant,
      merchantId: entry.merchantId,
      merchantDomain: entry.merchantDomain,
      merchantStructuredName: entry.merchantStructuredName,
      merchantAutoResolutionBlocked:
          body['merchantAutoResolutionBlocked'] == true,
      merchantEvidenceDescriptor: body['merchantEvidenceDescriptor'] as String?,
      merchantEvidenceAllowsStructuredLearning:
          body['merchantEvidenceAllowStructured'] == true,
      breakdown: entry.breakdown,
      payerUserId: body['payerUserId'] as String?,
    ),
  );
}

class _UnifiedTransactionSheetV2 extends ConsumerStatefulWidget {
  final ExpenseEntry? existingExpense;
  final ParsedExpense? newExpense;
  final UserContact? contact;
  final String? localImagePath;

  /// New entry started from a Pocket: its Space and the Pocket are fixed.
  final AiInputPocketContext? pocketContext;

  /// A refused new entry this sheet corrects in place.
  final HeldTransactionSave? heldSave;

  const _UnifiedTransactionSheetV2({
    this.existingExpense,
    this.newExpense,
    this.contact,
    this.localImagePath,
    this.pocketContext,
    this.heldSave,
  });

  @override
  ConsumerState<_UnifiedTransactionSheetV2> createState() =>
      _UnifiedTransactionSheetV2State();
}

class _UnifiedTransactionSheetV2State
    extends ConsumerState<_UnifiedTransactionSheetV2> {
  final ImagePicker _imagePicker = ImagePicker();
  TextEditingController? _merchantSearchController;
  bool _isSaving = false;
  bool _isDeleting = false;
  String? _localImagePath; // Track locally captured image for existing expenses
  final timeFormat = DateFormat('HH:mm');
  bool _isSharedWithHousehold = false;
  ActiveWalletType _selectedAccountType = ActiveWalletType.personal;
  String? _selectedAccountHouseholdId;
  ActiveWalletType _lastNonHouseholdAccountType = ActiveWalletType.personal;
  String? _lastNonHouseholdHouseholdId;

  /// The zone the shown date and time are in, and the only one this sheet
  /// converts with, so a saved date and time never mix two zones.
  String? _entryTimezone;

  /// New entries only: today's date the sheet opened on. Null when the entry
  /// came with a date of its own.
  DateTime? _defaultDate;
  bool _hasEditedDate = false;
  TimeOfDay _selectedTime = TimeOfDay.now();
  int _selectedTimeSecond = 0;
  bool _hasExplicitTransactionTime = false;
  SplitType? _customSplitType;
  List<MemberSplit>? _customSplits;
  String? _initialSplitSignature;

  /// The stored split those parts are from, with the parts of everyone in it.
  household_split.ExpenseSplitGroup? _storedSplit;
  bool _hasEditedSplit = false;
  bool _isLoadingMembers = false;
  String? _membersError;
  List<HouseholdMember>? _householdMembers;
  String? _selectedPayerUserId;
  bool _hasManuallyChangedPayer = false;
  String? _resolvedSplitGroupId;

  /// What this device's changes that still wait to be sent make of the split,
  /// read when nothing else here knows it, as after a restart. Without a split
  /// the entry stays unsplit, whatever is stored.
  ({household_split.ExpenseSplitGroup? split})? _waitingSplit;
  bool _isSplitUnreadable = false;
  bool _hasCheckedSplitGroup = false;
  bool _isResolvingExistingSplit = false;
  bool _isCreatingSplitForUnsplitExpense = false;

  // Existing expenses moved into another shared Space only.
  /// The Space's split settings, read again for the move.
  Household? _moveTarget;

  /// Who paid the split the expense had before the move.
  String? _previousSplitPayerUserId;

  /// Its Space was read and has no split of it.
  bool _hasNoPreviousSplit = false;

  /// The amount the default split was shown for when the user changed it; null
  /// while the server's default applies.
  double? _editedMovedSplitAmount;

  /// Counts the member reads, so that one of an earlier Space is dropped.
  int _memberReads = 0;
  String? _selectedFinancialAccountId;
  bool _hasManuallySelectedFinancialAccount = false;

  /// The user chose "No wallet" in the picker: the save sends an explicit
  /// null wallet, so the transaction stays unassigned.
  bool _hasChosenNoWallet = false;
  bool _hasManuallyChangedAccountSelection = false;
  bool _allowCloseWithUnsavedChanges = false;

  // New expenses only: the Pocket picked in this sheet (Pockets V2). Never
  // remembered; a Space change clears it.
  AiInputPocket? _selectedPocket;

  // Local edits (accumulated until save)
  double? _editedAmount;
  String? _editedCategory;
  String? _editedCategoryIconKey;

  /// What the user says a payment of the bank is.
  BankPaymentChoice? _editedKind;
  String? _editedCurrency;
  DateTime? _editedDate;
  String? _editedDescription;
  String? _editedMerchant;
  bool _hasEditedMerchant = false;
  String? _editedMerchantId;
  String? _editedMerchantDomain;
  String? _editedMerchantStructuredName;
  String? _editedMerchantEvidenceDescriptor;
  bool _editedMerchantEvidenceAllowsStructuredLearning = false;
  bool _hasEditedMerchantIdentity = false;

  // New entries only: whether the user chose the category in this sheet.
  bool _hasPickedCategory = false;

  // New entries only: the category shown because a learned preference in the
  // entry's Space matched its merchant or description. Null when none applies.
  String? _prefilledCategory;

  bool get _isHeldSave => widget.heldSave != null;
  late final Map<String, dynamic> _heldPayload =
      jsonDecode(widget.heldSave?.mutation.payloadJson ?? '{}')
          as Map<String, dynamic>;
  Map<String, dynamic> get _heldBody =>
      _heldPayload['requestBody'] as Map<String, dynamic>? ?? const {};

  /// The split of a held entry, until it is moved to another Space.
  Map<String, dynamic>? _heldSplits(String? householdId) =>
      householdId != null && householdId == _heldBody['householdId']
      ? _heldBody['customSplits'] as Map<String, dynamic>?
      : null;

  /// Shows the remembered category for this entry before it is saved. A
  /// category the user picked is never replaced, and nothing is changed at
  /// save time.
  Future<void> _prefillRememberedCategory() async {
    if (!isNewExpense || _hasPickedCategory || _isHeldSave) return;
    final draft = ref.read(pendingExpenseProvider);
    if (draft == null) return;
    LocalCategoryPreference? match;
    try {
      final database = await ref.read(localDatabaseProvider.future);
      match = await database.matchCategoryPreference(
        userId: ref.read(authProvider).uid,
        householdId: _resolveAccountTarget().householdId,
        transactionType: draft.isIncome ? 'income' : 'expense',
        merchant: draft.merchant,
        description: draft.description,
      );
    } catch (_) {
      return;
    }
    if (!mounted || _hasPickedCategory) return;
    final current = ref.read(pendingExpenseProvider);
    if (current == null ||
        current.merchant != draft.merchant ||
        current.description != draft.description) {
      return;
    }

    final remembered = match?.category;
    if (remembered == null) {
      if (_prefilledCategory == null) return;
      // The entry no longer matches: show its own default again.
      _prefilledCategory = null;
      ref.read(pendingExpenseProvider.notifier).state = current.copyWith(
        category: widget.newExpense!.category,
        categoryIconKey: widget.newExpense!.categoryIconKey,
        clearCategoryIcon: true,
      );
      return;
    }
    final config = ref.read(userCategoryConfigProvider).valueOrNull;
    final allowed = current.isIncome
        ? config?.visibleIncomeCategories
        : config?.visibleExpenseCategories;
    final hidden = current.isIncome
        ? config?.hiddenIncomeCategories
        : config?.hiddenExpenseCategories;
    if (hidden?.contains(remembered) == true) return;
    if (allowed != null &&
        !allowed.contains(remembered) &&
        !isSupportedBuiltinCategoryForType(
          remembered,
          isIncome: current.isIncome,
        )) {
      return;
    }
    _prefilledCategory = remembered;
    ref.read(pendingExpenseProvider.notifier).state = current.copyWith(
      category: remembered,
      categoryIconKey: ref
          .read(userCategoryConfigProvider)
          .valueOrNull
          ?.iconForTransaction(remembered, isIncome: current.isIncome),
      clearCategoryIcon: true,
    );
  }

  DateTime get _effectiveNow {
    final now = effectiveNow(preferredTimezone: _entryTimezone);
    return DateTime(now.year, now.month, now.day, now.hour, now.minute);
  }

  bool _isPickingDateOrTime = false;

  /// The value picked belongs to the zone the picker opened in, so the zone
  /// changes only once it closes without an edit.
  Future<void> _pickInEntryTimezone(Future<void> Function() pick) async {
    _isPickingDateOrTime = true;
    try {
      await pick();
    } finally {
      _isPickingDateOrTime = false;
      if (mounted) _adoptTimezone(ref.read(appPreferredTimezoneProvider));
    }
  }

  /// The profile loaded, or its zone changed, while the sheet was open. Values
  /// the user has not touched are derived again; after an edit the date and
  /// time shown keep the zone they were entered in.
  void _adoptTimezone(String? timezone) {
    if (timezone == _entryTimezone ||
        _isPickingDateOrTime ||
        _isSaving ||
        _hasEditedDate ||
        _hasExplicitTransactionTime ||
        (isNewExpense && _defaultDate == null)) {
      return;
    }
    setState(() {
      _entryTimezone = timezone;
      final shown = isNewExpense
          ? _effectiveNow
          : _toTransactionWallTime(widget.existingExpense!.createdAt);
      _selectedTime = TimeOfDay.fromDateTime(shown);
      if (isNewExpense) {
        _defaultDate = DateTime(shown.year, shown.month, shown.day);
      } else {
        _selectedTimeSecond = shown.second;
      }
    });
    final pending = isNewExpense ? ref.read(pendingExpenseProvider) : null;
    if (pending != null) {
      ref.read(pendingExpenseProvider.notifier).state = pending.copyWith(
        date: _defaultDate,
      );
    }
  }

  DateTime _toTransactionWallTime(DateTime utcOrLocalInstant) =>
      toEffectiveWallTime(
        utcOrLocalInstant: utcOrLocalInstant,
        preferredTimezone: _entryTimezone,
      );

  /// Get localized category name
  String _getLocalizedCategory(String category) =>
      getCategoryTranslation(context, category);

  @override
  void initState() {
    super.initState();
    _entryTimezone = ref.read(appPreferredTimezoneProvider);
    _selectedFinancialAccountId = widget.existingExpense?.walletId;
    // Default payer to the expense owner (fallback to current user) so we don't
    // incorrectly show the viewer as the payer before loading split data.
    final currentUserId = ref.read(authProvider).uid;
    _selectedPayerUserId = widget.existingExpense?.userId?.isNotEmpty == true
        ? widget.existingExpense!.userId
        : currentUserId;

    // Debug diagnostics (redacted)

    // Initialize time from existing expense or now
    if (widget.existingExpense != null) {
      final dateTime = _toTransactionWallTime(
        widget.existingExpense!.createdAt,
      );
      _selectedTime = TimeOfDay(hour: dateTime.hour, minute: dateTime.minute);
      _selectedTimeSecond = dateTime.second;

      // DEBUG: Log expense details for household sharing

      final scope = ref.read(householdScopeProvider);
      final existingHouseholdId = widget.existingExpense!.householdId;
      final existingSplitGroupId = widget.existingExpense!.splitGroupId?.trim();
      final isPortfolio = scope.isPortfolioId(existingHouseholdId);
      final hasHousehold =
          existingHouseholdId != null && existingHouseholdId.isNotEmpty;
      final isSharedSpace = hasHousehold && !isPortfolio;
      final hasExistingSplitGroup =
          existingSplitGroupId != null && existingSplitGroupId.isNotEmpty;
      final defaultAccountType = () {
        if (isPortfolio && hasHousehold) return ActiveWalletType.portfolio;
        if (isSharedSpace) return ActiveWalletType.household;
        return ActiveWalletType.personal;
      }();

      _setAccountSelectionDefaults(defaultAccountType, existingHouseholdId);

      if (isSharedSpace && hasExistingSplitGroup) {
        _resolvedSplitGroupId = existingSplitGroupId;
        _hasCheckedSplitGroup = true;
      }
      if (isSharedSpace) {
        _isResolvingExistingSplit = true;
      }

      // A household-scoped expense remains in the household even when auto-split
      // is disabled and no split group exists.
      if (isSharedSpace && widget.existingExpense!.householdId != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            final householdId = widget.existingExpense!.householdId!;

            ref.read(selectedHouseholdForSharingProvider.notifier).state =
                householdId;

            _loadMembers(householdId);
            _resolveSplitGroupIdForExistingExpense(loadSplitConfig: true);
          }
        });
      }
    } else if (widget.newExpense != null) {
      final newExpense = widget.newExpense!;
      final explicitDateTime = newExpense.explicitTransactionLocalDateTime;
      if (explicitDateTime != null) {
        _selectedTime = TimeOfDay(
          hour: explicitDateTime.hour,
          minute: explicitDateTime.minute,
        );
        _selectedTimeSecond = explicitDateTime.second;
        _hasExplicitTransactionTime = true;
      } else {
        final now = _effectiveNow;
        _selectedTime = TimeOfDay.fromDateTime(now);
        if (_sameCalendarDate(newExpense.date, now)) {
          _defaultDate = newExpense.date;
        }
      }
      if (newExpense.payerUserId != null &&
          newExpense.payerUserId!.isNotEmpty) {
        _selectedPayerUserId = newExpense.payerUserId;
      }
      // Auto-enable household sharing when in household view mode
      final scope = ref.read(householdScopeProvider);

      final defaultAccountType = () {
        switch (scope.activeAccountType) {
          case ActiveWalletType.personal:
            return ActiveWalletType.personal;
          case ActiveWalletType.portfolio:
            return scope.activeAccountHouseholdId != null
                ? ActiveWalletType.portfolio
                : ActiveWalletType.personal;
          case ActiveWalletType.household:
            return scope.activeAccountHouseholdId != null
                ? ActiveWalletType.household
                : ActiveWalletType.personal;
        }
      }();

      final pocketContext = widget.pocketContext;
      if (pocketContext != null) {
        // Logging from a Pocket: the Pocket's Space is fixed.
        _setAccountSelectionDefaults(
          pocketContext.accountType,
          pocketContext.accountType == ActiveWalletType.personal
              ? null
              : pocketContext.householdId,
        );
      } else if (_isHeldSave) {
        final householdId = _heldBody['householdId'] as String?;
        _setAccountSelectionDefaults(
          householdId == null
              ? ActiveWalletType.personal
              : _heldBody['isPortfolio'] == true
              ? ActiveWalletType.portfolio
              : ActiveWalletType.household,
          householdId,
        );
        _selectedFinancialAccountId = widget.heldSave!.entry.walletId;
        _hasChosenNoWallet =
            _heldBody.containsKey('accountId') &&
            _selectedFinancialAccountId == null;
        _selectedPocket = AiInputPocket.fromJson(
          _heldPayload['pocketSelection'],
        );
      } else {
        _setAccountSelectionDefaults(
          defaultAccountType,
          scope.activeAccountHouseholdId,
        );
      }

      // Seed the dropdown with the main menu's currently selected household (if any)
      // BEFORE build to avoid the first-household fallback firing.
      final selectedState = ref.read(selectedHouseholdProvider);
      final selected = selectedState.householdId ?? selectedState.household?.id;

      // Defer provider state modification to after widget tree is built
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        // Seed the pending expense so edits/saves are consistent.
        ref.read(pendingExpenseProvider.notifier).state = newExpense.copyWith(
          date: _defaultDate,
        );
        unawaited(_prefillRememberedCategory());

        final householdId = _selectedAccountHouseholdId ?? selected;
        if (householdId != null && _isSharedWithHousehold) {
          ref.read(selectedHouseholdForSharingProvider.notifier).state =
              householdId;
          _loadMembers(householdId);
        }
      });
    }
  }

  bool get isNewExpense => widget.newExpense != null;
  bool get isExistingExpense => widget.existingExpense != null;
  String? get _effectiveSplitGroupId {
    final existingHouseholdId = widget.existingExpense?.householdId;
    if (existingHouseholdId == null) return null;

    final householdScope = ref.read(householdScopeProvider);
    if (householdScope.isPortfolioId(existingHouseholdId)) {
      return null;
    }

    final targetHouseholdId = _resolveAccountTarget().householdId;
    if (targetHouseholdId != existingHouseholdId) {
      return null;
    }

    if (_waitingSplit case (split: null)) return null;
    final resolved = _resolvedSplitGroupId;
    if (resolved != null && resolved.isNotEmpty) return resolved;
    final existing = widget.existingExpense?.splitGroupId;
    if (existing != null && existing.isNotEmpty) return existing;
    return null;
  }

  // Unified getters that work for both cases - always check local edits first
  double get amount {
    if (_editedAmount != null) return _editedAmount!;
    if (isNewExpense) return widget.newExpense!.amount;
    return widget.existingExpense!.amount;
  }

  String get currency {
    if (_editedCurrency != null) return _editedCurrency!;
    if (isNewExpense) {
      // For new expenses, read from pendingExpenseProvider (which gets updated on edit)
      final pending = ref.read(pendingExpenseProvider);
      return pending?.currency ?? widget.newExpense!.currency;
    }
    return widget.existingExpense!.currency ?? context.l10n.usd;
  }

  String get currencySymbol {
    if (isNewExpense) {
      // For new expenses, resolve the symbol from the canonical currency code
      // rather than trusting the raw currencySymbol from the parser.
      final pending = ref.read(pendingExpenseProvider);
      final code = pending?.currency ?? widget.newExpense!.currency;
      return resolveCurrencySymbol(code);
    }
    return resolveCurrencySymbol(currency);
  }

  String get category {
    if (_editedCategory != null) return _editedCategory!;
    if (isNewExpense) return widget.newExpense!.category;
    return widget.existingExpense!.category ?? 'other';
  }

  DateTime get date {
    if (_editedDate != null) return _editedDate!;
    if (isNewExpense) return widget.newExpense!.date;
    return widget.existingExpense!.date;
  }

  String? get description {
    if (_editedDescription != null) return _editedDescription;
    if (isNewExpense) return widget.newExpense!.description;
    return widget.existingExpense!.rawText;
  }

  String? get merchant {
    if (_hasEditedMerchant) return _editedMerchant;
    if (isNewExpense) return widget.newExpense!.merchant;
    return widget.existingExpense!.merchant;
  }

  String? get merchantStructuredName {
    if (_hasEditedMerchantIdentity) return _editedMerchantStructuredName;
    if (isNewExpense) {
      return ref.read(pendingExpenseProvider)?.merchantStructuredName ??
          widget.newExpense!.merchantStructuredName;
    }
    return widget.existingExpense!.merchantStructuredName;
  }

  String? get merchantDisplayName {
    final rawMerchant = merchant?.trim();
    if (rawMerchant?.isNotEmpty == true) return rawMerchant;
    final structuredMerchant = merchantStructuredName?.trim();
    return structuredMerchant?.isNotEmpty == true ? structuredMerchant : null;
  }

  String? get merchantId {
    if (_hasEditedMerchantIdentity) return _editedMerchantId;
    if (isNewExpense) {
      return ref.read(pendingExpenseProvider)?.merchantId ??
          widget.newExpense!.merchantId;
    }
    return widget.existingExpense!.merchantId;
  }

  String? get merchantDomain {
    if (_hasEditedMerchantIdentity) return _editedMerchantDomain;
    if (isNewExpense) {
      return ref.read(pendingExpenseProvider)?.merchantDomain ??
          widget.newExpense!.merchantDomain;
    }
    return widget.existingExpense!.merchantDomain;
  }

  String? get merchantLogoUrl {
    if (_hasEditedMerchantIdentity || isNewExpense) return null;
    return widget.existingExpense!.merchantLogoUrl;
  }

  String? get receiptImageUrl {
    final url = widget.existingExpense?.receiptImageUrl;

    return url;
  }

  String? get effectiveImagePath {
    // For new expenses, prefer a photo selected inside this sheet, then the
    // original image path passed from the parser/AI entry flow.
    if (isNewExpense) return _localImagePath ?? widget.localImagePath;
    // For existing expenses, use locally captured image first, then stored URL
    return _localImagePath ??
        widget.existingExpense?.localReceiptImagePath ??
        receiptImageUrl;
  }

  bool get _hasUnsavedChanges {
    if (_isSaving || _isDeleting) return false;
    return isNewExpense
        ? _hasUnsavedNewTransactionChanges()
        : _hasUnsavedExistingTransactionChanges();
  }

  bool _hasUnsavedNewTransactionChanges() {
    if (_localImagePath != null && _localImagePath != widget.localImagePath) {
      return true;
    }
    if (_hasManuallyChangedAccountSelection ||
        _hasManuallySelectedFinancialAccount) {
      return true;
    }

    final pending = ref.read(pendingExpenseProvider);
    final original = widget.newExpense;
    if (pending == null || original == null) return false;

    return !_parsedExpenseContentMatches(
      pending,
      original.copyWith(date: _defaultDate),
    );
  }

  bool _hasUnsavedExistingTransactionChanges() {
    if (_editedAmount != null ||
        _editedCategory != null ||
        _editedKind != null ||
        _editedCurrency != null ||
        _editedDescription != null ||
        _hasEditedMerchant ||
        _hasEditedMerchantIdentity ||
        _editedDate != null ||
        _localImagePath != null ||
        _hasManuallyChangedPayer ||
        _hasManuallyChangedAccountSelection ||
        _hasManuallySelectedFinancialAccount) {
      return true;
    }

    final existing = widget.existingExpense;
    if (existing == null) return false;
    final originalTime = _toTransactionWallTime(existing.createdAt);
    if (_selectedTime.hour != originalTime.hour ||
        _selectedTime.minute != originalTime.minute) {
      return true;
    }

    return _hasSplitConfigChanged();
  }

  bool _parsedExpenseContentMatches(ParsedExpense left, ParsedExpense right) {
    return (left.amount * 100).round() == (right.amount * 100).round() &&
        left.category == right.category &&
        left.currency.trim().toUpperCase() ==
            right.currency.trim().toUpperCase() &&
        _sameCalendarDate(left.date, right.date) &&
        left.transactionTime == right.transactionTime &&
        (left.description ?? '') == (right.description ?? '') &&
        (left.merchant ?? '') == (right.merchant ?? '') &&
        left.merchantId == right.merchantId &&
        left.merchantDomain == right.merchantDomain &&
        left.merchantLogoUrl == right.merchantLogoUrl &&
        left.merchantStructuredName == right.merchantStructuredName &&
        left.merchantAutoResolutionBlocked ==
            right.merchantAutoResolutionBlocked &&
        left.merchantEvidenceDescriptor == right.merchantEvidenceDescriptor &&
        left.merchantEvidenceAllowsStructuredLearning ==
            right.merchantEvidenceAllowsStructuredLearning &&
        left.isIncome == right.isIncome &&
        _stringListEquals(left.breakdown, right.breakdown);
  }

  /// Whether the user changed a part. A new amount changes the parts shown as
  /// well, but the server divides that itself, as the stored split says.
  bool _hasSplitConfigChanged() {
    final initialSignature = _initialSplitSignature;
    if (initialSignature == null || !_hasEditedSplit) return false;
    if (_customSplitType == null || _customSplits == null) {
      return initialSignature.isNotEmpty;
    }
    return _buildSplitSignature(_customSplitType!, _customSplits!) !=
        initialSignature;
  }

  bool _sameCalendarDate(DateTime left, DateTime right) {
    return left.year == right.year &&
        left.month == right.month &&
        left.day == right.day;
  }

  bool _stringListEquals(List<String>? left, List<String>? right) {
    if (identical(left, right)) return true;
    if (left == null || right == null || left.length != right.length) {
      return false;
    }
    for (var index = 0; index < left.length; index += 1) {
      if (left[index] != right[index]) return false;
    }
    return true;
  }

  Future<void> _requestCloseSheet() async {
    if (!_hasUnsavedChanges) {
      Navigator.of(context).pop();
      return;
    }

    final result = await MonekoAlertDialog.show(
      context: context,
      title: context.l10n.unsavedChanges,
      description: context.l10n.leaveWithoutSavingChanges,
      confirmLabel: context.l10n.leave,
      cancelLabel: context.l10n.cancel,
      isDestructive: true,
    );

    if (result?.confirmed == true && mounted) {
      _allowCloseWithUnsavedChanges = true;
      Navigator.of(context).pop();
    }
  }

  // Generate note prefix like "I spent $XX on category"
  String _generateNotePrefix() {
    final pending = ref.read(pendingExpenseProvider);
    final isIncomeMode =
        (isNewExpense && (pending?.isIncome ?? widget.newExpense!.isIncome));
    final displayAmount = (pending?.amount ?? amount);
    final displayCategory = (pending?.category ?? category);
    if (isIncomeMode) {
      return context.l10n.iEarnedAmountOnCategory(
        '$currencySymbol${formatLocalizedNumber(context, double.parse(displayAmount.toStringAsFixed(2)))}',
        displayCategory,
      );
    }
    return context.l10n.iSpentAmountOnCategory(
      currencySymbol,
      formatLocalizedNumber(
        context,
        double.parse(displayAmount.toStringAsFixed(2)),
      ),
      displayCategory,
    );
  }

  void _setAccountSelectionDefaults(
    ActiveWalletType type,
    String? householdId,
  ) {
    _selectedAccountType = type;
    _selectedAccountHouseholdId = householdId;
    if (type != ActiveWalletType.household) {
      _lastNonHouseholdAccountType = type;
      _lastNonHouseholdHouseholdId = householdId;
    }
    _isSharedWithHousehold = type == ActiveWalletType.household;
  }

  List<_AccountOption> _accountOptions(
    BuildContext context,
    List<Household> households,
  ) {
    final options = <_AccountOption>[
      _AccountOption(
        type: ActiveWalletType.personal,
        householdId: null,
        label: context.l10n.personalScope,
      ),
    ];

    for (final household in households) {
      final suffix = household.isPortfolio
          ? context.l10n.privateSpace
          : context.l10n.sharedSpace;
      options.add(
        _AccountOption(
          type: household.isPortfolio
              ? ActiveWalletType.portfolio
              : ActiveWalletType.household,
          householdId: household.id,
          label: '${household.name} · $suffix',
          isPortfolio: household.isPortfolio,
        ),
      );
    }

    return options;
  }

  _AccountOption _currentAccountOption() {
    return _AccountOption(
      type: _selectedAccountType,
      householdId: _selectedAccountHouseholdId,
      label: '',
      isPortfolio: _selectedAccountType == ActiveWalletType.portfolio,
    );
  }

  String _accountDisplayValue(
    BuildContext context,
    List<Household> households,
  ) {
    switch (_selectedAccountType) {
      case ActiveWalletType.personal:
        return context.l10n.personalScope;
      case ActiveWalletType.portfolio:
        final household = _findHousehold(
          households,
          _selectedAccountHouseholdId,
        );
        return household?.name ?? context.l10n.privateSpace;
      case ActiveWalletType.household:
        final household = _findHousehold(
          households,
          _selectedAccountHouseholdId,
        );
        return household?.name ?? context.l10n.tapToSet;
    }
  }

  Household? _findHousehold(List<Household> households, String? id) {
    if (id == null) return null;
    for (final household in households) {
      if (household.id == id) return household;
    }
    return null;
  }

  bool _isPortfolioHousehold(List<Household> households, String? householdId) {
    if (householdId == null) return false;
    for (final household in households) {
      if (household.id == householdId) {
        return household.isPortfolio;
      }
    }
    return false;
  }

  _AccountTarget _resolveAccountTarget() {
    if (_isHeldSave && !_hasManuallyChangedAccountSelection) {
      return _AccountTarget(
        householdId: _heldBody['householdId'] as String?,
        isPortfolio: _heldBody['isPortfolio'] == true,
      );
    }
    final existingHouseholdId = widget.existingExpense?.householdId;
    final selectedSharingId = ref.read(selectedHouseholdForSharingProvider);
    final householdScope = ref.read(householdScopeProvider);

    switch (_selectedAccountType) {
      case ActiveWalletType.personal:
        return const _AccountTarget(householdId: null, isPortfolio: false);
      case ActiveWalletType.portfolio:
        final fallbackPortfolioId =
            _selectedAccountHouseholdId ??
            existingHouseholdId ??
            householdScope.activeAccountHouseholdId;
        if (fallbackPortfolioId == null ||
            !householdScope.isPortfolioId(fallbackPortfolioId)) {
          return const _AccountTarget(householdId: null, isPortfolio: false);
        }
        return _AccountTarget(
          householdId: fallbackPortfolioId,
          isPortfolio: true,
        );
      case ActiveWalletType.household:
        final fallbackHouseholdId =
            _selectedAccountHouseholdId ??
            selectedSharingId ??
            existingHouseholdId;
        if (fallbackHouseholdId == null ||
            householdScope.isPortfolioId(fallbackHouseholdId)) {
          return const _AccountTarget(householdId: null, isPortfolio: false);
        }
        return _AccountTarget(
          householdId: fallbackHouseholdId,
          isPortfolio: false,
        );
    }
  }

  void _applyAccountSelection(
    _AccountOption option, {
    bool userInitiated = false,
  }) {
    final isHouseholdSelection = option.type == ActiveWalletType.household;
    if (isHouseholdSelection &&
        (option.householdId == null || option.householdId!.isEmpty)) {
      return;
    }
    setState(() {
      if (userInitiated) {
        _hasManuallyChangedAccountSelection = true;
      }
      _selectedAccountType = option.type;
      _selectedAccountHouseholdId = option.householdId;
      _isSharedWithHousehold = isHouseholdSelection;
      _selectedFinancialAccountId = null;
      _hasManuallySelectedFinancialAccount = false;
      _hasChosenNoWallet = false;
      _selectedPocket = null;
      if (isExistingExpense) {
        // The payer and split chosen for one Space do not follow to another.
        _hasManuallyChangedPayer = false;
        _isCreatingSplitForUnsplitExpense = false;
        _selectedPayerUserId =
            _previousSplitPayerUserId ??
            widget.existingExpense?.userId ??
            ref.read(authProvider).uid;
      }
      if (!isHouseholdSelection) {
        _lastNonHouseholdAccountType = option.type;
        _lastNonHouseholdHouseholdId = option.householdId;
      }
    });
    // A learned preference belongs to one Space; re-check for the new one.
    unawaited(_prefillRememberedCategory());

    if (isHouseholdSelection) {
      if (option.householdId != null) {
        ref.read(selectedHouseholdForSharingProvider.notifier).state =
            option.householdId;

        _clearSharingData();
        _loadMembers(option.householdId!);

        if (isExistingExpense &&
            widget.existingExpense?.householdId == option.householdId) {
          _resolveSplitGroupIdForExistingExpense(loadSplitConfig: true);
        }
      }
    } else {
      ref.read(selectedHouseholdForSharingProvider.notifier).state = null;
      _clearSharingData();
    }
  }

  Future<void> _handleEditSpace({required List<Household> households}) async {
    if (widget.pocketContext != null) return;
    final options = _accountOptions(context, households);
    if (options.length <= 1) return;
    final current = _currentAccountOption();
    final initial = options.contains(current) ? current : options.first;

    final selected = await showTransactionSelectionSheet<_AccountOption>(
      context: context,
      items: options,
      getLabel: (option) => option.label,
      initial: initial,
    );

    if (selected == null || selected == current) return;
    _applyAccountSelection(selected, userInitiated: true);
  }

  void _clearSharingData() {
    _customSplitType = null;
    _customSplits = null;
    _initialSplitSignature = null;
    _storedSplit = null;
    _hasEditedSplit = false;
    _resolvedSplitGroupId = null;
    _isSplitUnreadable = false;
    _hasCheckedSplitGroup = false;
    _householdMembers = null;
    _membersError = null;
    _isLoadingMembers = false;
    _moveTarget = null;
    _editedMovedSplitAmount = null;
    _memberReads += 1;
  }

  /// An existing expense is being moved into another shared Space, where the
  /// server gives it the Space's default split unless one is chosen here.
  bool get _isMovingToSharedSpace {
    if (!isExistingExpense) return false;
    final target = _resolveAccountTarget();
    return target.householdId != null &&
        !target.isPortfolio &&
        target.householdId != widget.existingExpense!.householdId;
  }

  /// Whether it is known who paid the expense before the move, or that it had
  /// no split. Not while its split is being read, nor after that failed.
  bool get _knowsPreviousPayer {
    if (_previousSplitPayerUserId != null || _hasNoPreviousSplit) return true;
    final expense = widget.existingExpense!;
    if (expense.splitGroupId?.trim().isNotEmpty ?? false) return false;
    final householdId = expense.householdId;
    return householdId == null ||
        householdId.isEmpty ||
        ref.read(householdScopeProvider).isPortfolioId(householdId);
  }

  /// Who paid: the member picked here, else who the server takes for a move.
  /// Null while the members of the Space it moves to, or who paid before, are
  /// unknown; the server knows both.
  String? get _payerUserId {
    if (!_isMovingToSharedSpace || _hasManuallyChangedPayer) {
      return _selectedPayerUserId;
    }
    final members = _householdMembers;
    if (members == null || members.isEmpty || !_knowsPreviousPayer) return null;
    return resolveMovedEntryPayer(
      previousPayerUserId: _previousSplitPayerUserId,
      creatorUserId: widget.existingExpense!.userId,
      editorUserId: ref.read(authProvider).uid,
      memberIds: members.map((member) => member.userId),
    );
  }

  /// The split of a move that chooses none, in the values the editor shows.
  (SplitType, List<MemberSplit>)? _movedDefaultSplit(
    List<HouseholdMember> members,
    double totalAmount,
  ) {
    final space = _moveTarget;
    if (space == null) return null;
    return spaceDefaultMemberSplits(space, members, totalAmount);
  }

  String? _resolveDefaultHouseholdId(
    List<Household> householdList,
    SelectedHouseholdState selectedState,
  ) {
    final selectedId = selectedState.householdId ?? selectedState.household?.id;
    if (selectedId != null &&
        householdList.any((household) => household.id == selectedId)) {
      return selectedId;
    }
    return householdList.isNotEmpty ? householdList.first.id : null;
  }

  Future<ImageSource?> _chooseReceiptPhotoSource(
    BuildContext pickerContext,
  ) async {
    final selected = await MonekoActionSheet.show<_ReceiptPhotoSource>(
      context: pickerContext,
      title: pickerContext.l10n.addReceiptPhoto,
      actions: [
        MonekoActionSheetAction(
          label: pickerContext.l10n.takePhotoWithCamera,
          value: _ReceiptPhotoSource.camera,
          icon: Icons.camera_alt_outlined,
        ),
        MonekoActionSheetAction(
          label: pickerContext.l10n.choosePhotoFromLibrary,
          value: _ReceiptPhotoSource.gallery,
          icon: Icons.photo_library_outlined,
        ),
      ],
      cancelAction: MonekoActionSheetAction(
        label: pickerContext.l10n.cancel,
        value: _ReceiptPhotoSource.cancel,
      ),
    );

    return switch (selected) {
      _ReceiptPhotoSource.camera => ImageSource.camera,
      _ReceiptPhotoSource.gallery => ImageSource.gallery,
      _ReceiptPhotoSource.cancel => null,
      null => null,
    };
  }

  Future<String?> _selectReceiptPhoto({
    required BuildContext pickerContext,
  }) async {
    if (ref.read(previewModeProvider).isActive) {
      if (pickerContext.mounted) {
        Navigator.of(pickerContext, rootNavigator: true).pop();
        AppToast.info(
          pickerContext,
          pickerContext.l10n.previewMockReceiptNoted,
        );
      }
      return null;
    }

    try {
      final source = await _chooseReceiptPhotoSource(pickerContext);
      if (source == null || !mounted || !pickerContext.mounted) return null;

      final XFile? photo = await pickImageWithGuard(
        picker: _imagePicker,
        source: source,
        touchShieldContext: pickerContext,
        imageQuality: 85,
      );

      if (photo != null) {
        if (!mounted) return null;

        setState(() {
          _localImagePath = photo.path;
        });
        return photo.path;
      }
    } catch (e) {
      if (pickerContext.mounted) {
        AppToast.error(
          pickerContext,
          '${pickerContext.l10n.failedToCapturePhoto}: $e',
          duration: const Duration(seconds: 6),
        );
      }
    }

    return null;
  }

  /// Handle adding a photo to existing expense
  Future<void> _handleAddPhoto() async {
    await _selectReceiptPhoto(pickerContext: context);
  }

  /// Show full-screen image viewer with pinch-to-zoom
  void _showFullScreenImage(String? localImagePath, String? receiptImageUrl) {
    if (localImagePath == null && receiptImageUrl == null) return;

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => _FullScreenImageViewer(
          localImagePath: localImagePath,
          imageUrl: receiptImageUrl,
          onReplacePhoto: isExistingExpense
              ? (pickerContext) =>
                    _selectReceiptPhoto(pickerContext: pickerContext)
              : null,
        ),
      ),
    );
  }

  Widget _buildSpacePlaceholder(ColorScheme colorScheme, String value) {
    return MonekoInput(
      child: Column(
        children: [
          MonekoDisclosureRow(
            label: context.l10n.space,
            value: value,
            onTap: () {},
            isFirst: true,
            isLast: true,
            isValuePlaceholder: true,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final user = ref.watch(authProvider);
    ref.listen(
      appPreferredTimezoneProvider,
      (_, timezone) => _adoptTimezone(timezone),
    );
    // Another member's Space expense is read-only unless the user is its
    // creator, the Space owner or an admin. Unknown while the role loads:
    // the actions stay available and the server decides.
    final existingForPermission = widget.existingExpense;
    final isManagementRefused =
        existingForPermission != null &&
        ref.watch(
              canManageSpaceTransactionProvider(
                spaceTransactionOwnershipOf(existingForPermission),
              ),
            ) ==
            false;
    final bankPayment = existingForPermission == null
        ? null
        : ref
                  .watch(storedTransactionProvider(existingForPermission.id))
                  .valueOrNull ??
              existingForPermission;
    final householdsAsync = ref.watch(userHouseholdsProvider(user.uid));
    final selectedHousehold = ref.watch(selectedHouseholdForSharingProvider);
    final selectedHouseholdState = ref.watch(selectedHouseholdProvider);
    final accountTarget = _resolveAccountTarget();
    final transactionCurrency = currency.trim().toUpperCase();
    final scopedAccountsAsync = ref.watch(
      walletsByCurrencyStateProvider(
        WalletsCurrencyQuery(
          householdId: accountTarget.householdId,
          currency: transactionCurrency,
        ),
      ),
    );
    final scopedAccounts = _walletChoices(scopedAccountsAsync.valueOrNull);
    // A held entry's wallet waits for the list to know whether it still exists.
    if (!_isHeldSave || scopedAccountsAsync.hasValue) {
      _syncSelectedFinancialAccountWithScope(scopedAccounts);
    }

    // For new expenses, use pending expense provider
    final pendingExpense = isNewExpense
        ? ref.watch(pendingExpenseProvider)
        : null;

    final userCategoryLists = ref
        .watch(userCategoryListsProvider)
        .maybeWhen(data: (value) => value, orElse: () => null);

    // Use pending expense if available (for new expenses only), otherwise use local/initial
    final displayAmount = isNewExpense && pendingExpense != null
        ? pendingExpense.amount
        : amount;
    final displayCategory = isNewExpense && pendingExpense != null
        ? pendingExpense.category
        : category;
    final displayDate = isNewExpense && pendingExpense != null
        ? pendingExpense.date
        : date;
    final displayDescription = isNewExpense && pendingExpense != null
        ? pendingExpense.description
        : description;
    final displayMerchant = isNewExpense && pendingExpense != null
        ? (pendingExpense.merchant?.trim().isNotEmpty == true
              ? pendingExpense.merchant
              : pendingExpense.merchantStructuredName)
        : merchantDisplayName;
    final displayBreakdown = isNewExpense
        ? (pendingExpense?.breakdown ?? widget.newExpense?.breakdown)
        : widget.existingExpense?.breakdown;
    final breakdownItems = (displayBreakdown ?? const <String>[])
        .where((item) => item.trim().isNotEmpty)
        .toList(growable: false);

    // Income mode for display (for new or existing items)
    final isIncomeMode = isNewExpense
        ? (pendingExpense?.isIncome ?? widget.newExpense!.isIncome)
        : ((widget.existingExpense?.type?.toLowerCase() == 'income'));

    final accountAndSharingSection = householdsAsync.when(
      data: (householdsData) {
        final households = householdsData.cast<Household>();
        return Column(
          children: [
            _buildSpaceSection(
              colorScheme,
              households,
              scopedAccountsAsync,
              scopedAccounts,
            ),
            const SizedBox(height: 24),
            if (_selectedAccountType == ActiveWalletType.household &&
                households.isNotEmpty)
              _buildSharingSection(
                colorScheme,
                households,
                selectedHousehold,
                selectedHouseholdState,
                isIncomeMode,
              ),
            if (households.isNotEmpty) const SizedBox(height: 24),
          ],
        );
      },
      loading: () => Column(
        children: [
          _buildSpacePlaceholder(colorScheme, context.l10n.loading),
          const SizedBox(height: 24),
        ],
      ),
      error: (_, __) => Column(
        children: [
          _buildSpacePlaceholder(colorScheme, context.l10n.tapToSet),
          const SizedBox(height: 24),
        ],
      ),
    );

    final categoryColor = getCategoryColor(displayCategory, context);
    final gradientColors = AppTheme.pocketDetailsGradient(
      categoryColor,
      colorScheme,
    );
    final isBackgroundLight = gradientColors.first.computeLuminance() > 0.5;
    final textColor = isBackgroundLight
        ? AppTheme.lightForeground
        : AppTheme.darkForeground;
    final secondaryTextColor = textColor.withValues(alpha: 0.7);
    final hasResolvableMerchantLogo =
        buildMerchantLogoUrl(
          logoUrl: merchantLogoUrl,
          merchantId: merchantId,
          domain: merchantDomain,
          merchantStructuredName: merchantStructuredName,
          merchantName: displayMerchant,
        ) !=
        null;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.95,
      ),
      decoration: BoxDecoration(
        color: gradientColors.first,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Scaffold(
        backgroundColor: colorScheme.surface.withValues(alpha: 0.0),
        body: PopScope(
          canPop:
              !_isSaving &&
              !_isDeleting &&
              (!_hasUnsavedChanges || _allowCloseWithUnsavedChanges),
          onPopInvokedWithResult: (didPop, _) {
            if (didPop || !_hasUnsavedChanges) return;
            unawaited(_requestCloseSheet());
          },
          child: Stack(
            children: [
              Positioned.fill(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 600),
                  curve: Curves.easeOutCubic,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: gradientColors,
                    ),
                  ),
                ),
              ),
              CustomScrollView(
                physics: const BouncingScrollPhysics(
                  parent: AlwaysScrollableScrollPhysics(),
                ),
                slivers: [
                  MonekoSheetSliverAppBar(
                    expandedHeight: 280,
                    onClose: _isSaving || _isDeleting
                        ? null
                        : _requestCloseSheet,
                    onConfirm: isManagementRefused ? null : _handleSave,
                    isConfirmLoading: _isSaving,
                    flexibleSpace: FlexibleSpaceBar(
                      stretchModes: const [
                        StretchMode.zoomBackground,
                        StretchMode.fadeTitle,
                      ],
                      background: SafeArea(
                        child: GestureDetector(
                          onTap: () => _handleEditAmount(displayAmount),
                          behavior: HitTestBehavior.opaque,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const SizedBox(height: 20),
                              AnimatedSwitcher(
                                duration: const Duration(milliseconds: 300),
                                child: Container(
                                  key: ValueKey(
                                    '${merchantId ?? ''}|${merchantDomain ?? ''}|${merchantLogoUrl ?? ''}|${merchantStructuredName ?? ''}|$displayCategory',
                                  ),
                                  width: 80,
                                  height: 80,
                                  padding: hasResolvableMerchantLogo
                                      ? EdgeInsets.zero
                                      : const EdgeInsets.all(8),
                                  decoration: BoxDecoration(
                                    color: textColor.withValues(alpha: 0.1),
                                    shape: BoxShape.circle,
                                  ),
                                  child: Semantics(
                                    button: true,
                                    label: hasResolvableMerchantLogo
                                        ? context.l10n.merchant
                                        : context.l10n.category,
                                    child: GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onTap: () {
                                        if (hasResolvableMerchantLogo) {
                                          unawaited(
                                            _handleEditMerchant(
                                              displayMerchant,
                                              isIncomeMode,
                                            ),
                                          );
                                        } else {
                                          _handleEditCategory(
                                            displayCategory,
                                            userCategoryLists,
                                          );
                                        }
                                      },
                                      child: ClipOval(
                                        child: MerchantLogo(
                                          merchantId: merchantId,
                                          domain: merchantDomain,
                                          logoUrl: merchantLogoUrl,
                                          merchantStructuredName:
                                              merchantStructuredName,
                                          merchantName: displayMerchant,
                                          fallback: Center(
                                            child: buildCategoryIcon(
                                              displayCategory,
                                              savedIconKey:
                                                  _displayCategoryIconKey,
                                              size: 64,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 16),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  Text(
                                    '${isIncomeMode ? '+' : ''}$currencySymbol${formatLocalizedNumber(context, double.parse(displayAmount.toStringAsFixed(2)))}',
                                    style: WidgetTextStyles.roundedNumber(
                                      Theme.of(context),
                                      baseStyle: TextStyle(
                                        fontSize: 48,
                                        fontWeight: FontWeight.w800,
                                        color: textColor,
                                        letterSpacing: -1,
                                        height: 1.1,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Icon(
                                    Icons.edit_outlined,
                                    size: 20,
                                    color: secondaryTextColor,
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Text(
                                '${_formatRelativeDate(displayDate, _effectiveNow, context)} • ${_selectedTime.format(context)}',
                                style: TextStyle(
                                  fontSize: 16,
                                  color: secondaryTextColor,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              AnimatedSwitcher(
                                duration: const Duration(milliseconds: 200),
                                child:
                                    widget.existingExpense?.isProviderPending ==
                                        true
                                    ? Semantics(
                                        label: context.l10n.pending,
                                        child: Container(
                                          key: const ValueKey('pending'),
                                          margin: const EdgeInsets.only(
                                            top: 10,
                                          ),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            color: colorScheme.warningSurface,
                                            borderRadius: BorderRadius.circular(
                                              999,
                                            ),
                                            border: Border.all(
                                              color: colorScheme.warningBorder,
                                            ),
                                          ),
                                          child: Text(
                                            context.l10n.pending,
                                            style: TextStyle(
                                              color: colorScheme.warning,
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                      )
                                    : const SizedBox.shrink(),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: Container(
                      decoration: BoxDecoration(
                        color: colorScheme.sheetBackground,
                        borderRadius: const BorderRadius.only(
                          topLeft: Radius.circular(32),
                          topRight: Radius.circular(32),
                        ),
                      ),
                      padding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          accountAndSharingSection,
                          if (widget.existingExpense != null && !isIncomeMode)
                            TransactionPocketMembershipSection(
                              expense: widget.existingExpense!,
                            ),

                          // Metadata Group (Apple-style List)
                          MonekoInput(
                            child: Column(
                              children: [
                                MonekoDisclosureRow(
                                  label: context.l10n.category,
                                  value: _getLocalizedCategory(displayCategory),
                                  onTap: () => _handleEditCategory(
                                    displayCategory,
                                    userCategoryLists,
                                  ),
                                  isFirst: true,
                                ),
                                if (bankPayment?.isBankPayment == true) ...[
                                  _buildDivider(colorScheme),
                                  MonekoDisclosureRow(
                                    label: context.l10n.type,
                                    value: _bankPaymentKindLabel(bankPayment!),
                                    onTap: isManagementRefused
                                        ? null
                                        : () => _handleEditKind(bankPayment),
                                    multiline: true,
                                  ),
                                ],
                                _buildDivider(colorScheme),
                                MonekoDisclosureRow(
                                  label: isIncomeMode
                                      ? context.l10n.source
                                      : context.l10n.merchant,
                                  value:
                                      displayMerchant?.trim().isNotEmpty == true
                                      ? displayMerchant!.trim()
                                      : context.l10n.tapToSet,
                                  onTap: () => _handleEditMerchant(
                                    displayMerchant,
                                    isIncomeMode,
                                  ),
                                  isValuePlaceholder:
                                      displayMerchant?.trim().isNotEmpty !=
                                      true,
                                ),
                                _buildDivider(colorScheme),
                                MonekoDisclosureRow(
                                  label: context.l10n.currency,
                                  value: currency.toUpperCase(),
                                  onTap: () => _handleEditCurrency(currency),
                                ),
                                _buildDivider(colorScheme),
                                MonekoDisclosureRow(
                                  label: context.l10n.date,
                                  value:
                                      DateFormat.yMMMMd(
                                        intlSafeLocaleName(
                                          Localizations.localeOf(context),
                                        ),
                                      ).format(
                                        DateTime(
                                          displayDate.year,
                                          displayDate.month,
                                          displayDate.day,
                                        ),
                                      ),
                                  onTap: () => _pickInEntryTimezone(
                                    () => _handleEditDate(displayDate),
                                  ),
                                ),
                                _buildDivider(colorScheme),
                                MonekoDisclosureRow(
                                  label: context.l10n.time,
                                  value: _selectedTime.format(context),
                                  onTap: () =>
                                      _pickInEntryTimezone(_handleEditTime),
                                  isLast: true,
                                ),
                              ],
                            ),
                          ),

                          if (isExistingExpense)
                            BankPaymentMatchRow(
                              expenseId: widget.existingExpense!.id,
                              isEnabled:
                                  !isManagementRefused && !_hasUnsavedChanges,
                              margin: const EdgeInsets.only(top: 12),
                            ),

                          const SizedBox(height: 24),

                          // Notes Group
                          MonekoInput(
                            child: InkWell(
                              onTap: () =>
                                  _handleEditDescription(displayDescription),
                              borderRadius: BorderRadius.circular(12),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16.0,
                                  vertical: 12.0,
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    SizedBox(
                                      width: 70, // Fixed label width
                                      child: Text(
                                        context.l10n.notes,
                                        style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w500,
                                          color: colorScheme.onSurface,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        displayDescription?.isNotEmpty == true
                                            ? displayDescription!
                                            : context.l10n.addANote,
                                        textAlign: TextAlign.start,
                                        maxLines: 4,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w400,
                                          color:
                                              (displayDescription?.isEmpty ??
                                                  true)
                                              ? colorScheme.onSurface
                                                    .withValues(alpha: 0.3)
                                              : colorScheme.onSurface,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),

                          if (breakdownItems.isNotEmpty) ...[
                            const SizedBox(height: 24),
                            _buildBreakdownSection(
                              context: context,
                              colorScheme: colorScheme,
                              breakdown: breakdownItems,
                            ),
                          ],

                          const SizedBox(height: 24),

                          // Receipt Section
                          _buildReceiptSection(
                            colorScheme: colorScheme,
                            localImagePath: isNewExpense
                                ? effectiveImagePath
                                : _localImagePath ??
                                      widget
                                          .existingExpense
                                          ?.localReceiptImagePath,
                            receiptImageUrl: isNewExpense
                                ? null
                                : receiptImageUrl,
                            onAddPhoto: effectiveImagePath == null
                                ? _handleAddPhoto
                                : null,
                          ),

                          const SizedBox(height: 32),

                          // Actions
                          if (isExistingExpense)
                            AnimatedSwitcher(
                              duration: const Duration(milliseconds: 220),
                              switchInCurve: Curves.easeOut,
                              switchOutCurve: Curves.easeIn,
                              transitionBuilder: (child, animation) =>
                                  FadeTransition(
                                    opacity: animation,
                                    child: SizeTransition(
                                      sizeFactor: animation,
                                      child: child,
                                    ),
                                  ),
                              child: isManagementRefused
                                  ? Text(
                                      context.l10n.spaceExpenseManageRestricted,
                                      key: const ValueKey(
                                        'space-transaction-read-only',
                                      ),
                                      textAlign: TextAlign.center,
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: colorScheme.mutedForeground,
                                          ),
                                    )
                                  : DestructiveAdaptiveButton(
                                      key: const ValueKey(
                                        'space-transaction-delete',
                                      ),
                                      onPressed: _isDeleting
                                          ? null
                                          : _handleDelete,
                                      isLoading: _isDeleting,
                                      child: Text(
                                        isIncomeMode
                                            ? context.l10n.deleteIncome
                                            : context.l10n.deleteExpense,
                                      ),
                                    ),
                            ),

                          // Bottom spacer for scroll
                          SizedBox(
                            height: MediaQuery.of(context).padding.bottom + 20,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDivider(ColorScheme colorScheme) {
    return Divider(
      height: 1,
      thickness: 0.5,
      indent: 16,
      endIndent: 0,
      color: colorScheme.onSurface.withValues(alpha: 0.1),
    );
  }

  Widget _buildReceiptSection({
    required ColorScheme colorScheme,
    String? localImagePath,
    String? receiptImageUrl,
    VoidCallback? onAddPhoto,
  }) {
    final hasImage = localImagePath != null || receiptImageUrl != null;
    final expense = widget.existingExpense;
    final needsReplacement =
        !hasImage &&
        expense != null &&
        (ref
                .watch(localDatabaseProvider)
                .valueOrNull
                ?.needsReplacementReceipt(
                  ref.watch(authProvider).uid,
                  expense.id,
                ) ??
            false);

    // If no image and no add capability, hide perfectly.
    if (!hasImage && onAddPhoto == null && !needsReplacement)
      return const SizedBox.shrink();

    return MonekoInput(
      padding: const EdgeInsets.all(4), // Little padding for the image inside
      child: hasImage
          ? GestureDetector(
              onTap: () =>
                  _showFullScreenImage(localImagePath, receiptImageUrl),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: TransactionReceiptImage(
                  localImagePath: localImagePath,
                  imageUrl: receiptImageUrl,
                  width: double.infinity,
                  height: 200,
                  fit: BoxFit.cover,
                  placeholder: (context) => Container(
                    height: 200,
                    alignment: Alignment.center,
                    child: const CircularProgressIndicator(),
                  ),
                  unavailable: (_) => Container(
                    height: 200,
                    color: colorScheme.surfaceContainerHighest,
                    child: const Icon(Icons.broken_image),
                  ),
                ),
              ),
            )
          : InkWell(
              onTap: onAddPhoto,
              borderRadius: BorderRadius.circular(12),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 24),
                alignment: Alignment.center,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.camera_alt_outlined, color: colorScheme.primary),
                    const SizedBox(width: 8),
                    Text(
                      needsReplacement
                          ? '${context.l10n.failedToLoadImage}\n${context.l10n.addReceiptPhoto}'
                          : context.l10n.addReceiptPhoto,
                      style: TextStyle(
                        color: colorScheme.primary,
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _buildBreakdownSection({
    required BuildContext context,
    required ColorScheme colorScheme,
    required List<String> breakdown,
  }) {
    return MonekoInput(
      child: Material(
        type: MaterialType.transparency,
        child: AdaptiveExpansionTile(
          iconColor: colorScheme.mutedForeground,
          collapsedIconColor: colorScheme.mutedForeground,
          initiallyExpanded: false,
          title: Text(
            context.l10n.breakdown,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: colorScheme.onSurface,
            ),
          ),
          children: [
            for (final item in breakdown)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 6,
                ),
                child: Text(
                  item,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: colorScheme.onSurface.withValues(alpha: 0.7),
                  ),
                ),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Widget _buildSpaceSection(
    ColorScheme colorScheme,
    List<Household> households,
    AsyncValue<List<WalletEntity>> scopedAccountsAsync,
    List<WalletEntity> scopedAccounts,
  ) {
    final value = _accountDisplayValue(context, households);
    final canSelectFinancialAccount =
        scopedAccountsAsync.hasValue && scopedAccounts.isNotEmpty;
    final pocketRow = _buildPocketRow(colorScheme);

    return MonekoInput(
      child: Column(
        children: [
          MonekoDisclosureRow(
            label: context.l10n.space,
            value: value,
            onTap: widget.pocketContext != null
                ? null
                : () => _handleEditSpace(households: households),
            isFirst: true,
          ),
          _buildDivider(colorScheme),
          MonekoDisclosureRow(
            label: context.l10n.wallet,
            value: scopedAccountsAsync.when(
              data: (_) => scopedAccounts.isEmpty
                  ? context.l10n.noWallet
                  : _selectedFinancialAccountLabel(context, scopedAccounts),
              loading: () => context.l10n.loading,
              error: (_, __) => context.l10n.tapToSet,
            ),
            onTap: canSelectFinancialAccount
                ? () => _handleEditFinancialAccount(scopedAccounts)
                : null,
            isValuePlaceholder: scopedAccounts.isEmpty,
            isLast: pocketRow == null,
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeInOut,
            alignment: Alignment.topCenter,
            child: pocketRow == null
                ? const SizedBox(width: double.infinity)
                : Column(children: [_buildDivider(colorScheme), pocketRow]),
          ),
        ],
      ),
    );
  }

  /// The Space of this entry, as the FAB selection describes it.
  AiInputSpace _entrySpace() {
    final householdId = _resolveAccountTarget().householdId;
    return (
      accountType: householdId == null
          ? ActiveWalletType.personal
          : _selectedAccountType,
      householdId: householdId,
    );
  }

  /// The picked Pocket while the entry's Space still offers it.
  AiInputPocket? _currentPocket(AiInputPocketOptions options) {
    final selected = _selectedPocket;
    if (selected == null) return null;
    for (final pocket in options.pockets) {
      if (pocket.id == selected.id) return pocket;
    }
    return _isHeldSave ? selected : null;
  }

  /// Pockets V2: the Pocket a new expense is explicitly added to. Fixed when
  /// logging from a Pocket; otherwise optional and offered only where the
  /// Space admits explicit inclusions. Never for income.
  Widget? _buildPocketRow(ColorScheme colorScheme) {
    if (!isNewExpense) return null;
    final pending = ref.watch(pendingExpenseProvider);
    if (pending?.isIncome ?? widget.newExpense!.isIncome) return null;
    final l10n = context.l10n;
    final fixed = widget.pocketContext?.pocket;
    if (fixed != null) {
      return Semantics(
        label: l10n.aiPocketChipSemantics(fixed.name),
        excludeSemantics: true,
        child: MonekoDisclosureRow(
          label: l10n.transactionPocketLabel,
          value: fixed.name,
          onTap: null,
          isLast: true,
          valueContent: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Icon(
                getPocketIconData(fixed.icon),
                size: 16,
                color: getPocketIconColor(fixed.color, colorScheme),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  fixed.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w400,
                    color: colorScheme.onSurface.withValues(alpha: 0.6),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    final options = aiInputPocketOptions(ref, _entrySpace());
    if (options == null) return null;
    final selected = _currentPocket(options);
    return MonekoDisclosureRow(
      label: l10n.aiPocketOptional,
      value: options.pockets.isEmpty
          ? (options.isLoading ? l10n.loading : l10n.aiNoPockets)
          : selected?.name ?? l10n.pocketTrackAutomatically,
      onTap: options.pockets.isEmpty
          ? null
          : () => _handleEditPocket(options.pockets),
      isValuePlaceholder: options.pockets.isEmpty,
      isLast: true,
    );
  }

  Future<void> _handleEditPocket(List<AiInputPocket> pockets) async {
    final automatic = AiInputPocket(
      id: '',
      name: context.l10n.pocketTrackAutomatically,
    );
    final items = [automatic, ...pockets];
    final currentId = _selectedPocket?.id ?? '';
    final selected = await showTransactionSelectionSheet<AiInputPocket>(
      context: context,
      items: items,
      getLabel: (pocket) => pocket.name,
      initial: items.firstWhere(
        (pocket) => pocket.id == currentId,
        orElse: () => automatic,
      ),
    );
    if (selected == null || !mounted) return;
    setState(() => _selectedPocket = selected.id.isEmpty ? null : selected);
  }

  /// The Pocket this save explicitly (and exclusively) adds the expense to.
  AiInputPocket? _explicitPocket() {
    final space = _entrySpace();
    final fixed = widget.pocketContext;
    if (fixed != null) {
      final fixedHouseholdId = fixed.accountType == ActiveWalletType.personal
          ? null
          : fixed.householdId;
      return space.householdId == fixedHouseholdId ? fixed.pocket : null;
    }
    final options = aiInputPocketOptions(ref, space, listen: false);
    // A held entry keeps its Pocket until the user changes it.
    if (options == null) return _isHeldSave ? _selectedPocket : null;
    return _currentPocket(options);
  }

  /// A saved transaction without a wallet keeps none until the user picks one
  /// or moves it to another Space, which starts with its default wallet. Until
  /// that Space's wallets can be shown it keeps none: the server must not bind
  /// one the user never saw.
  bool get _keepsStoredNoWallet {
    final existing = widget.existingExpense;
    if (existing == null || isNewExpense || existing.walletId != null) {
      return false;
    }
    final householdId = _resolveAccountTarget().householdId;
    return !_hasManuallyChangedAccountSelection ||
        householdId == existing.householdId ||
        !ref
            .read(
              walletsByCurrencyStateProvider(
                WalletsCurrencyQuery(
                  householdId: householdId,
                  currency: currency.trim().toUpperCase(),
                ),
              ),
            )
            .hasValue;
  }

  /// The active wallets, plus the saved transaction's own one where the list
  /// lacks it (archived): it stays selected until the user picks another or
  /// changes the currency or Space.
  List<WalletEntity> _walletChoices(List<WalletEntity>? wallets) {
    if (wallets == null) return const <WalletEntity>[];
    final existing = widget.existingExpense;
    final walletId = existing?.walletId;
    if (existing == null ||
        isNewExpense ||
        walletId == null ||
        currency.trim().toUpperCase() !=
            existing.currency?.trim().toUpperCase() ||
        (_hasManuallyChangedAccountSelection &&
            _resolveAccountTarget().householdId != existing.householdId) ||
        wallets.any((wallet) => wallet.id == walletId)) {
      return wallets;
    }
    return [
      ...wallets,
      WalletEntity(
        id: walletId,
        userId: existing.userId ?? '',
        householdId: existing.householdId,
        name: existing.accountName ?? context.l10n.wallet,
        icon: existing.accountIcon ?? 'wallet',
        color: existing.accountColor ?? '',
        currency: currency,
        openingBalanceCents: 0,
        goalAmountCents: null,
        isDefault: false,
        isSystem: false,
        isArchived: true,
        currentBalanceCents: 0,
      ),
    ];
  }

  String? _resolveDefaultFinancialAccountId(List<WalletEntity> accounts) {
    for (final account in accounts) {
      if (account.isDefault) return account.id;
    }
    return null;
  }

  String _selectedFinancialAccountLabel(
    BuildContext context,
    List<WalletEntity> accounts,
  ) {
    if (accounts.isEmpty) return context.l10n.noWallet;

    final selectedId = _selectedFinancialAccountId;
    if (selectedId != null) {
      for (final account in accounts) {
        if (account.id == selectedId) return account.name;
      }
    }
    if (_keepsStoredNoWallet || _hasChosenNoWallet) {
      return context.l10n.noWallet;
    }

    final fallbackId = _resolveDefaultFinancialAccountId(accounts);
    if (fallbackId != null) {
      for (final account in accounts) {
        if (account.id == fallbackId) return account.name;
      }
    }

    return context.l10n.tapToSet;
  }

  Future<void> _handleEditFinancialAccount(List<WalletEntity> accounts) async {
    if (accounts.isEmpty) return;

    const ({WalletEntity? wallet}) noWallet = (wallet: null);
    final choices = [
      noWallet,
      for (final account in accounts) (wallet: account as WalletEntity?),
    ];
    final showsNoWallet =
        _hasChosenNoWallet ||
        (_keepsStoredNoWallet && _selectedFinancialAccountId == null);
    final initialId = showsNoWallet
        ? null
        : _selectedFinancialAccountId ??
              _resolveDefaultFinancialAccountId(accounts);
    final initial = choices.firstWhere(
      (choice) => choice.wallet?.id == initialId,
      orElse: () => choices.first,
    );

    final selected =
        await showTransactionSelectionSheet<({WalletEntity? wallet})>(
          context: context,
          items: choices,
          getLabel: (choice) => choice.wallet?.name ?? context.l10n.noWallet,
          initial: initial,
        );

    if (selected == null || !mounted) return;
    final selectedId = selected.wallet?.id;
    // A wallet the user picks settles the currency; a preselected one does not.
    final entry = isNewExpense ? ref.read(pendingExpenseProvider) : null;
    if (selectedId != null && entry != null && entry.currencyIsFallback) {
      ref.read(pendingExpenseProvider.notifier).state = entry.copyWith(
        currencyIsFallback: false,
      );
    }
    // Picking "No wallet" is a choice even where none was shown already: an
    // unsynced transaction without one may still be given the default wallet.
    if (selectedId == _selectedFinancialAccountId &&
        (selectedId != null || _hasChosenNoWallet)) {
      return;
    }

    setState(() {
      _selectedFinancialAccountId = selectedId;
      _hasManuallySelectedFinancialAccount = true;
      _hasChosenNoWallet = selectedId == null;
    });
  }

  void _syncSelectedFinancialAccountWithScope(List<WalletEntity> accounts) {
    final desiredId = () {
      // "No wallet" stays chosen whatever the currency's wallets are.
      if (accounts.isEmpty || _hasChosenNoWallet) return null;

      final currentId = _selectedFinancialAccountId;
      final currentExists =
          currentId != null &&
          accounts.any((account) => account.id == currentId);

      if (isExistingExpense) {
        if (currentExists) return currentId;

        final boundWalletId = widget.existingExpense?.walletId;
        if (boundWalletId != null &&
            accounts.any((account) => account.id == boundWalletId)) {
          return boundWalletId;
        }
        // Editing another field must not bind it (and move a balance).
        if (_keepsStoredNoWallet) return null;

        return _resolveDefaultFinancialAccountId(accounts);
      }

      if ((_hasManuallySelectedFinancialAccount || _isHeldSave) &&
          currentExists) {
        return currentId;
      }
      return _resolveDefaultFinancialAccountId(accounts);
    }();

    if (desiredId == _selectedFinancialAccountId) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_selectedFinancialAccountId == desiredId) return;
      setState(() {
        _selectedFinancialAccountId = desiredId;
      });
    });
  }

  Widget _buildSharingSection(
    ColorScheme colorScheme,
    List<Household> households,
    String? selectedHousehold,
    SelectedHouseholdState selectedHouseholdState,
    bool isIncomeMode,
  ) {
    final householdList = households
        .where((h) => !h.isPortfolio)
        .toList(growable: false);

    if (householdList.isEmpty) {
      if (_selectedAccountType == ActiveWalletType.household) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _applyAccountSelection(
            _AccountOption(
              type: _lastNonHouseholdAccountType,
              householdId: _lastNonHouseholdHouseholdId,
              label: '',
              isPortfolio:
                  _lastNonHouseholdAccountType == ActiveWalletType.portfolio,
            ),
          );
        });
      }
      return const SizedBox();
    }
    // Auto-select household only if no valid selection exists.
    final hasValidSelection =
        selectedHousehold != null &&
        householdList.any((h) => h.id == selectedHousehold);

    if (_isSharedWithHousehold &&
        householdList.isNotEmpty &&
        !hasValidSelection) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final currentSelection = ref.read(selectedHouseholdForSharingProvider);
        final isCurrentValid =
            currentSelection != null &&
            currentSelection.isNotEmpty &&
            householdList.any((h) => h.id == currentSelection);
        if (isCurrentValid) return;
        final preferredId =
            _resolveDefaultHouseholdId(householdList, selectedHouseholdState) ??
            householdList.first.id;
        ref.read(selectedHouseholdForSharingProvider.notifier).state =
            preferredId;
        if (!_isPortfolioHousehold(households, preferredId)) {
          _loadMembers(preferredId);
        }
      });
    }

    return MonekoInput(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Toggle switch for sharing
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    context.l10n.shareWithHousehold,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                      color: colorScheme.onSurface,
                    ),
                  ),
                ),
                AdaptiveSwitch(
                  value: _selectedAccountType == ActiveWalletType.household,
                  onChanged: (value) {
                    if (!value) {
                      final fallbackType =
                          _lastNonHouseholdAccountType ==
                              ActiveWalletType.household
                          ? ActiveWalletType.personal
                          : _lastNonHouseholdAccountType;
                      final fallbackId =
                          fallbackType == ActiveWalletType.personal
                          ? null
                          : _lastNonHouseholdHouseholdId;
                      _applyAccountSelection(
                        _AccountOption(
                          type: fallbackType,
                          householdId: fallbackId,
                          label: '',
                          isPortfolio:
                              fallbackType == ActiveWalletType.portfolio,
                        ),
                        userInitiated: true,
                      );
                      return;
                    }

                    final preferredId =
                        _selectedAccountHouseholdId ??
                        ref.read(selectedHouseholdForSharingProvider) ??
                        _resolveDefaultHouseholdId(
                          householdList,
                          selectedHouseholdState,
                        ) ??
                        householdList.first.id;

                    _applyAccountSelection(
                      _AccountOption(
                        type: ActiveWalletType.household,
                        householdId: preferredId,
                        label: '',
                        isPortfolio: false,
                      ),
                      userInitiated: true,
                    );
                  },
                ),
              ],
            ),
          ),

          // The Space row above owns selection; this section only edits splits.
          if (_selectedAccountType == ActiveWalletType.household &&
              householdList.isNotEmpty) ...[
            const SizedBox(height: 12),
            // Inline Split Editor (replaces previous button/secondary sheet)
            Builder(
              builder: (context) {
                if (_isLoadingMembers) {
                  return _buildSplitLoadingSkeleton(colorScheme);
                }
                if (_membersError != null) {
                  return _buildSplitError(colorScheme, _membersError!);
                }
                final activeHouseholdId =
                    selectedHousehold ?? widget.existingExpense?.householdId;
                final isPortfolioSelection = _isPortfolioHousehold(
                  households,
                  activeHouseholdId,
                );
                final isSharedSpace =
                    _selectedAccountType == ActiveWalletType.household &&
                    activeHouseholdId != null &&
                    !isPortfolioSelection;

                if (!isSharedSpace) {
                  return const SizedBox();
                }

                if (isPortfolioSelection) {
                  return Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: colorScheme.muted.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      context.l10n.selectHouseholdToConfigureSplit,
                      style: TextStyle(color: colorScheme.mutedForeground),
                    ),
                  );
                }

                // A cached household transaction can briefly arrive without
                // its split-group id. Until that relationship is resolved, do
                // not render a household default allocation as if it were the
                // saved split for this transaction.
                final isMoving = _isMovingToSharedSpace;
                if (isExistingExpense &&
                    (_isResolvingExistingSplit ||
                        (!_hasCheckedSplitGroup && !isMoving))) {
                  return _buildSplitLoadingSkeleton(colorScheme);
                }
                if (_isSplitUnreadable && !isMoving) {
                  return _buildSplitError(
                    colorScheme,
                    context.l10n.errorLoadingSplits,
                  );
                }

                if (_householdMembers == null || _householdMembers!.isEmpty) {
                  return Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: colorScheme.muted.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      context.l10n.selectHouseholdToConfigureSplit,
                      style: TextStyle(color: colorScheme.mutedForeground),
                    ),
                  );
                }

                final pendingExpense = isNewExpense
                    ? ref.read(pendingExpenseProvider)
                    : null;
                final currentAmount = pendingExpense?.amount ?? amount;
                // Moved, it stays unsplit only where automatic splitting is
                // off.
                final isConfirmedUnsplitExistingExpense = isMoving
                    ? _moveTarget?.autoSplitEnabled == false
                    : isExistingExpense &&
                          _hasCheckedSplitGroup &&
                          !_isResolvingExistingSplit &&
                          _effectiveSplitGroupId == null;
                final movedDefault =
                    isMoving && !isConfirmedUnsplitExistingExpense
                    ? _movedDefaultSplit(_householdMembers!, currentAmount)
                    : null;
                if (isMoving &&
                    !isConfirmedUnsplitExistingExpense &&
                    movedDefault == null) {
                  return _buildSplitError(
                    colorScheme,
                    context.l10n.errorLoadingSplits,
                  );
                }
                final showsMovedDefault =
                    movedDefault != null && _editedMovedSplitAmount == null;

                return GroupSplitEditorSection(
                  members: _householdMembers!,
                  selectedPayerUserId: _payerUserId,
                  isPayerUnknown: isMoving && _payerUserId == null,
                  onPayerChanged: (v) => setState(() {
                    _selectedPayerUserId = v;
                    _hasManuallyChangedPayer = v != _storedSplit?.payerUserId;
                  }),
                  totalAmount: currentAmount,
                  currencySymbol: currencySymbol,
                  initialSplitType: _customSplitType ?? movedDefault?.$1,
                  initialSplits: _customSplits ?? movedDefault?.$2,
                  splitEditorKey: ValueKey(
                    isMoving
                        // Shown again for another amount, until it is changed.
                        ? 'moved_${activeHouseholdId}_'
                              '${movedDefault == null ? 'new' : _editedMovedSplitAmount ?? currentAmount}'
                        : 'split_${activeHouseholdId}_${_initialSplitSignature ?? 'new'}',
                  ),
                  // Once the lookup completes with no group, the editor is a
                  // new allocation draft. Do not let its visual equal default
                  // be mistaken for a saved split on this transaction.
                  showNotYetSplitBanner: isConfirmedUnsplitExistingExpense,
                  notYetSplitMessage: isConfirmedUnsplitExistingExpense
                      ? isIncomeMode
                            ? context.l10n.incomeNotYetSplitBanner
                            : context.l10n.notYetSplitBanner
                      : null,
                  showSplitEditor:
                      !isConfirmedUnsplitExistingExpense ||
                      _isCreatingSplitForUnsplitExpense,
                  onCreateSplit: isConfirmedUnsplitExistingExpense
                      ? () => setState(
                          () => _isCreatingSplitForUnsplitExpense = true,
                        )
                      : null,
                  onSplitEdited: () => setState(() {
                    _hasEditedSplit = true;
                    if (showsMovedDefault) {
                      _editedMovedSplitAmount = currentAmount;
                    }
                  }),
                  onSplitChanged: (splitType, splits) {
                    // The editor also reports the default nobody changed.
                    if (movedDefault != null &&
                        _editedMovedSplitAmount == null) {
                      return;
                    }
                    setState(() {
                      _customSplitType = splitType;
                      _customSplits = splits;
                    });
                  },
                  isIncome: isIncomeMode,
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _handleEditCurrency(String currentCurrency) async {
    final selected = await showCurrencyPicker(
      context: context,
      currentCurrency: currentCurrency,
    );

    if (selected != null) {
      if (isNewExpense) {
        final current = ref.read(pendingExpenseProvider);
        if (current != null) {
          ref.read(pendingExpenseProvider.notifier).state = current.copyWith(
            currency: selected,
            currencySymbol: resolveCurrencySymbol(selected),
            currencyIsFallback: false,
          );
        }
      } else {
        setState(() {
          _editedCurrency = selected;
        });
      }
    }
  }

  // Edit handlers - update local state for both new and existing
  void _handleEditAmount(double currentAmount) async {
    final pendingExpense = isNewExpense
        ? ref.read(pendingExpenseProvider)
        : null;
    final isIncomeMode = isNewExpense
        ? (pendingExpense?.isIncome ?? widget.newExpense!.isIncome)
        : ((widget.existingExpense?.type?.toLowerCase() == 'income'));

    final displayCategory = isNewExpense && pendingExpense != null
        ? pendingExpense.category
        : category;

    final displayMerchant = isNewExpense && pendingExpense != null
        ? (pendingExpense.merchant?.trim().isNotEmpty == true
              ? pendingExpense.merchant
              : pendingExpense.merchantStructuredName)
        : merchantDisplayName;
    final displayDescription = isNewExpense && pendingExpense != null
        ? pendingExpense.description
        : description;

    final effectiveTitle =
        displayMerchant != null && displayMerchant.trim().isNotEmpty
        ? displayMerchant
        : (displayDescription != null && displayDescription.trim().isNotEmpty
              ? displayDescription
              : null);

    final colorScheme = Theme.of(context).colorScheme;
    final categoryColor = getCategoryColor(displayCategory, context);
    final categoryIcon = buildCategoryIcon(
      displayCategory,
      size: 12,
      savedIconKey: _displayCategoryIconKey,
    );
    final localizedCategory = _getLocalizedCategory(displayCategory);

    final header = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // Transaction Type Badge (Apple/YNAB luxury styling)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: isIncomeMode
                    ? colorScheme.success.withValues(alpha: 0.12)
                    : colorScheme.destructive.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(100),
                border: Border.all(
                  color: isIncomeMode
                      ? colorScheme.success.withValues(alpha: 0.2)
                      : colorScheme.destructive.withValues(alpha: 0.2),
                  width: 1,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isIncomeMode
                          ? colorScheme.success
                          : colorScheme.destructive,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    isIncomeMode ? context.l10n.income : context.l10n.expense,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: isIncomeMode
                          ? colorScheme.success
                          : colorScheme.destructive,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),

            // Category Badge
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: categoryColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(100),
                border: Border.all(
                  color: categoryColor.withValues(alpha: 0.25),
                  width: 1,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  categoryIcon,
                  const SizedBox(width: 6),
                  Text(
                    localizedCategory,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: colorScheme.foreground,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (effectiveTitle != null && effectiveTitle.trim().isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            effectiveTitle.trim(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: colorScheme.foreground,
            ),
          ),
          const SizedBox(height: 1),
        ],
      ],
    );

    final value = await showCalculatorKeypadSheet(
      context: context,
      initialValue: currentAmount == 0 ? '' : formatAmount(currentAmount),
      prefix: currencySymbol,
      currency: currency,
      header: header,
    );
    if (value == null) return;

    final amountCents = tryParseMoneyToCents(value);
    final parsed = amountCents != null ? centsToAmount(amountCents) : null;
    if (parsed == null || parsed <= 0) return;

    if (isNewExpense) {
      final current = ref.read(pendingExpenseProvider);
      if (current != null) {
        ref.read(pendingExpenseProvider.notifier).state = current.copyWith(
          amount: parsed,
        );
      }
    } else {
      setState(() {
        _editedAmount = parsed;
      });
    }
  }

  String? get _displayCategoryIconKey => isNewExpense
      ? ref.read(pendingExpenseProvider)?.categoryIconKey
      : _editedCategory == null
      ? widget.existingExpense?.categoryIconKey
      : _editedCategoryIconKey;

  void _handleEditCategory(
    String currentCategory,
    UserCategoryLists? lists,
  ) async {
    final isIncomeMode = isNewExpense
        ? (ref.read(pendingExpenseProvider)?.isIncome ??
              widget.newExpense!.isIncome)
        : ((widget.existingExpense?.type?.toLowerCase() == 'income'));

    final baseCategories = isIncomeMode
        ? (lists?.incomeCategories ?? getIncomeCategories())
        : (lists?.expenseCategories ?? getExpenseCategories());
    final next = await showCategoryPicker(
      context: context,
      currentCategory: currentCategory,
      isIncome: isIncomeMode,
      allCategories: baseCategories,
      onCreateCategory: (name) => createUserCustomCategory(
        ref: ref,
        name: name,
        isIncome: isIncomeMode,
      ),
    );

    if (!mounted || next == null) return;
    final iconKey = ref
        .read(userCategoryConfigProvider)
        .valueOrNull
        ?.iconForTransaction(next, isIncome: isIncomeMode);
    if (isNewExpense) {
      _hasPickedCategory = true;
      final current = ref.read(pendingExpenseProvider);
      if (current != null) {
        ref.read(pendingExpenseProvider.notifier).state = current.copyWith(
          category: next,
          categoryIconKey: iconKey,
          clearCategoryIcon: true,
        );
      }
      return;
    }

    setState(() {
      _editedCategory = next;
      _editedCategoryIconKey = iconKey;
    });
  }

  /// What a payment of the bank is once this sheet is saved.
  BankPaymentKind _bankPaymentKind(ExpenseEntry payment) => BankPaymentKind.of(
    applyTransactionUpdate(payment, {
      if (_editedCategory != null) 'category': _editedCategory,
      if (_editedKind?.kind case final kind?)
        'analytics_class': kind.analyticsClass(
          isIncome: payment.type?.toLowerCase() == 'income',
        ),
    }),
  );

  String _bankPaymentKindLabel(ExpenseEntry payment) {
    final l10n = context.l10n;
    if (_editedKind != null && _editedKind!.kind == null) {
      return l10n.bankPaymentLetMonekoDecide;
    }
    final kind = _bankPaymentKind(payment);
    final label = l10n.bankPaymentKindLabel(
      kind,
      isIncome: payment.type?.toLowerCase() == 'income',
    );
    final effect = l10n.bankPaymentEffect(kind);
    // Says why the totals are without it.
    return effect == l10n.bankPaymentDoesNotCount ? '$label · $effect' : label;
  }

  Future<void> _handleEditKind(ExpenseEntry payment) async {
    final isForPayee = payment.classificationSource == 'payee_answer';
    // What is said about a payee is up to the one whose bank it is.
    final isOwn = payment.userId == ref.read(authProvider).uid;
    final choice = await showBankPaymentKindSheet(
      context,
      isIncome: payment.type?.toLowerCase() == 'income',
      selected: _bankPaymentKind(payment),
      isForSimilar: isOwn ? _editedKind?.isForSimilar ?? isForPayee : null,
      canReset: BankPaymentKind.isAnswered(payment) && (isOwn || !isForPayee),
    );
    if (choice == null || !mounted) return;
    setState(() {
      _editedKind = (
        kind: choice.kind,
        // What was said about a payee can only be taken back for the payee.
        isForSimilar: choice.isForSimilar || choice.kind == null && isForPayee,
      );
    });
  }

  Future<void> _handleEditDate(DateTime currentDate) async {
    DateTime? result;
    final now = _effectiveNow;
    final latestDate = currentDate.isAfter(now) ? currentDate : now;

    if (Platform.isIOS) {
      final colorScheme = Theme.of(context).colorScheme;
      // Use Cupertino date picker for iOS
      result = await showCupertinoModalPopup<DateTime>(
        context: context,
        builder: (context) {
          DateTime tempDate = currentDate;
          return Container(
            height: 300,
            color: colorScheme.sheetBackground,
            child: Column(
              children: [
                // Header with Done button
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        color: colorScheme.sheetBorder,
                        width: 0.5,
                      ),
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      CupertinoButton(
                        padding: EdgeInsets.zero,
                        onPressed: () => Navigator.pop(context),
                        child: Text(context.l10n.cancel),
                      ),
                      CupertinoButton(
                        padding: EdgeInsets.zero,
                        onPressed: () => Navigator.pop(context, tempDate),
                        child: Text(context.l10n.done),
                      ),
                    ],
                  ),
                ),
                // Date picker
                Expanded(
                  child: CupertinoDatePicker(
                    mode: CupertinoDatePickerMode.date,
                    initialDateTime: currentDate,
                    minimumDate: DateTime(2020),
                    maximumDate: latestDate,
                    onDateTimeChanged: (DateTime value) {
                      tempDate = value;
                    },
                  ),
                ),
              ],
            ),
          );
        },
      );
    } else {
      // Use Material date picker for Android
      result = await showDatePicker(
        context: context,
        initialDate: currentDate,
        firstDate: DateTime(2020),
        lastDate: latestDate,
      );
    }

    if (result != null) {
      _hasEditedDate = true;
      if (isNewExpense) {
        final current = ref.read(pendingExpenseProvider);
        if (current != null) {
          ref.read(pendingExpenseProvider.notifier).state = current.copyWith(
            date: result,
          );
        }
      } else {
        setState(() {
          _editedDate = result;
        });
      }
    }
  }

  Future<void> _handleEditTime() async {
    TimeOfDay? result;

    if (defaultTargetPlatform == TargetPlatform.iOS) {
      final colorScheme = Theme.of(context).colorScheme;
      // Use Cupertino time picker for iOS
      final now = _effectiveNow;
      final initialDateTime = DateTime(
        now.year,
        now.month,
        now.day,
        _selectedTime.hour,
        _selectedTime.minute,
      );

      final dateTime = await showCupertinoModalPopup<DateTime>(
        context: context,
        builder: (context) {
          DateTime tempTime = initialDateTime;
          void closePicker([DateTime? value]) {
            if (!context.mounted || ModalRoute.of(context)?.isCurrent != true) {
              return;
            }
            Navigator.of(context).pop<DateTime>(value);
          }

          return Container(
            height: 300,
            color: colorScheme.sheetBackground,
            child: Column(
              children: [
                // Header with Done button
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        color: colorScheme.sheetBorder,
                        width: 0.5,
                      ),
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      CupertinoButton(
                        padding: EdgeInsets.zero,
                        onPressed: closePicker,
                        child: Text(context.l10n.cancel),
                      ),
                      CupertinoButton(
                        padding: EdgeInsets.zero,
                        onPressed: () => closePicker(tempTime),
                        child: Text(context.l10n.done),
                      ),
                    ],
                  ),
                ),
                // Time picker
                Expanded(
                  child: CupertinoDatePicker(
                    mode: CupertinoDatePickerMode.time,
                    initialDateTime: initialDateTime,
                    use24hFormat: false,
                    onDateTimeChanged: (DateTime value) {
                      tempTime = value;
                    },
                  ),
                ),
              ],
            ),
          );
        },
      );

      if (dateTime != null) {
        result = TimeOfDay(hour: dateTime.hour, minute: dateTime.minute);
      }
    } else {
      // Use Material time picker for Android
      result = await showTimePicker(
        context: context,
        initialTime: _selectedTime,
      );
    }

    if (mounted && result != null) {
      setState(() {
        _selectedTime = result!;
        _selectedTimeSecond = 0;
        _hasExplicitTransactionTime = true;
      });
    }
  }

  void _handleEditDescription(String? currentDescription) async {
    final colorScheme = Theme.of(context).colorScheme;
    final notePrefix = _generateNotePrefix();
    final initialDescription = () {
      if (currentDescription == null) return notePrefix;
      final trimmed = currentDescription.trimLeft();
      final isReceipt = trimmed.toLowerCase().startsWith('receipt:');
      return isReceipt ? notePrefix : currentDescription;
    }();
    final controller = TextEditingController(text: initialDescription);

    final result = await MonekoBottomSheet.show<String>(
      context: context,
      isScrollControlled: true,
      title: context.l10n.editNotes,
      onClose: () => Navigator.pop(context),
      onConfirm: () => Navigator.pop(context, controller.text),
      builder: (modalContext) {
        final rawBottomInset = MediaQuery.of(modalContext).viewInsets.bottom;
        final safeBottomInset = MediaQuery.of(modalContext).viewPadding.bottom;
        final minimumBottomPadding = max(20.0, safeBottomInset + 12);
        return Padding(
          padding: EdgeInsets.only(
            left: 20,
            right: 20,
            top: 8,
            bottom: rawBottomInset > 0 ? rawBottomInset : minimumBottomPadding,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                height: 140,
                decoration: BoxDecoration(
                  color: colorScheme.sheetElementBackground.withValues(
                    alpha: 0.5,
                  ),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: colorScheme.outlineVariant.withValues(alpha: 0.3),
                    width: 0.5,
                  ),
                ),
                child: TextField(
                  controller: controller,
                  autofocus: true,
                  maxLines: null,
                  expands: true,
                  textAlignVertical: TextAlignVertical.top,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w400,
                    color: colorScheme.onSurface,
                    letterSpacing: -0.2,
                  ),
                  decoration: InputDecoration(
                    hintText: context.l10n.addANote,
                    hintStyle: TextStyle(
                      color: colorScheme.onSurfaceVariant.withValues(
                        alpha: 0.4,
                      ),
                    ),
                    contentPadding: const EdgeInsets.all(16),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );

    if (result != null) {
      if (isNewExpense) {
        final current = ref.read(pendingExpenseProvider);
        if (current != null) {
          ref.read(pendingExpenseProvider.notifier).state = current.copyWith(
            description: result,
          );
          unawaited(_prefillRememberedCategory());
        }
      } else {
        setState(() {
          _editedDescription = result;
        });
      }
    }
  }

  Future<void> _handleEditMerchant(
    String? currentMerchant,
    bool isIncomeMode,
  ) async {
    final initialCandidates = isNewExpense
        ? (ref.read(pendingExpenseProvider)?.merchantCandidates ??
                  widget.newExpense?.merchantCandidates ??
                  const <ParsedMerchantCandidate>[])
              .map(
                (candidate) => MerchantSearchCandidate(
                  name: candidate.name,
                  domain: candidate.domain,
                  source: 'logo_dev',
                ),
              )
              .toList(growable: false)
        : const <MerchantSearchCandidate>[];
    final result = await showMerchantSelectionPage(
      context: context,
      title: isIncomeMode ? context.l10n.source : context.l10n.merchant,
      category: category,
      initialQuery: currentMerchant?.trim() ?? '',
      initialCandidates: initialCandidates,
    );

    if (!mounted || result == null) return;

    if (isNewExpense) {
      final current = ref.read(pendingExpenseProvider);
      if (current != null) {
        ref.read(pendingExpenseProvider.notifier).state = current.copyWith(
          merchant: result.merchant,
          merchantId: result.merchantId,
          merchantDomain: result.merchantDomain,
          merchantLogoUrl: null,
          merchantStructuredName: result.merchantName,
          merchantAutoResolutionBlocked: result.isCleared,
          merchantEvidenceDescriptor: result.isCustomText
              ? null
              : result.descriptor,
          merchantEvidenceAllowsStructuredLearning:
              result.allowsStructuredLearning,
          merchantCandidates: result.isCleared
              ? const []
              : current.merchantCandidates,
        );
        unawaited(_prefillRememberedCategory());
      }
    }
    setState(() {
      if (result.isCustomText || result.isCleared) {
        _editedMerchant = result.merchant;
        _hasEditedMerchant = true;
      }
      _editedMerchantId = result.merchantId;
      _editedMerchantDomain = result.merchantDomain;
      _editedMerchantStructuredName = result.merchantName;
      _editedMerchantEvidenceDescriptor = result.isCustomText
          ? null
          : result.descriptor;
      _editedMerchantEvidenceAllowsStructuredLearning =
          result.allowsStructuredLearning;
      _hasEditedMerchantIdentity = true;
    });

    if (result.isCleared) return;

    if (!mounted) return;
    final applyToOthers = await MonekoAlertDialog.show(
      context: context,
      title: context.l10n.applyMerchantToOtherTransactions,
      description: context.l10n.chooseTransactionsForMerchant,
      confirmLabel: context.l10n.continueAction,
      cancelLabel: context.l10n.cancel,
    );
    if (applyToOthers?.confirmed != true || !mounted) return;
    final householdScope = ref.read(householdScopeProvider);
    final filters = ref.read(homeFilterProvider);
    await showMerchantBulkUpdatePage(
      context: context,
      selection: result,
      excludedTransactionId: widget.existingExpense?.id,
      scope: MerchantBulkScope(
        userId: ref.read(authProvider).uid,
        householdId:
            householdScope.activeAccountType == ActiveWalletType.personal
            ? null
            : householdScope.activeAccountHouseholdId,
        selectedCurrency: filters.selectedCurrency,
        selectedCurrencies: filters.normalizedSelectedCurrencies,
      ),
    );
  }

  // ignore: unused_element
  Future<void> _showMerchantSearch(
    ExpenseEntry expense,
    String? initialQuery,
  ) async {
    final initialText = initialQuery?.trim() ?? '';
    final controller = _merchantSearchController ??= TextEditingController();
    controller.value = TextEditingValue(
      text: initialText,
      selection: TextSelection.collapsed(offset: initialText.length),
    );
    final tryAgain = context.l10n.tryAgain;
    var isSearching = false;
    var errorMessage = '';
    var candidates = <Map<String, String>>[];
    var searchGeneration = 0;
    var lastCompletedQuery = '';
    var hasSearched = false;
    Timer? debounce;

    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.sheetBackground,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) {
          Future<void> search() async {
            final query = controller.text.trim();
            if (query.isEmpty) return;
            if (query == lastCompletedQuery) return;
            final generation = ++searchGeneration;
            setSheetState(() {
              isSearching = true;
              errorMessage = '';
            });
            try {
              final response = await Supabase.instance.client.functions.invoke(
                'merchant-user-search',
                body: {
                  'action': 'search',
                  'query': query,
                  'transactionId': expense.id,
                },
              );
              final data = response.data is Map
                  ? Map<String, dynamic>.from(response.data as Map)
                  : <String, dynamic>{};
              final rawCandidates = data['candidates'] as List? ?? const [];
              if (!sheetContext.mounted || generation != searchGeneration) {
                return;
              }
              candidates = rawCandidates
                  .whereType<Map>()
                  .map(
                    (item) => Map<String, String>.fromEntries(
                      item.entries
                          .where((entry) => entry.value is String)
                          .map(
                            (entry) => MapEntry(
                              entry.key.toString(),
                              entry.value as String,
                            ),
                          ),
                    ),
                  )
                  .where(
                    (item) =>
                        item['name']?.isNotEmpty == true &&
                        item['domain']?.isNotEmpty == true,
                  )
                  .toList();
              lastCompletedQuery = query;
              hasSearched = true;
            } catch (_) {
              if (!sheetContext.mounted || generation != searchGeneration) {
                return;
              }
              errorMessage = tryAgain;
              hasSearched = true;
            } finally {
              if (sheetContext.mounted && generation == searchGeneration) {
                setSheetState(() => isSearching = false);
              }
            }
          }

          Future<void> selectCandidate(Map<String, String> candidate) async {
            final query = controller.text.trim();
            if (query.isEmpty) return;
            setSheetState(() => isSearching = true);
            try {
              final response = await Supabase.instance.client.functions.invoke(
                'merchant-user-search',
                body: {
                  'action': candidate['source'] == 'manual'
                      ? 'manual'
                      : 'select',
                  'query': query,
                  'transactionId': expense.id,
                  'selectedName': candidate['name'],
                  'selectedDomain': candidate['domain'],
                  'selectedSource': candidate['source'],
                  'selectedMerchantId': candidate['id'],
                },
              );
              final data = response.data is Map
                  ? Map<String, dynamic>.from(response.data as Map)
                  : <String, dynamic>{};
              if (data['success'] != true) {
                throw StateError('Merchant update failed');
              }
              if (!mounted) return;
              // Identity correction is deliberately distinct from editing the
              // user-facing merchant text.  The RPC changed merchant_id only;
              // retaining this sheet's original value prevents a later save
              // from rewriting "STARBUCKS 123" to a canonical label.
              ref.read(transactionsFeedRefreshSignalProvider.notifier).state +=
                  1;
              ref.read(dashboardRefreshSignalProvider.notifier).state += 1;
              if (sheetContext.mounted) {
                Navigator.of(sheetContext).pop();
              }
            } catch (_) {
              setSheetState(() {
                errorMessage = tryAgain;
                isSearching = false;
              });
            }
          }

          Future<void> clearMerchant() async {
            setSheetState(() => isSearching = true);
            try {
              final response = await Supabase.instance.client.functions.invoke(
                'merchant-user-search',
                body: {'action': 'clear', 'transactionId': expense.id},
              );
              final data = response.data is Map
                  ? Map<String, dynamic>.from(response.data as Map)
                  : <String, dynamic>{};
              if (data['success'] != true) {
                throw StateError('Merchant reset failed');
              }
              if (!mounted) return;
              ref.read(transactionsFeedRefreshSignalProvider.notifier).state +=
                  1;
              ref.read(dashboardRefreshSignalProvider.notifier).state += 1;
              if (sheetContext.mounted) Navigator.of(sheetContext).pop();
            } catch (_) {
              setSheetState(() {
                errorMessage = tryAgain;
                isSearching = false;
              });
            }
          }

          Future<void> addMerchantWebsite() async {
            final merchantName = controller.text.trim();
            if (merchantName.isEmpty) return;
            final website = await showMerchantEntrySheet(
              context: sheetContext,
              title: context.l10n.merchantWebsite,
              placeholder: 'https://example.com',
              initialValue: '',
              saveLabel: context.l10n.save,
              cancelLabel: context.l10n.cancel,
            );
            if (!sheetContext.mounted ||
                website == null ||
                website.value.isEmpty) {
              return;
            }
            await selectCandidate({
              'name': merchantName,
              'domain': website.value,
              'source': 'manual',
            });
          }

          return Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: controller,
                  autofocus: true,
                  onSubmitted: (_) {
                    debounce?.cancel();
                    search();
                  },
                  onChanged: (value) {
                    debounce?.cancel();
                    final query = value.trim();
                    if (query.isEmpty) {
                      searchGeneration += 1;
                      setSheetState(() {
                        candidates = [];
                        errorMessage = '';
                        isSearching = false;
                        hasSearched = false;
                      });
                      return;
                    }
                    debounce = Timer(const Duration(milliseconds: 400), search);
                  },
                  decoration: InputDecoration(
                    labelText: context.l10n.merchant,
                    suffixIcon: IconButton(
                      tooltip: context.l10n.search,
                      icon: const Icon(Icons.search),
                      onPressed: isSearching ? null : search,
                    ),
                  ),
                ),
                if (errorMessage.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(errorMessage),
                  ),
                if (expense.merchantId?.trim().isNotEmpty == true)
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: isSearching ? null : clearMerchant,
                      child: Text(
                        '${context.l10n.reset} ${context.l10n.merchant}',
                      ),
                    ),
                  ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: isSearching ? null : addMerchantWebsite,
                    child: Text(context.l10n.addMerchantWebsite),
                  ),
                ),
                if (isSearching)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: CircularProgressIndicator(),
                  ),
                if (!isSearching &&
                    controller.text.trim().isNotEmpty &&
                    candidates.isEmpty &&
                    hasSearched &&
                    errorMessage.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(context.l10n.noResultsFound),
                  ),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: candidates.length,
                    itemBuilder: (_, index) {
                      final candidate = candidates[index];
                      return ListTile(
                        leading: SizedBox.square(
                          dimension: 36,
                          child: MerchantCandidateLogo(
                            domain: candidate['domain']!,
                            fallback: const Icon(Icons.storefront_outlined),
                          ),
                        ),
                        title: Text(candidate['name']!),
                        subtitle: Text(candidate['domain']!),
                        onTap: isSearching
                            ? null
                            : () => selectCandidate(candidate),
                      );
                    },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
    debounce?.cancel();
  }

  /// The split settings of the Space an expense moves to, as they are now;
  /// offline, as last read.
  Future<Household?> _readMoveTarget(String householdId) async {
    final lastRead = _resolveHouseholdById(householdId);
    try {
      return await ref
              .read(householdRepositoryProvider)
              .getHousehold(householdId) ??
          lastRead;
    } catch (_) {
      return lastRead;
    }
  }

  /// The members of the Space an expense moves to; offline, as last read.
  Future<List<HouseholdMember>> _readMoveMembers(String householdId) async {
    try {
      return await ref
          .read(householdRepositoryProvider)
          .getHouseholdMembers(householdId);
    } catch (_) {
      if (!mounted) rethrow;
      final provider = householdMembersProvider(householdId);
      await ref.read(provider.notifier).load();
      if (!mounted) rethrow;
      final lastRead = ref.read(provider).valueOrNull ?? const [];
      if (lastRead.isEmpty) rethrow;
      return lastRead;
    }
  }

  Future<void> _loadMembers(String householdId) async {
    final read = ++_memberReads;
    setState(() {
      _isLoadingMembers = true;
      _membersError = null;
      _householdMembers = null;
    });

    try {
      final isMoving = _isMovingToSharedSpace;
      final target = isMoving ? _readMoveTarget(householdId) : null;
      final members = isMoving
          ? await _readMoveMembers(householdId)
          : await ref
                .read(householdRepositoryProvider)
                .getHouseholdMembers(householdId);
      final moveTarget = await target;

      if (mounted && read == _memberReads) {
        // If AI provided a payer hint (e.g. "paid by Bob"), resolve it to a
        // concrete household member userId once members are available.
        if (isNewExpense) {
          final pending = ref.read(pendingExpenseProvider) ?? widget.newExpense;
          final hint = pending?.payerHint;
          if (hint != null && hint.trim().isNotEmpty) {
            final resolved = resolveHouseholdPayerUserIdFromHint(
              members: members,
              hint: hint,
            );

            if (resolved != null && resolved.isNotEmpty) {
              final current = _selectedPayerUserId;
              final currentIsValid =
                  current != null && members.any((m) => m.userId == current);
              final currentIsDefault = current == ref.read(authProvider).uid;
              if (!currentIsValid || currentIsDefault) {
                _selectedPayerUserId = resolved;
              }
            }
          }
        }

        // Validate that _selectedPayerUserId exists in members
        // This is critical for the "Who paid" dropdown to work correctly
        final currentPayerId = _selectedPayerUserId;
        final payerExists = members.any((m) => m.userId == currentPayerId);

        final validPayerId = resolveHouseholdPayerAfterMemberLoad(
          currentPayerUserId: currentPayerId,
          currentMemberUserIds: members
              .map((member) => member.userId)
              .toList(growable: false),
          isNewExpense: isNewExpense,
          hasExistingSplitGroup: _effectiveSplitGroupId != null,
        );

        if (payerExists) {
        } else if (!isNewExpense && _effectiveSplitGroupId != null) {
        } else {}

        setState(() {
          _householdMembers = members;
          _moveTarget = moveTarget;
          _selectedPayerUserId = validPayerId;
        });

        // Seed the split editor with the household's saved default split
        // template so users immediately see the configured behaviour for new
        // expenses. Only applies when adding a fresh expense (not income,
        // not editing), and when no explicit split has been set yet.
        _maybeSeedAutoSplitDefaults(householdId: householdId, members: members);
      }
    } catch (error) {
      if (mounted && read == _memberReads) {
        setState(() {
          _membersError = '${context.l10n.errorLoadingMembers}: $error';
        });
      }
    } finally {
      if (mounted && read == _memberReads) {
        setState(() {
          _isLoadingMembers = false;
        });
      }
    }
  }

  /// Resolve the Household entity for the given id by consulting the cached
  /// providers (user households list first, then the per-id provider).
  Household? _resolveHouseholdById(String householdId) {
    final userId = ref.read(authProvider).uid;
    final cachedList =
        ref.read(userHouseholdsProvider(userId)).asData?.value ??
        const <Household>[];
    for (final household in cachedList) {
      if (household.id == householdId) return household;
    }
    return ref.read(householdProvider(householdId)).valueOrNull;
  }

  /// For a fresh transaction the user is logging into a household,
  /// pre-populate the split editor with the household's saved default split
  /// template. If the user manually edits the splits the change wins; the
  /// backend also enforces the same rules as a safety net.
  void _maybeSeedAutoSplitDefaults({
    required String householdId,
    required List<HouseholdMember> members,
  }) {
    if (!isNewExpense) return;
    if (members.isEmpty) return;
    if (_customSplits != null || _customSplitType != null) return;
    final pending = ref.read(pendingExpenseProvider) ?? widget.newExpense;

    final household = _resolveHouseholdById(householdId);
    if (household == null || household.isPortfolio) return;
    final heldSplits = _heldSplits(householdId);
    if (heldSplits == null && !household.autoSplitEnabled) return;
    final config = heldSplits ?? household.autoSplitConfig;
    if (config == null || config.isEmpty) return;

    var splitType = resolveStoredSplitType(config, fallback: SplitType.equal);
    if (splitType == SplitType.equal && heldSplits == null) return;

    final totalAmount = pending?.amount ?? amount;
    final seededSplits = deserializeStoredSplitConfig(
      members: members,
      totalAmount: totalAmount,
      config: config,
    );
    // An equal split of some members only: the others have no share.
    if (splitType == SplitType.equal &&
        seededSplits.any((split) => !split.includedInAmount)) {
      splitType = SplitType.shares;
    }
    final resolvedSplits = resolveStoredSplitsForTransaction(
      splitType: splitType,
      splits: seededSplits,
      config: config,
      totalAmount: totalAmount,
    );
    if (!mounted) return;
    setState(() {
      _customSplitType = splitType;
      _customSplits = resolvedSplits;
    });
  }

  Future<String?> _resolveSplitGroupIdForExistingExpense({
    bool loadSplitConfig = false,
  }) async {
    final cacheOwnerId = ref.read(authProvider).uid;
    bool ownsRead() => mounted && ref.read(authProvider).uid == cacheOwnerId;
    final expense = widget.existingExpense;
    if (expense == null) return null;

    _setExistingSplitResolving(true);
    try {
      final accountTarget = _resolveAccountTarget();
      final isSharedSpace =
          accountTarget.householdId != null && !accountTarget.isPortfolio;
      if (!isSharedSpace) {
        _markSplitCheck();
        return null;
      }

      if (loadSplitConfig) _isSplitUnreadable = false;
      final ({household_split.ExpenseSplitGroup? split})? waiting;
      try {
        waiting = await _readWaitingSplit(expense);
      } catch (_) {
        _isSplitUnreadable = true;
        _markSplitCheck();
        return null;
      }
      if (!ownsRead()) return null;
      // A change sent while this form is open left the split it says.
      if (waiting != null || loadSplitConfig) _waitingSplit = waiting;
      if (waiting != null) {
        final split = waiting.split;
        _hasNoPreviousSplit = split == null;
        _markSplitCheck(resolvedId: split?.id);
        if (split != null && loadSplitConfig) {
          await _loadExistingSplitConfiguration(split.id);
        }
        return split?.id;
      }

      final existingId = expense.splitGroupId?.trim();
      if (existingId != null && existingId.isNotEmpty) {
        _markSplitCheck(resolvedId: existingId);
        if (loadSplitConfig) {
          await _loadExistingSplitConfiguration(existingId);
        }
        return existingId;
      }

      final householdId = expense.householdId;
      if (householdId == null || householdId.isEmpty) {
        _markSplitCheck();
        return null;
      }

      // Try the cached snapshot first. If it does not contain the group, force
      // one fresh read before treating the transaction as genuinely unsplit.
      // Newly-created local rows retain a few short retries while their split
      // write is still being persisted.
      final isRecentlyCreated =
          DateTime.now()
              .toUtc()
              .difference(expense.createdAt.toUtc())
              .inSeconds <
          15;
      final maxAttempts = isRecentlyCreated ? 5 : 2;

      try {
        for (int attempt = 1; attempt <= maxAttempts; attempt++) {
          if (!ownsRead()) return null;

          final params = HouseholdSplitsParams(householdId: householdId);
          final List<household_split.ExpenseSplitGroup> splits;
          if (attempt > 1) {
            if (isRecentlyCreated) {
              await Future.delayed(const Duration(milliseconds: 500));
              if (!ownsRead()) return null;
            }
            final remoteSplits = await ref
                .read(householdRepositoryProvider)
                .getHouseholdSplits(householdId: householdId);
            if (!ownsRead()) return null;
            await cacheHouseholdSplitsSnapshot(
              userId: cacheOwnerId,
              params: params,
              splits: remoteSplits,
            );
            if (!ownsRead()) return null;
            ref.invalidate(householdSplitsProvider(params));
            final optimisticSplits =
                ref.read(householdOptimisticSplitsProvider)[householdId] ??
                const <household_split.ExpenseSplitGroup>[];
            splits = mergeHouseholdSplits(remoteSplits, optimisticSplits);
          } else {
            splits = await _readListening(
              householdSplitsProvider(params).future,
            );
          }
          if (!ownsRead()) return null;

          household_split.ExpenseSplitGroup? match;
          for (final group in splits) {
            if (group.expenseId == expense.id) {
              match = group;
              break;
            }
          }

          if (match != null) {
            _markSplitCheck(resolvedId: match.id);
            if (loadSplitConfig) {
              await _loadExistingSplitConfiguration(match.id);
            }
            return match.id;
          }
        }

        _hasNoPreviousSplit = true;
        _markSplitCheck();
        return null;
      } catch (error) {
        _markSplitCheck();
        return null;
      }
    } finally {
      _setExistingSplitResolving(false);
    }
  }

  /// What the waiting changes of [expense] make of its split. Null when none
  /// concerns it, or when it is still shown from the save itself.
  Future<({household_split.ExpenseSplitGroup? split})?> _readWaitingSplit(
    ExpenseEntry expense,
  ) async {
    final householdId = expense.householdId;
    if (householdId == null || householdId.isEmpty) return null;
    final shown =
        ref.read(householdOptimisticSplitsProvider)[householdId] ??
        const <household_split.ExpenseSplitGroup>[];
    if (shown.any((group) => group.expenseId == expense.id)) return null;
    return _readListening(
      waitingExpenseSplitProvider((
        householdId: householdId,
        expenseId: expense.id,
      )).future,
    );
  }

  /// Reads [provider] with a listener. Without one a refresh meanwhile gives
  /// the read up for good: its future never completes.
  Future<T> _readListening<T>(ProviderListenable<Future<T>> provider) async {
    final subscription = ref.listenManual(provider, (_, _) {});
    try {
      return await subscription.read();
    } finally {
      subscription.close();
    }
  }

  void _setExistingSplitResolving(bool value) {
    if (!mounted) {
      _isResolvingExistingSplit = value;
      return;
    }
    setState(() => _isResolvingExistingSplit = value);
  }

  Widget _buildSplitError(ColorScheme colorScheme, String message) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.destructive.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline, color: colorScheme.destructive, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: colorScheme.destructive),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSplitLoadingSkeleton(ColorScheme colorScheme) {
    Widget placeholder({required double width}) => Container(
      width: width,
      height: 14,
      decoration: BoxDecoration(
        color: colorScheme.skeletonBase,
        borderRadius: BorderRadius.circular(7),
      ),
    );

    return Semantics(
      label: context.l10n.loadingSavedSplit,
      child: MonekoInput(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [placeholder(width: 74), placeholder(width: 96)],
            ),
            const SizedBox(height: 18),
            placeholder(width: 126),
            const SizedBox(height: 12),
            placeholder(width: double.infinity),
            const SizedBox(height: 10),
            placeholder(width: double.infinity),
          ],
        ),
      ),
    );
  }

  void _markSplitCheck({String? resolvedId}) {
    final sanitized = resolvedId?.trim();
    if (mounted) {
      setState(() {
        _hasCheckedSplitGroup = true;
        if (sanitized != null && sanitized.isNotEmpty) {
          _resolvedSplitGroupId = sanitized;
        }
      });
    } else {
      _hasCheckedSplitGroup = true;
      if (sanitized != null && sanitized.isNotEmpty) {
        _resolvedSplitGroupId = sanitized;
      }
    }
  }

  SplitType _normalizeUiSplitTypeForEditor(SplitType type) {
    // The editor UI currently exposes Amount / Percent / Share. Represent Equal
    // splits as Amount so users see a selected chip and can edit amounts.
    return type == SplitType.equal ? SplitType.amount : type;
  }

  String _buildSplitSignature(SplitType type, List<MemberSplit> splits) {
    final effectiveType = _normalizeUiSplitTypeForEditor(type);
    final entries = splits.map((split) {
      final userId = split.member.userId;
      switch (effectiveType) {
        case SplitType.amount:
          final cents = ((split.amount ?? 0) * 100).round();
          return MapEntry(userId, cents.toString());
        case SplitType.percentage:
          final basisPoints = ((split.percentage ?? 0) * 100)
              .round(); // 100.00% = 10000
          return MapEntry(userId, basisPoints.toString());
        case SplitType.shares:
          final shares = (split.shares ?? 0) > 0 ? split.shares : null;
          return MapEntry(userId, shares?.toString() ?? 'n');
        case SplitType.equal:
          // Normalized above, but keep a safe fallback.
          final cents = ((split.amount ?? 0) * 100).round();
          return MapEntry(userId, cents.toString());
      }
    }).toList()..sort((a, b) => a.key.compareTo(b.key));

    return '${effectiveType.name}|${entries.map((e) => '${e.key}:${e.value}').join(',')}';
  }

  /// Load existing split configuration from database
  Future<void> _loadExistingSplitConfiguration(String splitGroupId) async {
    final cacheOwnerId = ref.read(authProvider).uid;
    bool ownsRead() => mounted && ref.read(authProvider).uid == cacheOwnerId;

    try {
      final householdId = widget.existingExpense!.householdId;
      if (householdId == null) return;

      final optimisticSplits = [
        ?_waitingSplit?.split,
        ...?ref.read(householdOptimisticSplitsProvider)[householdId],
      ];

      final params = HouseholdSplitsParams(householdId: householdId);
      final cachedSplits = await _readListening(
        householdSplitsProvider(params).future,
      );
      if (!ownsRead()) return;
      List<household_split.ExpenseSplitGroup> splitsAsync =
          mergeHouseholdSplits(cachedSplits, optimisticSplits);
      final hasCachedMatch = splitsAsync.any(
        (group) =>
            group.id == splitGroupId ||
            group.expenseId == widget.existingExpense!.id,
      );

      if (!hasCachedMatch) {
        try {
          final remoteSplits = await ref
              .read(householdRepositoryProvider)
              .getHouseholdSplits(householdId: householdId);
          if (!ownsRead()) return;
          unawaited(
            cacheHouseholdSplitsSnapshot(
              userId: cacheOwnerId,
              params: params,
              splits: remoteSplits,
            ),
          );
          splitsAsync = mergeHouseholdSplits(remoteSplits, optimisticSplits);
        } catch (_) {
          if (!ownsRead()) return;
          splitsAsync = await _readListening(
            householdSplitsProvider(params).future,
          );
        }
      }
      if (!ownsRead()) return;

      // Find the split group for this expense
      final splitGroup = splitsAsync.firstWhere(
        (g) =>
            g.id == splitGroupId || g.expenseId == widget.existingExpense!.id,
        orElse: () => throw Exception('Split group not found'),
      );

      // Meanwhile moved to another Space: only who paid matters there.
      bool hasLeftSpace() => _resolveAccountTarget().householdId != householdId;
      if (mounted) {
        setState(() {
          _previousSplitPayerUserId = splitGroup.payerUserId;
          if (!hasLeftSpace()) _selectedPayerUserId = splitGroup.payerUserId;
        });
      }
      if (hasLeftSpace()) return;

      if (splitGroup.splitLines == null || splitGroup.splitLines!.isEmpty) {
        throw StateError('The stored split has no parts');
      }

      // Wait for members to load first (with timeout to prevent infinite loop)
      const maxWaitTime = Duration(seconds: 10);
      final waitStart = DateTime.now();
      while (_householdMembers == null && _isLoadingMembers) {
        if (DateTime.now().difference(waitStart) > maxWaitTime) {
          return;
        }
        await Future.delayed(const Duration(milliseconds: 100));
        if (!ownsRead()) return;
      }

      if (_householdMembers == null || hasLeftSpace()) {
        return;
      }

      const uiSplitType = SplitType.amount;

      final memberSplits = storedMemberSplits(splitGroup, _householdMembers!);

      if (!mounted) return;

      final signature = _buildSplitSignature(uiSplitType, memberSplits);

      setState(() {
        if (!_hasManuallyChangedPayer) {
          _selectedPayerUserId = splitGroup.payerUserId;
        }
        _customSplitType = uiSplitType;
        _customSplits = memberSplits;
        _initialSplitSignature = signature;
        _storedSplit = splitGroup;
        _hasEditedSplit = false;
      });
    } catch (error) {
      // It has one that is not known here: none is made up.
      if (ownsRead()) setState(() => _isSplitUnreadable = true);
    }
  }

  Future<ExpenseEntry?> _writeOptimisticTransactionToLocalStore({
    required ProviderContainer container,
    required ExpenseEntry optimisticEntry,
    required TransactionMutationMetadata mutationMetadata,
    required AppUser user,
    required ParsedExpense expense,
    required String? householdId,
    required String? accountId,
    required bool isWalletKnown,
    required bool isPortfolio,
    required bool canUseHouseholdSplits,
    required SplitType? customSplitType,
    required List<MemberSplit>? customSplits,
    required String? payerUserId,
    required String? localImagePath,
    required String categorySource,
    AiInputPocket? pocket,
  }) async {
    final pocketId = pocket?.id;
    File? queuedReceipt;
    try {
      final database = await container.read(localDatabaseProvider.future);
      final heldReceipt = _heldPayload['localReceiptImagePath'] as String?;
      final keepsReceipt = heldReceipt != null && heldReceipt == localImagePath;
      if (!expense.isIncome &&
          !keepsReceipt &&
          localImagePath?.trim().isNotEmpty == true) {
        // Picker paths can disappear after OS cache cleanup. The outbox owns
        // an immutable copy, never the picker or AI capture's original file.
        final root = await getApplicationSupportDirectory();
        final directory = await Directory(
          '${root.path}/queued_receipts/${MonekoDatabase.queuedReceiptOwnerFolder(user.uid)}',
        ).create(recursive: true);
        queuedReceipt = File('${directory.path}/${optimisticEntry.id}.image');
        try {
          final bytes = await File(localImagePath!).readAsBytes();
          await queuedReceipt.writeAsBytes(bytes, flush: true);
        } on PathNotFoundException {
          // Keep the intended attachment path so replay can surface its loss.
        }
      }
      if (container.read(authProvider).uid != user.uid) {
        throw StateError('Transaction owner is not active');
      }
      final receiptPath = keepsReceipt ? heldReceipt : queuedReceipt?.path;
      final localEntry = optimisticEntry.copyWith(
        localReceiptImagePath: receiptPath,
      );
      final requestBody = {
        ...mutationMetadata.toRequestJson(),
        'userId': user.uid,
        'amount': expense.amount,
        'category': expense.category.isNotEmpty
            ? expense.category
            : 'uncategorized',
        'categoryAlreadyResolved': true,
        'categorySource': categorySource,
        if (expense.categoryIconKey != null)
          'categoryIconKey': expense.categoryIconKey,
        'currency': expense.currency,
        if (expense.currencyIsFallback) 'currencyIsFallback': true,
        'date': formatDateOnlyYmd(expense.date),
        'clientCreatedAt': optimisticEntry.createdAt.toUtc().toIso8601String(),
        'description': expense.description,
        'merchant': expense.merchant,
        if (expense.merchantId?.isNotEmpty == true)
          'merchantId': expense.merchantId,
        if (!expense.isIncome ||
            expense.merchantStructuredName?.isNotEmpty == true)
          'merchantStructuredName': expense.merchantStructuredName,
        if (expense.merchantAutoResolutionBlocked)
          'merchantAutoResolutionBlocked': true,
        if (expense.merchantEvidenceDescriptor?.isNotEmpty == true)
          'merchantEvidenceDescriptor': expense.merchantEvidenceDescriptor,
        if (expense.merchantEvidenceAllowsStructuredLearning)
          'merchantEvidenceAllowStructured': true,
        if (expense.breakdown != null) 'breakdown': expense.breakdown,
        if (householdId != null) ...{
          'householdId': householdId,
          'isPortfolio': isPortfolio,
        },
        if (isWalletKnown) 'accountId': accountId,
        if (canUseHouseholdSplits && payerUserId != null)
          'payerUserId': payerUserId,
        if (canUseHouseholdSplits &&
            customSplitType != null &&
            customSplits != null)
          'customSplits': _customSplitsPayload(customSplitType, customSplits)
        else if (canUseHouseholdSplits)
          // The members could not be loaded to show it.
          'customSplits': ?_heldSplits(householdId),
        if (localImagePath == null)
          'receiptImageUrl': ?_heldBody['receiptImageUrl'],
        // Push confirmation to the saving user only once the server stores it.
        'actorNotification': const {'version': 1},
        // Explicit Pocket: saved with the expense in one transaction, or the
        // whole save is rejected.
        if (pocketId != null && !expense.isIncome) 'pocketId': pocketId,
      };
      final payload = {
        ...mutationMetadata.toRequestJson(),
        'aiCaptureId': ?_heldPayload['aiCaptureId'],
        'transaction': localEntry.toJson(),
        'functionName': expense.isIncome ? 'save-income' : 'save-expense',
        'requestBody': requestBody,
        if (pocketId != null && !expense.isIncome && pocket != null)
          'pocketSelection': pocket.toJson(),
        'localReceiptImagePath': ?receiptPath,
      };
      final held = widget.heldSave?.mutation;
      if (held != null) {
        final corrected = await database.requeueReviewedTransactionCreate(
          clientMutationId: held.clientMutationId,
          expectedPayloadJson: held.payloadJson,
          payload: payload,
          replacesEdits: true,
          entry: localEntry.copyWith(
            clientMutationId: mutationMetadata.clientMutationId,
            idempotencyKey: mutationMetadata.idempotencyKey,
          ),
        );
        if (!corrected) throw StateError('The held entry changed meanwhile');
        return localEntry;
      }
      await database.writeOptimisticTransaction(
        entry: localEntry,
        clientMutationId: mutationMetadata.clientMutationId,
        operation: 'create',
        payload: payload,
      );
      return localEntry;
    } catch (_) {
      try {
        await queuedReceipt?.delete();
      } on FileSystemException {
        // The uncommitted file may not exist.
      }
      return null;
    }
  }

  Map<String, dynamic> _customSplitsPayload(
    SplitType splitType,
    List<MemberSplit> splits,
  ) => buildCustomSplitsPayload(splitType: splitType, splits: splits)!;

  /// Says why the server would refuse the chosen split, before it is sent.
  bool _refusesSplit(double totalAmount) {
    final type = _customSplitType;
    final splits = _customSplits;
    if (type == null ||
        splits == null ||
        splits.isEmpty ||
        splitValuesAddUp(
          type: type,
          splits: splits,
          totalAmount: totalAmount,
        )) {
      return false;
    }
    final symbol = resolveCurrencySymbol(currency);
    AppToast.error(
      context,
      type == SplitType.percentage
          ? context.l10n.percentagesMustTotal100
          : context.l10n.splitAmountsMustEqual(
              symbol,
              formatLocalizedNumber(
                context,
                double.parse(formatAmount(totalAmount)),
              ),
              symbol,
            ),
    );
    return true;
  }

  household_split.ExpenseSplitGroup? _buildOptimisticSplitGroupForSheet({
    required String expenseId,
    required String? householdId,
    required bool canUseHouseholdSplits,
    required double totalAmount,
    required String currency,
    required String? description,
    required Household? household,
    String? splitGroupId,
    bool isIncome = false,
  }) {
    if (!canUseHouseholdSplits || householdId == null || householdId.isEmpty) {
      return null;
    }
    // Nobody was shown as the payer of a move, so no debt is made up.
    if (_isMovingToSharedSpace && _payerUserId == null) return null;
    final payerUserId = _payerUserId ?? ref.read(authProvider).uid;
    final rawCustomSplits =
        _customSplitType != null &&
            _customSplits != null &&
            _customSplits!.isNotEmpty
        ? _customSplitsPayload(_customSplitType!, _customSplits!)
        : null;

    return buildOptimisticHouseholdSplitGroup(
      householdId: householdId,
      expenseId: expenseId,
      payerUserId: payerUserId,
      totalAmount: totalAmount,
      currency: currency,
      members: _householdMembers ?? const <HouseholdMember>[],
      autoSplitEnabled: household?.autoSplitEnabled ?? false,
      autoSplitConfig: household?.autoSplitConfig,
      rawCustomSplits: rawCustomSplits,
      description: description,
      splitGroupId: splitGroupId,
      keepSemanticallyEqualCustomSplits: true,
      isIncome: isIncome,
    );
  }

  Future<void> _handleNewTransactionOptimisticSave() async {
    final user = ref.read(authProvider);
    final accountTarget = _resolveAccountTarget();
    final effectiveHouseholdId = accountTarget.householdId;
    final isEffectivePortfolio = accountTarget.isPortfolio;
    final isSharedHousehold =
        _selectedAccountType == ActiveWalletType.household &&
        effectiveHouseholdId != null;
    final activeHousehold = effectiveHouseholdId == null
        ? null
        : _resolveHouseholdById(effectiveHouseholdId);
    final hasEditableSplitConfig =
        _customSplitType != null && _customSplits?.isNotEmpty == true;
    final canUseHouseholdSplits =
        isSharedHousehold &&
        !isEffectivePortfolio &&
        (activeHousehold?.autoSplitEnabled != false ||
            hasEditableSplitConfig ||
            _heldSplits(effectiveHouseholdId) != null);

    if (isEffectivePortfolio) {
      _selectedPayerUserId = user.uid;
      _customSplitType = null;
      _customSplits = null;
    }

    final expense = ref.read(pendingExpenseProvider);
    if (expense == null) {
      AppToast.error(context, context.l10n.noTransactionToSave);
      return;
    }

    // A new manual entry starts at 0: guide the user to the amount instead of
    // treating the missing input as an app error to report.
    if (expense.amount <= 0) {
      AppToast.warning(
        context,
        context.l10n.pleaseEnterAValidAmountGreaterThan0,
      );
      _handleEditAmount(expense.amount);
      return;
    }

    if (canUseHouseholdSplits && _refusesSplit(expense.amount)) return;

    final accountsAsync = ref.read(
      walletsByCurrencyProvider(
        WalletsCurrencyQuery(
          householdId: effectiveHouseholdId,
          currency: expense.currency,
        ),
      ),
    );
    final availableAccounts =
        accountsAsync.valueOrNull ?? const <WalletEntity>[];
    var selectedFinancialAccountId =
        _selectedFinancialAccountId ?? widget.existingExpense?.walletId;
    final hasSelectedFinancialAccount =
        selectedFinancialAccountId != null &&
        availableAccounts.any(
          (account) => account.id == selectedFinancialAccountId,
        );
    // "No wallet" saves an explicit null wallet: unassigned. A held entry keeps
    // its wallet while the list is not loaded.
    if (!hasSelectedFinancialAccount &&
        !_hasChosenNoWallet &&
        (!_isHeldSave || accountsAsync.hasValue)) {
      selectedFinancialAccountId = _resolveDefaultFinancialAccountId(
        availableAccounts,
      );
    }
    // While the wallet list is not loaded the row shows no wallet, but nobody
    // chose "No wallet". The server gives an entry without the field its
    // primary wallet; an explicit null would keep it unassigned.
    final isWalletKnown =
        accountsAsync.hasValue ||
        _hasChosenNoWallet ||
        selectedFinancialAccountId != null;

    final expenseLocalDate = DateTime(
      expense.date.year,
      expense.date.month,
      expense.date.day,
    );
    final expenseDateTime = DateTime(
      expenseLocalDate.year,
      expenseLocalDate.month,
      expenseLocalDate.day,
      _selectedTime.hour,
      _selectedTime.minute,
      _selectedTimeSecond,
    );
    final expenseWithTime = expense.copyWith(
      date: expenseDateTime,
      transactionTime: _hasExplicitTransactionTime
          ? '${_selectedTime.hour.toString().padLeft(2, '0')}:'
                '${_selectedTime.minute.toString().padLeft(2, '0')}:'
                '${_selectedTimeSecond.toString().padLeft(2, '0')}'
          : null,
    );
    // The category is saved exactly as shown. The backend is told whether the
    // user chose it so it never replaces a deliberate choice.
    final categorySource = _hasPickedCategory
        ? 'user'
        : _prefilledCategory != null &&
              expenseWithTime.category == _prefilledCategory
        ? 'suggested'
        : _heldBody['categorySource'] as String? ?? 'default';
    if (!mounted) {
      return;
    }
    if (!context.mounted) {
      return;
    }
    final held = widget.heldSave?.mutation;
    final optimisticId = held?.entityId ?? makeOptimisticTransactionId();
    final mutationMetadata = held == null
        ? buildTransactionMutationMetadata(optimisticId)
        : TransactionMutationMetadata(
            clientRecordId: optimisticId,
            clientMutationId: held.clientMutationId,
            idempotencyKey: _heldBody['idempotencyKey'] as String,
          );
    final explicitCreatedAt = _hasExplicitTransactionTime
        ? utcInstantFromEffectiveLocalDateTime(
            localDateTimeWall: expenseDateTime,
            preferredTimezone: _entryTimezone,
          )
        : null;
    final optimisticSplitGroup = _buildOptimisticSplitGroupForSheet(
      expenseId: optimisticId,
      householdId: effectiveHouseholdId,
      canUseHouseholdSplits: canUseHouseholdSplits && !expenseWithTime.isIncome,
      totalAmount: expenseWithTime.amount,
      currency: expenseWithTime.currency,
      description: expenseWithTime.description,
      household: activeHousehold,
    );
    final optimisticEntry = buildOptimisticEntry(
      transaction: expenseWithTime,
      optimisticId: optimisticId,
      userId: user.uid,
      householdId: effectiveHouseholdId,
      accountId: selectedFinancialAccountId,
      type: expenseWithTime.isIncome ? 'income' : 'expense',
      splitGroupId: optimisticSplitGroup?.id,
      createdAt: explicitCreatedAt,
    );
    final container = ProviderScope.containerOf(context, listen: false);
    final rootNavigator = Navigator.of(context, rootNavigator: true);
    final toastContext = rootNavigator.context;
    if (!toastContext.mounted) {
      return;
    }
    final successMessage = expenseWithTime.isIncome
        ? (isSharedHousehold
              ? context.l10n.incomeSavedAndShared
              : context.l10n.incomeSaved)
        : context.l10n.expenseSaved;
    final localEntry = await _writeOptimisticTransactionToLocalStore(
      container: container,
      optimisticEntry: optimisticEntry,
      mutationMetadata: mutationMetadata,
      user: user,
      expense: expenseWithTime,
      householdId: effectiveHouseholdId,
      accountId: selectedFinancialAccountId,
      isWalletKnown: isWalletKnown,
      isPortfolio: isEffectivePortfolio,
      canUseHouseholdSplits: canUseHouseholdSplits,
      customSplitType: _customSplitType,
      customSplits: _customSplits,
      payerUserId: _selectedPayerUserId,
      localImagePath:
          expenseWithTime.localImagePath ??
          _localImagePath ??
          widget.localImagePath,
      categorySource: categorySource,
      pocket: expenseWithTime.isIncome ? null : _explicitPocket(),
    );
    if (localEntry == null) {
      if (mounted) {
        AppToast.error(
          context,
          context.l10n.failedToSave(context.l10n.tryAgain),
        );
      }
      return;
    }
    // SQLite now owns both the row and its save intent, even if the sheet closed.
    if (!mounted ||
        !toastContext.mounted ||
        container.read(authProvider).uid != user.uid) {
      scheduleMobileOutboxDrain(container);
      return;
    }

    if (held != null) {
      // What the screens still show of the entry as it was refused.
      removeOptimisticTransactionWithContainer(
        container: container,
        optimisticId: optimisticId,
        householdId: _heldBody['householdId'] as String?,
      );
      container
          .read(householdOptimisticSplitsProvider.notifier)
          .removeSplitByExpenseIdAcrossHouseholds(optimisticId);
      container
          .read(incomeSaveProvider.notifier)
          .reconcileQueuedIncome(optimisticId, null);
    }
    if (expenseWithTime.isIncome) {
      container
          .read(incomeSaveProvider.notifier)
          .publishQueuedIncome(IncomeEntry.fromJson(localEntry.toJson()));
    }
    addOptimisticTransactionWithContainer(
      container: container,
      entry: localEntry,
      householdId: effectiveHouseholdId,
    );
    if (optimisticSplitGroup != null && effectiveHouseholdId != null) {
      container
          .read(householdOptimisticSplitsProvider.notifier)
          .addSplitGroup(effectiveHouseholdId, optimisticSplitGroup);
    }
    ref.read(transactionsFeedRefreshSignalProvider.notifier).state += 1;
    ref.read(dashboardRefreshSignalProvider.notifier).state += 1;
    ref.read(dashboardCurrencySummariesRefreshSignalProvider.notifier).state +=
        1;

    ref.read(pendingExpenseProvider.notifier).state = null;
    ref.read(selectedHouseholdForSharingProvider.notifier).state = null;

    Navigator.of(context).pop(true);
    scheduleMobileOutboxDrain(container);
    AppToast.success(
      toastContext,
      successMessage,
      duration: const Duration(seconds: 3),
    );
  }

  Future<void> _handleSave() async {
    if (_isSaving) return;
    if (ref.read(previewModeProvider).isActive) {
      if (mounted) {
        Navigator.of(context, rootNavigator: true).pop();
        AppToast.success(
          context,
          widget.existingExpense != null
              ? context.l10n.previewMockUpdatesApplied
              : context.l10n.previewMockExpenseCreated,
        );
      }
      return;
    }

    setState(() => _isSaving = true);
    if (isNewExpense) {
      try {
        await _handleNewTransactionOptimisticSave();
      } finally {
        if (mounted) {
          setState(() => _isSaving = false);
        }
      }
      return;
    }

    final rootNavigator = Navigator.of(context, rootNavigator: true);
    final toastContext = rootNavigator.context;
    final expenseSaveNotifier = ref.read(expenseSaveNotifierProvider.notifier);
    var dialogOpen = false;
    showBlockingProcessingDialog(
      context: toastContext,
      message: context.l10n.saving,
    );
    dialogOpen = true;

    void closeDialog() {
      if (!dialogOpen) return;
      if (rootNavigator.canPop()) rootNavigator.pop();
      dialogOpen = false;
    }

    String? uploadedReplacementReceiptImageUrl;
    String? optimisticSplitRollbackHouseholdId;
    household_split.ExpenseSplitGroup? optimisticSplitRollbackGroup;
    var didApplyOptimisticSplitMutation = false;
    // The split shown from here on belongs to an edit that is not in the
    // outbox yet: it is held until the edit is queued, sent or undone.
    final splitsNotifier = ref.read(
      householdOptimisticSplitsProvider.notifier,
    );
    String? heldSplitExpenseId;

    void rollbackOptimisticSplitMutation() {
      if (!didApplyOptimisticSplitMutation) return;
      final expenseId = widget.existingExpense?.id;
      if (expenseId == null || expenseId.isEmpty) return;
      final notifier = ref.read(householdOptimisticSplitsProvider.notifier);
      notifier.removeSplitByExpenseIdAcrossHouseholds(expenseId);
      if (optimisticSplitRollbackHouseholdId != null &&
          optimisticSplitRollbackGroup != null) {
        notifier.addSplitGroup(
          optimisticSplitRollbackHouseholdId!,
          optimisticSplitRollbackGroup!,
        );
      }
      didApplyOptimisticSplitMutation = false;
    }

    void applyOptimisticSplitMutation({
      required String expenseId,
      required String? householdId,
      required household_split.ExpenseSplitGroup? group,
    }) {
      final optimisticSplits = ref.read(householdOptimisticSplitsProvider);
      optimisticSplitRollbackHouseholdId = null;
      optimisticSplitRollbackGroup = null;
      for (final entry in optimisticSplits.entries) {
        for (final candidate in entry.value) {
          if (candidate.expenseId == expenseId) {
            optimisticSplitRollbackHouseholdId = entry.key;
            optimisticSplitRollbackGroup = candidate;
            break;
          }
        }
        if (optimisticSplitRollbackGroup != null) break;
      }

      final notifier = ref.read(householdOptimisticSplitsProvider.notifier);
      notifier.hold(expenseId);
      heldSplitExpenseId = expenseId;
      notifier.removeSplitByExpenseIdAcrossHouseholds(expenseId);
      if (group != null && householdId != null && householdId.isNotEmpty) {
        notifier.addSplitGroup(householdId, group);
      }
      didApplyOptimisticSplitMutation = true;
    }

    try {
      final user = ref.read(authProvider);

      final householdScope = ref.read(householdScopeProvider);
      final availableAccounts = _walletChoices(
        ref
            .read(
              walletsByCurrencyProvider(
                WalletsCurrencyQuery(
                  householdId: _resolveAccountTarget().householdId,
                  currency: currency,
                ),
              ),
            )
            .valueOrNull,
      );
      var selectedFinancialAccountId = _hasChosenNoWallet
          ? null
          : _selectedFinancialAccountId ?? widget.existingExpense?.walletId;
      final hasSelectedFinancialAccount =
          selectedFinancialAccountId != null &&
          availableAccounts.any(
            (account) => account.id == selectedFinancialAccountId,
          );
      final keepsUnassigned =
          _hasChosenNoWallet ||
          (_keepsStoredNoWallet && _selectedFinancialAccountId == null);
      if (!hasSelectedFinancialAccount && !keepsUnassigned) {
        selectedFinancialAccountId = _resolveDefaultFinancialAccountId(
          availableAccounts,
        );
      }

      // Build updates map from local edits
      await _resolveSplitGroupIdForExistingExpense();
      final Map<String, dynamic> updates = {};
      final accountTarget = _resolveAccountTarget();
      final originalHouseholdId = widget.existingExpense!.householdId;
      final originalIsPortfolio =
          originalHouseholdId != null &&
          householdScope.isPortfolioId(originalHouseholdId);
      final originalSplitGroupId = widget.existingExpense!.splitGroupId?.trim();
      final shouldPreserveUnsplitHouseholdScope =
          !_hasManuallyChangedAccountSelection &&
          originalHouseholdId != null &&
          originalHouseholdId.isNotEmpty &&
          !originalIsPortfolio &&
          (originalSplitGroupId == null || originalSplitGroupId.isEmpty);
      final targetHouseholdId = shouldPreserveUnsplitHouseholdScope
          ? originalHouseholdId
          : accountTarget.householdId;
      final targetIsPortfolio = shouldPreserveUnsplitHouseholdScope
          ? false
          : accountTarget.isPortfolio;
      final isSharedSpace = targetHouseholdId != null && !targetIsPortfolio;

      if (_editedAmount != null) {
        updates['amount_cents'] = (_editedAmount! * 100).round();
      }

      if (_editedCategory != null) {
        updates['category'] = _editedCategory;
        updates['category_icon_key'] = _editedCategoryIconKey;
      }

      final editedKind = _editedKind;
      if (editedKind != null) {
        updates['analytics_class'] = editedKind.kind?.analyticsClass(
          isIncome: widget.existingExpense!.type?.toLowerCase() == 'income',
        );
      }

      // Sending the same currency again would let the server pick a wallet.
      if (_editedCurrency != null &&
          _editedCurrency!.trim().toUpperCase() !=
              widget.existingExpense!.currency?.trim().toUpperCase()) {
        updates['currency'] = _editedCurrency;
      }

      if (_editedDescription != null) {
        final trimmedDescription = _editedDescription!.trim();
        updates['raw_text'] = trimmedDescription.isEmpty
            ? null
            : trimmedDescription;
      }

      if (_hasEditedMerchant) {
        final trimmedMerchant = _editedMerchant?.trim() ?? '';
        updates['merchant'] = trimmedMerchant.isEmpty ? null : trimmedMerchant;
      }

      if (_hasEditedMerchantIdentity) {
        updates['merchant_id'] = _editedMerchantId;
        updates['merchant_structured_name'] = _editedMerchantStructuredName;
      }

      // Handle date and time updates separately
      final finalDate = _editedDate ?? widget.existingExpense!.date;
      final finalLocalDate = DateTime(
        finalDate.year,
        finalDate.month,
        finalDate.day,
      );
      final finalDateOnly = DateTime(
        finalLocalDate.year,
        finalLocalDate.month,
        finalLocalDate.day,
      );
      final expenseDateTime = DateTime(
        finalDateOnly.year,
        finalDateOnly.month,
        finalDateOnly.day,
        _selectedTime.hour,
        _selectedTime.minute,
      );

      // Backend expects date in YYYY-MM-DD format (local date)
      updates['date'] = formatDateOnlyYmd(finalDateOnly);

      // Persist created_at as the UTC instant of the selected date/time in
      // the zone they are shown in.
      final createdAtUtc = utcInstantFromEffectiveLocalDateTime(
        localDateTimeWall: expenseDateTime,
        preferredTimezone: _entryTimezone,
      );
      updates['created_at'] = createdAtUtc.toUtc().toIso8601String();

      // For existing household expenses without a split group, we may need to
      // create the first split group using the inline CustomSplitEditor.
      // For expenses that already have a split group, we may instead send an
      // update payload to adjust the existing split configuration.
      final existingSplitGroupId = _effectiveSplitGroupId;
      final sameSharedHousehold =
          isSharedSpace &&
          originalHouseholdId != null &&
          targetHouseholdId == originalHouseholdId &&
          !originalIsPortfolio;
      // Existing split groups may intentionally retain a historical payer
      // who is no longer a household member. Do not rewrite that payer just
      // because the current-member editor was loaded; only send a payer
      // mutation when the user explicitly changed it. New or moved splits
      // still send the selected current payer.
      // Nobody was shown as the payer: the server decides.
      final knowsPayer = _isMovingToSharedSpace
          ? _payerUserId != null
          : !_isSplitUnreadable;
      if (knowsPayer &&
          shouldSendHouseholdSplitPayerMutation(
            isSharedSpace: isSharedSpace,
            hasExistingSplitGroup: existingSplitGroupId != null,
            staysInSameSharedHousehold: sameSharedHousehold,
            payerChangedByUser: _hasManuallyChangedPayer,
          )) {
        final payer = _payerUserId ?? ref.read(authProvider).uid;
        updates['payer_user_id'] = payer;
        updates['payerUserId'] = payer; // compatibility with edge fn
      }

      final canCreateSplitGroupForTarget =
          !sameSharedHousehold ||
          (existingSplitGroupId == null && _hasCheckedSplitGroup);
      final shouldCreateSplitGroupForExisting =
          isSharedSpace &&
          canCreateSplitGroupForTarget &&
          _customSplitType != null &&
          _customSplits != null &&
          _customSplits!.isNotEmpty;

      final hasExistingSplitGroup =
          sameSharedHousehold && existingSplitGroupId != null;

      final isReSplit =
          hasExistingSplitGroup &&
          _initialSplitSignature != null &&
          isExplicitHouseholdReSplitRequested(
            splitChangedByUser: _hasSplitConfigChanged(),
            payerChangedByUser: _hasManuallyChangedPayer,
          );
      if (shouldCreateSplitGroupForExisting || isReSplit) {
        if (!mounted) return;
        if (_refusesSplit(_editedAmount ?? widget.existingExpense!.amount)) {
          return;
        }
      }
      final storedSplit = _storedSplit;
      final keptSplit =
          !hasExistingSplitGroup || isReSplit || storedSplit == null
          ? null
          : preservedSplitGroup(
              storedSplit,
              totalCents: (amount.abs() * 100).round(),
              currency: currency,
              description: description,
            );

      final householdChanged = originalHouseholdId != targetHouseholdId;
      final portfolioChanged =
          targetHouseholdId != null && targetIsPortfolio != originalIsPortfolio;
      if (householdChanged || portfolioChanged) {
        updates['household_id'] = targetHouseholdId;
      }

      // An unresolved wallet selector is not a request to clear the wallet;
      // only "No wallet" is (see the explicit null below). An unchanged
      // wallet is left out: the server keeps it, but refuses the ID of one
      // that is archived.
      final changesWalletScope =
          updates.containsKey('currency') ||
          updates.containsKey('household_id');
      if (selectedFinancialAccountId != null &&
          (changesWalletScope ||
              selectedFinancialAccountId != widget.existingExpense!.walletId)) {
        updates['account_id'] = selectedFinancialAccountId;
      }

      // "No wallet" is sent as an explicit null. A transaction that had
      // none already only needs it when the currency changes: the server
      // then binds the default wallet unless told otherwise.
      if (_hasChosenNoWallet || (keepsUnassigned && changesWalletScope)) {
        updates['account_id'] = null;
      }

      // Handle receipt image upload for existing expenses
      if (_localImagePath != null) {
        final receiptUrl = await expenseSaveNotifier.uploadReceiptImage(
          File(_localImagePath!),
          user.uid,
        );

        if (receiptUrl == null) {
          // Nothing is saved without its photo: the sheet stays open with
          // every change, for another try.
          closeDialog();
          if (!mounted || !toastContext.mounted) return;
          AppToast.error(
            toastContext,
            toastContext.l10n.receiptPhotoUploadFailed,
            duration: const Duration(seconds: 5),
          );
          return;
        }
        updates['receipt_image_url'] = receiptUrl;
        uploadedReplacementReceiptImageUrl = receiptUrl;
      }

      // Build optional extra body for split creation or update
      Map<String, dynamic>? extraBody;
      if (_hasEditedMerchantIdentity &&
          _editedMerchantId != null &&
          _editedMerchantEvidenceDescriptor != null) {
        extraBody = {
          'merchantEvidenceDescriptor': _editedMerchantEvidenceDescriptor,
          'merchantEvidenceAllowStructured':
              _editedMerchantEvidenceAllowsStructuredLearning,
        };
      }
      if (targetIsPortfolio && targetHouseholdId != null) {
        extraBody = {...?extraBody, 'isPortfolio': true};
      }
      if (shouldCreateSplitGroupForExisting) {
        extraBody = {
          ...?extraBody,
          'householdId': targetHouseholdId,
          'isPortfolio': targetIsPortfolio,
          // Only set when the user opened the editor to create a split or
          // changed the default one, so equal amounts are a choice.
          'customSplits': _customSplitsPayload(
            _customSplitType!,
            _customSplits!,
          ),
          if (knowsPayer)
            'payerUserId': _payerUserId ?? ref.read(authProvider).uid,
        };
      } else if (hasExistingSplitGroup) {
        final amountCentsChanged = updates.containsKey('amount_cents');

        final hasLoadedSplitConfig = _initialSplitSignature != null;
        final hasCurrentSplitConfig =
            _customSplitType != null &&
            _customSplits != null &&
            _customSplits!.isNotEmpty;

        final shouldSendSplitUpdate =
            hasLoadedSplitConfig &&
            hasCurrentSplitConfig &&
            (amountCentsChanged || isReSplit);

        // Amount and payer changes both require a complete line set. If the
        // existing configuration cannot be loaded, fail closed instead of
        // writing only half of the requested split mutation.
        if ((amountCentsChanged || _hasManuallyChangedPayer) &&
            !shouldSendSplitUpdate) {
          if (!mounted || !toastContext.mounted) {
            closeDialog();
            return;
          }
          closeDialog();
          AppToast.error(
            toastContext,
            context.l10n.errorLoadingSplits,
            duration: const Duration(seconds: 5),
          );
          return;
        }

        if (shouldSendSplitUpdate) {
          final currentType = isReSplit ? _customSplitType! : SplitType.amount;
          extraBody = {
            ...?extraBody,
            // With only a new amount the server divides it by the split it
            // has. The parts then only say here what waits to be sent.
            'reSplitRequested': isReSplit,
            'splitUpdate': {
              'splitType': currentType.name,
              'memberSplits': !isReSplit
                  ? [
                      for (final line in keptSplit!.splitLines!)
                        {
                          'userId': line.userId,
                          'amount': (line.amountCents ?? 0) / 100,
                        },
                    ]
                  : _customSplits!.map((split) {
                      final memberUserId = split.member.userId;
                      final member = <String, dynamic>{'userId': memberUserId};
                      switch (currentType) {
                        case SplitType.amount:
                          member['amount'] = split.amount;
                          break;
                        case SplitType.percentage:
                          member['percentage'] = split.percentage;
                          break;
                        case SplitType.shares:
                          member['shares'] = split.shares;
                          break;
                        case SplitType.equal:
                          break;
                      }
                      return member;
                    }).toList(),
            },
          };
        }
      }

      // Only update if there are actual changes or we need to create a split
      final originalDate = widget.existingExpense!.date;
      final originalLocalDate = DateTime(
        originalDate.year,
        originalDate.month,
        originalDate.day,
      );
      final originalCreatedAtLocal = _toTransactionWallTime(
        widget.existingExpense!.createdAt,
      );
      final originalTime = TimeOfDay(
        hour: originalCreatedAtLocal.hour,
        minute: originalCreatedAtLocal.minute,
      );
      final hasDateEdit =
          _editedDate != null ||
          originalLocalDate.year != finalDateOnly.year ||
          originalLocalDate.month != finalDateOnly.month ||
          originalLocalDate.day != finalDateOnly.day ||
          originalTime.hour != _selectedTime.hour ||
          originalTime.minute != _selectedTime.minute;

      if (!hasDateEdit) {
        updates.remove('date');
        updates.remove('created_at');
      }

      // Nothing in the sheet changed (changes made from the sheet's own
      // rows, such as its Pocket, are saved separately). The scope marker
      // alone is not a change: sending it would be refused as empty.
      if (isNoOpTransactionEdit(updates: updates, extraBody: extraBody)) {
        closeDialog();
        if (!mounted || !toastContext.mounted) return;
        Navigator.of(context).pop();
        AppToast.success(
          toastContext,
          toastContext.l10n.expenseUpdatedSuccessfully,
          duration: const Duration(seconds: 4),
        );
        return;
      }

      final nextCategory = (updates['category'] as String?)
          ?.trim()
          .toLowerCase();
      final transactionType =
          widget.existingExpense?.type?.toLowerCase() == 'income'
          ? 'income'
          : 'expense';

      final updatedAmount = updates.containsKey('amount_cents')
          ? ((updates['amount_cents'] as int) / 100.0)
          : widget.existingExpense!.amount;
      final updatedCurrency = updates.containsKey('currency')
          ? updates['currency'].toString()
          : currency;
      final updatedDescription = updates.containsKey('raw_text')
          ? updates['raw_text'] as String?
          : description;
      final optimisticSplitGroup = hasExistingSplitGroup && !isReSplit
          ? keptSplit
          : _buildOptimisticSplitGroupForSheet(
              expenseId: widget.existingExpense!.id,
              householdId: targetHouseholdId,
              canUseHouseholdSplits: isSharedSpace,
              totalAmount: updatedAmount,
              currency: updatedCurrency,
              description: updatedDescription,
              household: targetHouseholdId == null
                  ? null
                  : _moveTarget ?? _resolveHouseholdById(targetHouseholdId),
              splitGroupId: existingSplitGroupId,
              isIncome: transactionType == 'income',
            );
      if (!isSharedSpace || householdChanged || optimisticSplitGroup != null) {
        applyOptimisticSplitMutation(
          expenseId: widget.existingExpense!.id,
          householdId: targetHouseholdId,
          group: optimisticSplitGroup,
        );
      }

      final bankPaymentQuestions = ref.read(
        bankPaymentQuestionsProvider.notifier,
      );
      final result = await ref
          .read(transactionEditProvider.notifier)
          .updateExpense(
            widget.existingExpense!.id,
            updates,
            extraBody: extraBody,
            originalExpense: widget.existingExpense,
            optimisticMerchantDomain: _hasEditedMerchantIdentity
                ? _editedMerchantDomain
                : null,
          );

      if (editedKind?.isForSimilar == true &&
          result != TransactionEditResult.failed) {
        await bankPaymentQuestions.answer(
          widget.existingExpense!.id,
          updates['analytics_class'] as String?,
        );
      }

      if (!mounted || !toastContext.mounted) {
        closeDialog();
        return;
      }

      if (result != TransactionEditResult.failed) {
        // The edit is already visible locally. Sync may still be pending.
        closeDialog();

        if (!mounted ||
            !toastContext.mounted ||
            ref.read(authProvider).uid != user.uid) {
          return;
        }
        final editedMerchant = _hasEditedMerchant
            ? _editedMerchant
            : widget.existingExpense!.merchant;
        if (nextCategory != null &&
            shouldOfferToRememberCategory(
              merchant: editedMerchant,
              description: updatedDescription,
              previousCategory: widget.existingExpense!.category,
              category: nextCategory,
            )) {
          await promptToRememberCategory(
            context: toastContext,
            container: ProviderScope.containerOf(toastContext, listen: false),
            userId: user.uid,
            expenseId: widget.existingExpense!.id,
            householdId: targetHouseholdId,
            transactionType: transactionType,
            merchant: editedMerchant,
            description: updatedDescription,
            category: nextCategory,
          );
        }

        if (!mounted || !toastContext.mounted) {
          closeDialog();
          return;
        }
        Navigator.of(context).pop(true);

        // A queued edit is already durable locally and reconciles through
        // the outbox; a later terminal rejection rolls back and raises the
        // app-level error. So both outcomes are reported as done.
        AppToast.success(
          toastContext,
          toastContext.l10n.expenseUpdatedSuccessfully,
          duration: const Duration(seconds: 4),
        );
      } else {
        rollbackOptimisticSplitMutation();
        if (uploadedReplacementReceiptImageUrl != null) {
          unawaited(
            expenseSaveNotifier
                .deleteReceiptImage(uploadedReplacementReceiptImageUrl)
                .catchError((Object error) {}),
          );
        }
        // Surface the raw error from the edit provider (which contains the
        // backend/FunctionException message) instead of a generic exception.
        final editState = ref.read(transactionEditProvider);

        if (!toastContext.mounted) {
          closeDialog();
          return;
        }
        final message = ErrorHandler.getUserFriendlyMessage(
          editState.error ?? toastContext.l10n.failedToUpdateExpense,
          context: BackendErrorContext.updateExpense,
        );

        closeDialog();
        AppToast.error(
          toastContext,
          message,
          duration: const Duration(seconds: 5),
        );
        return;
      }
    } catch (error) {
      rollbackOptimisticSplitMutation();
      if (uploadedReplacementReceiptImageUrl != null) {
        unawaited(
          expenseSaveNotifier
              .deleteReceiptImage(uploadedReplacementReceiptImageUrl)
              .catchError((Object cleanupError) {}),
        );
      }
      if (!mounted || !toastContext.mounted) {
        closeDialog();
        return;
      }

      closeDialog();
      AppToast.error(
        toastContext,
        ErrorHandler.getUserFriendlyMessage(
          error,
          context: BackendErrorContext.updateExpense,
        ),
        duration: const Duration(seconds: 5),
      );
    } finally {
      final heldExpenseId = heldSplitExpenseId;
      if (heldExpenseId != null) splitsNotifier.release(heldExpenseId);
      closeDialog();
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  Future<void> _handleDelete() async {
    if (ref.read(previewModeProvider).isActive) {
      if (mounted) {
        Navigator.of(context, rootNavigator: true).pop();
        AppToast.info(context, context.l10n.previewDeletionSkipped);
      }
      return;
    }

    final rootNavigator = Navigator.of(context, rootNavigator: true);
    final toastContext = rootNavigator.context;
    final confirmedResult = await MonekoAlertDialog.show(
      context: context,
      title: context.l10n.deleteExpense,
      description: context.l10n.confirmDeleteExpense,
      confirmLabel: context.l10n.delete,
      cancelLabel: context.l10n.cancel,
      barrierDismissible: true,
    );

    if (confirmedResult?.confirmed != true || !mounted) return;

    setState(() => _isDeleting = true);

    try {
      final failedToDeleteExpenseMsg = context.l10n.failedToDeleteExpense;

      final deleted = await ref
          .read(transactionEditProvider.notifier)
          .deleteExpensesOptimistically([widget.existingExpense!]);

      if (!deleted) {
        if (!toastContext.mounted) return;
        AppToast.error(
          toastContext,
          ref.read(transactionEditProvider).error ?? failedToDeleteExpenseMsg,
          duration: const Duration(seconds: 5),
        );
        return;
      }

      if (!mounted || !toastContext.mounted) return;

      Navigator.of(context).pop(true);

      AppToast.success(
        toastContext,
        toastContext.l10n.expenseDeletedSuccessfully,
        duration: const Duration(seconds: 4),
      );
    } catch (error) {
      if (!toastContext.mounted) return;
      AppToast.error(
        toastContext,
        ErrorHandler.getUserFriendlyMessage(
          error,
          context: BackendErrorContext.deleteExpense,
        ),
        duration: const Duration(seconds: 5),
      );
    } finally {
      if (mounted) {
        setState(() => _isDeleting = false);
      }
    }
  }

  @override
  void dispose() {
    _merchantSearchController?.dispose();
    super.dispose();
  }
}

/// Full-screen image viewer with pinch-to-zoom functionality
class _FullScreenImageViewer extends StatefulWidget {
  final String? localImagePath;
  final String? imageUrl;
  final Future<String?> Function(BuildContext context)? onReplacePhoto;

  const _FullScreenImageViewer({
    this.localImagePath,
    this.imageUrl,
    this.onReplacePhoto,
  });

  @override
  State<_FullScreenImageViewer> createState() => _FullScreenImageViewerState();
}

class _FullScreenImageViewerState extends State<_FullScreenImageViewer> {
  final TransformationController _transformationController =
      TransformationController();
  late String? _displayLocalImagePath;
  late String? _displayImageUrl;

  @override
  void initState() {
    super.initState();
    _displayLocalImagePath = widget.localImagePath;
    _displayImageUrl = widget.imageUrl;
  }

  @override
  void dispose() {
    _transformationController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: colorScheme.appBackground,
      appBar: AppBar(
        backgroundColor: colorScheme.appBackground,
        iconTheme: IconThemeData(color: colorScheme.foreground),
        elevation: 0,
        actions: [
          if (widget.onReplacePhoto != null)
            Tooltip(
              message: context.l10n.replaceReceiptPhoto,
              child: TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: colorScheme.foreground,
                ),
                icon: const Icon(Icons.find_replace_outlined),
                label: Text(context.l10n.replace),
                onPressed: () async {
                  final selectedPath = await widget.onReplacePhoto!(context);
                  if (selectedPath != null && mounted) {
                    setState(() {
                      _displayLocalImagePath = selectedPath;
                      _displayImageUrl = null;
                      _transformationController.value = Matrix4.identity();
                    });
                  }
                },
              ),
            ),
        ],
      ),
      body: Center(
        child: InteractiveViewer(
          transformationController: _transformationController,
          minScale: 0.5,
          maxScale: 4.0,
          child: _displayLocalImagePath != null || _displayImageUrl != null
              ? TransactionReceiptImage(
                  localImagePath: _displayLocalImagePath,
                  imageUrl: _displayImageUrl,
                  fit: BoxFit.contain,
                  placeholder: (context) => Center(
                    child: CircularProgressIndicator(
                      color: colorScheme.foreground,
                    ),
                  ),
                  unavailable: (context) {
                    return Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.image_not_supported_outlined,
                            size: 64,
                            color: colorScheme.mutedForeground,
                          ),
                          const SizedBox(height: 16),
                          Text(
                            context.l10n.failedToLoadImage,
                            style: TextStyle(
                              color: colorScheme.mutedForeground,
                              fontSize: 16,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                )
              : const SizedBox(),
        ),
      ),
    );
  }
}
