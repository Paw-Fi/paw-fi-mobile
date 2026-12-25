import 'dart:async';

import 'dart:math' as math;

import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/config/storage_config.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/adaptive_color_picker.dart';

import 'package:moneko/core/resources/lib/supabase.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/core/ui/widgets/custom_text_field.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/constants/category_constants.dart';
import 'package:moneko/features/home/presentation/state/user_categories_provider.dart';
import 'package:moneko/features/home/presentation/widgets/category_picker_bottom_sheet.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/domain/pocket_name.dart';
import 'package:moneko/features/pockets/data/pocket_month_mutation_service.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/pockets/domain/pocket_membership.dart';
import 'package:moneko/features/pockets/presentation/pockets_v2_l10n.dart';
import 'package:moneko/features/pockets/presentation/widgets/pocket_currency_tracking_switch.dart';
import 'package:moneko/features/pockets/presentation/widgets/pocket_editor_form_parts.dart';
import 'package:moneko/features/pockets/presentation/constants/budget_templates.dart';
import 'package:moneko/features/pockets/presentation/constants/pocket_icon_constants.dart';
import 'package:moneko/features/pockets/presentation/constants/pocket_style_constants.dart';
import 'package:moneko/features/pockets/presentation/utils/pocket_budget_amount_steps.dart';
import 'package:moneko/features/households/presentation/providers/cached_providers.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/utils/currency.dart';
import 'package:moneko/features/utils/number_format_utils.dart';
import 'package:moneko/shared/widgets/plain_adaptive_button.dart';
import 'package:moneko/shared/widgets/moneko_alert_dialog.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:moneko/shared/widgets/calculator_keypad.dart';
import 'package:moneko/shared/widgets/moneko_tab_bar_view.dart';
import 'package:moneko/shared/widgets/rounded_logo_picker.dart';
import 'package:moneko/core/utils/intl_locale.dart';
import 'package:moneko/core/utils/money_parser.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';

const _pocketRolloverHelpPreferenceKey = 'has_seen_pocket_rollover_help';

// One vertical rhythm for the whole editor: label to field, field to field,
// and group to group.
const double _labelGap = 8;
const double _fieldGap = 20;
const double _sectionGap = 28;

class EditPocketEnvelopeSheet extends HookConsumerWidget {
  const EditPocketEnvelopeSheet({
    super.key,
    required this.scopeParams,
    this.existingEnvelope,
    this.template,
    this.initialCategories = const [],
    required this.totalBudget,
    required this.unallocatedBudget,
    required this.budgetId,
    this.allPockets = const [],
    this.otherPlanNames = const [],
    this.onDeleteCompleted,
    this.onSaveOffline,
    this.confirmController,
  });

  static Future<void> show({
    required BuildContext context,
    required PocketsScopeParams scopeParams,
    PocketEnvelope? existingEnvelope,
    PocketTemplate? template,
    List<String> initialCategories = const [],
    required double totalBudget,
    required double unallocatedBudget,
    required String? budgetId,
    List<PocketEnvelope> allPockets = const [],
    List<String> otherPlanNames = const [],
    VoidCallback? onDeleteCompleted,
    ValueChanged<PocketTemplate>? onSaveOffline,
  }) {
    final confirmController = MonekoSheetConfirmController();
    final sheet = MonekoBottomSheet.show<void>(
      context: context,
      title: existingEnvelope != null
          ? context.l10n.editPocket
          : context.l10n.addPocket,
      isScrollControlled: true,
      onClose: () => Navigator.pop(context),
      confirmController: confirmController,
      builder: (context) => EditPocketEnvelopeSheet(
        scopeParams: scopeParams,
        existingEnvelope: existingEnvelope,
        template: template,
        initialCategories: initialCategories,
        totalBudget: totalBudget,
        unallocatedBudget: unallocatedBudget,
        budgetId: budgetId,
        allPockets: allPockets,
        otherPlanNames: otherPlanNames,
        onDeleteCompleted: onDeleteCompleted,
        onSaveOffline: onSaveOffline,
        confirmController: confirmController,
      ),
    );
    sheet.whenComplete(confirmController.dispose);
    return sheet;
  }

  final PocketsScopeParams scopeParams;
  final PocketEnvelope? existingEnvelope;
  final PocketTemplate? template;
  final List<String> initialCategories;
  final double totalBudget;
  final double unallocatedBudget;
  final String? budgetId;
  final List<PocketEnvelope> allPockets;

  /// Names of the other Pockets of a plan that is not saved yet.
  final List<String> otherPlanNames;
  final VoidCallback? onDeleteCompleted;
  final ValueChanged<PocketTemplate>? onSaveOffline;
  final MonekoSheetConfirmController? confirmController;

  Future<bool?> _confirmDelete(
    BuildContext context,
    AppLocalizations l10n,
  ) async {
    final result = await MonekoAlertDialog.show(
      context: context,
      title: l10n.pocketDeleteTitle,
      description: l10n.pocketDeleteMessage,
      confirmLabel: l10n.delete,
      cancelLabel: l10n.cancel,
      isDestructive: true,
    );
    return result?.confirmed;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final isEditing = existingEnvelope != null;
    // Category selection is optional only when the Space admits assignments.
    // The sheet never creates the Pockets provider on its own.
    final pocketFeatures = ref.exists(pocketsProvider(scopeParams))
        ? ref.watch(
            pocketsProvider(scopeParams).select((state) => state.features),
          )
        : PocketFeatures.none;
    final includeOtherCurrencies = useState<bool>(
      existingEnvelope?.tracksAllCurrencies ?? true,
    );
    final selectedCurrency = scopeParams.currency?.trim().isNotEmpty == true
        ? scopeParams.currency!.trim()
        : 'USD';

    final nameController = useTextEditingController(
      text: existingEnvelope?.name ?? template?.name ?? '',
    );
    useListenable(nameController);

    final initialAmountText = existingEnvelope != null
        ? formatAmount(centsToAmount(existingEnvelope!.budgetAmountCents))
        : '';
    final amountController = useTextEditingController(text: initialAmountText);
    useListenable(amountController);

    // The month already loaded lists the Pocket's categories, also offline.
    final loadedCategories = useMemoized(
      () => isEditing && ref.exists(pocketsProvider(scopeParams))
          ? ref
                .read(pocketsProvider(scopeParams))
                .envelopeCategories[existingEnvelope!.id]
          : null,
    );
    final selectedCategories = useState<List<String>>(
      existingEnvelope == null
          ? (template?.suggestedCategories ?? initialCategories)
          : (initialCategories.isNotEmpty
                ? initialCategories
                : loadedCategories ?? const []),
    );
    // Until they are read or chosen, a save leaves the Pocket's categories
    // alone.
    final categoriesKnown = useRef(
      !isEditing || initialCategories.isNotEmpty || loadedCategories != null,
    );
    final categoriesChosen = useRef(false);

    // Helper to extract hex from template color
    String? getTemplateColorHex() {
      if (template?.color == null) return null;
      // Convert to ARGB32 int first (replaces deprecated .value)
      // Note: toARGB32() returns int in 0xAARRGGBB format
      // We need #RRGGBB
      final value =
          (template!.color!.r * 255).round() << 16 |
          (template!.color!.g * 255).round() << 8 |
          (template!.color!.b * 255).round();

      final hex = value.toRadixString(16).padLeft(6, '0');
      return '#$hex';
    }

    final selectedColor = useState<String?>(
      existingEnvelope?.color ?? getTemplateColorHex(),
    );

    final selectedLogoUrl = useState<String?>(existingEnvelope?.logoUrl);
    final selectedIcon = useState<String?>(
      existingEnvelope?.logoUrl != null &&
              existingEnvelope?.logoUrl?.isNotEmpty == true
          ? null
          : (existingEnvelope?.icon ?? template?.iconName),
    );
    final isLoading = useState<bool>(false);
    final appearanceExpanded = useState<bool>(false);
    final prefs = ref.read(sharedPreferencesProvider);
    // Balanced rewrites other Pockets' budgets, so every edit starts in Manual
    // and Balanced is chosen per edit, never carried over from an old setting.
    final autoAdjustOtherPockets = useState<bool>(false);
    final rolloverEnabled = useState<bool>(
      existingEnvelope?.rolloverEnabled ?? false,
    );
    final rolloverNegative = useState<bool>(
      existingEnvelope?.rolloverNegative ?? false,
    );
    final hasSeenRolloverHelp = useState<bool>(
      prefs.getBool(_pocketRolloverHelpPreferenceKey) ?? false,
    );
    final openingRolloverController = useTextEditingController(
      text: existingEnvelope?.openingRolloverCents == null
          ? ''
          : existingEnvelope!.openingRolloverCents == 0
          ? ''
          : formatAmount(centsToAmount(existingEnvelope!.openingRolloverCents)),
    );
    useListenable(openingRolloverController);
    final rolloverCapController = useTextEditingController(
      text: existingEnvelope?.rolloverCapCents == null
          ? ''
          : formatAmount(centsToAmount(existingEnvelope!.rolloverCapCents!)),
    );
    useListenable(rolloverCapController);
    final currency = selectedCurrency;
    final allocationStepCents = pocketBudgetAdjustmentStepCents(currency);
    final totalBudgetCents = (totalBudget * 100).round();
    final maxBudgetCents = math.max(0, totalBudgetCents);
    final previewAmountCents =
        (tryParseMoneyToCents(amountController.text) ??
                existingEnvelope?.budgetAmountCents ??
                0)
            .clamp(0, maxBudgetCents)
            .toInt();
    final previewShare = maxBudgetCents > 0
        ? (previewAmountCents / maxBudgetCents) * 100
        : 0.0;
    final sliderPercent = previewShare.clamp(0.0, 100.0);
    final siblingPockets = allPockets
        .where((pocket) => pocket.id != existingEnvelope?.id)
        .toList(growable: false);

    bool shouldRebalanceSiblingBudgets(int currentAmountCents) {
      if (!autoAdjustOtherPockets.value) {
        return false;
      }

      if (siblingPockets.isEmpty) {
        return false;
      }

      if (!isEditing) {
        return true;
      }

      return existingEnvelope!.budgetAmountCents != currentAmountCents;
    }

    List<int> buildRebalancedSiblingAmounts(int currentAmountCents) {
      final siblingAmounts = siblingPockets
          .map((pocket) => pocket.budgetAmountCents)
          .toList(growable: false);

      if (!shouldRebalanceSiblingBudgets(currentAmountCents)) {
        return siblingAmounts;
      }

      return rebalanceSiblingPocketBudgetAmounts(
        siblingAmountsCents: siblingAmounts,
        targetPocketAmountCents: currentAmountCents,
        totalBudgetCents: totalBudgetCents,
        allocationStepCents: allocationStepCents,
      );
    }

    final previewSiblingAmounts = buildRebalancedSiblingAmounts(
      previewAmountCents,
    );
    final previewAllocatedCents =
        previewAmountCents +
        previewSiblingAmounts.fold<int>(0, (sum, amount) => sum + amount);
    final previewExceededBudgetCents = math.max(
      0,
      previewAllocatedCents - totalBudgetCents,
    );
    final l10n = context.l10n;
    final hasAmount = amountController.text.isNotEmpty;

    void setAutoAdjustOtherPockets(bool value) {
      autoAdjustOtherPockets.value = value;
    }

    void setRolloverEnabled(bool value) {
      rolloverEnabled.value = value;
      if (value && !hasSeenRolloverHelp.value) {
        hasSeenRolloverHelp.value = true;
        unawaited(
          prefs
              .setBool(_pocketRolloverHelpPreferenceKey, true)
              .then<void>((_) {}),
        );
      }
      if (!value) {
        rolloverNegative.value = false;
      }
    }

    useEffect(() {
      if (!isEditing) {
        return null;
      }

      Future(() async {
        try {
          final res = await supabase
              .from('envelope_category_links')
              .select('category')
              .eq('envelope_id', existingEnvelope!.id);
          final list = (res as List)
              .map((row) => (row['category'] as String).toLowerCase())
              .toSet()
              .toList();
          if (!context.mounted || categoriesChosen.value) return;
          categoriesKnown.value = true;
          selectedCategories.value = list;
        } catch (_) {
          // The month's own list stays; without one, the save sends none.
        }
      });

      return null;
    }, [isEditing ? existingEnvelope!.id : null]);

    final lists = ref
        .watch(userCategoryListsProvider)
        .maybeWhen(data: (value) => value, orElse: () => null);
    final allCategories = lists?.expenseCategories ?? getExpenseCategories();
    final builtinExpenseCategories = getExpenseCategories().toSet();
    final customExpenseCategories = allCategories
        .where(
          (category) =>
              !builtinExpenseCategories.contains(category) &&
              category != 'other' &&
              category != 'uncategorized',
        )
        .toList(growable: false);

    String formatLocalizedAmount(num value) {
      final normalized = double.parse(formatAmount(value.toDouble()));
      return formatLocalizedNumber(context, normalized);
    }

    String normalizeEnteredAmountText(String value) {
      final amountCents = tryParseMoneyToCents(value);
      if (amountCents == null) {
        return value;
      }

      final normalizedCents = amountCents.clamp(0, maxBudgetCents).toInt();
      return formatAmount(centsToAmount(normalizedCents));
    }

    Future<void> handleSave() async {
      final l10n = context.l10n;
      FocusScope.of(context).unfocus();
      final name = nameController.text.trim();

      if (name.isEmpty) {
        AppToast.error(context, l10n.pleaseEnterPocketName);
        return;
      }
      if (isPocketNameTaken(
        name,
        currentName: existingEnvelope?.name,
        otherNames: [
          for (final pocket in siblingPockets) pocket.name,
          ...otherPlanNames,
        ],
      )) {
        AppToast.error(context, l10n.pocketNameTakenError);
        return;
      }

      final amountCents = tryParseMoneyToCents(amountController.text);
      if (amountCents == null) {
        AppToast.error(context, l10n.pleaseEnterAmount);
        return;
      }
      final clampedAmountCents = amountCents.clamp(0, maxBudgetCents).toInt();
      final rolloverEnabledValue = rolloverEnabled.value;
      final rolloverNegativeValue =
          rolloverEnabledValue && rolloverNegative.value;
      int? rolloverCapCentsValue;
      var openingRolloverCentsValue = 0;
      if (rolloverEnabledValue) {
        final locale = intlSafeLocaleName(Localizations.localeOf(context));
        final capText = rolloverCapController.text.trim();
        if (capText.isNotEmpty) {
          final parsedCapCents = tryParseMoneyToCents(capText, locale: locale);
          if (parsedCapCents == null || parsedCapCents < 0) {
            AppToast.error(context, l10n.pocketRolloverInvalidCapError);
            return;
          }
          rolloverCapCentsValue = parsedCapCents;
        }

        final openingText = openingRolloverController.text.trim();
        if (openingText.isNotEmpty) {
          final parsedOpeningCents = tryParseMoneyToCents(
            openingText,
            locale: locale,
          );
          if (parsedOpeningCents == null) {
            AppToast.error(context, l10n.pocketRolloverInvalidOpeningError);
            return;
          }
          if (parsedOpeningCents < 0 && !rolloverNegativeValue) {
            AppToast.error(
              context,
              l10n.pocketRolloverNegativeOpeningRequiresOverspendingError,
            );
            return;
          }
          openingRolloverCentsValue = parsedOpeningCents;
        }
      }
      final existingCarryCents = rolloverEnabledValue
          ? (existingEnvelope?.inheritedCarryCents ?? 0)
          : 0;
      final existingOverride = rolloverEnabledValue
          ? existingEnvelope?.carryOverrideCents
          : null;
      final optimisticRolloverBreakdown = calculatePocketRolloverBreakdownCents(
        baseBudgetCents: clampedAmountCents,
        spentCents: ((existingEnvelope?.spent ?? 0) * 100).round(),
        incomingRolloverCents: existingOverride == null
            ? existingCarryCents
            : existingOverride - openingRolloverCentsValue,
        rolloverEnabled: rolloverEnabledValue,
        rolloverNegative: rolloverNegativeValue,
        rolloverCapCents: rolloverCapCentsValue,
        openingRolloverCents: openingRolloverCentsValue,
      );

      if (selectedCategories.value.isEmpty &&
          categoriesKnown.value &&
          !pocketFeatures.canAssignTransactions) {
        AppToast.info(context, l10n.pleaseSelectCategory);
        return;
      }

      if (ref.read(previewModeProvider).isActive) {
        Navigator.of(context, rootNavigator: true).pop();
        AppToast.success(
          context,
          existingEnvelope != null
              ? l10n.previewPocketUpdated
              : l10n.previewPocketCreated,
        );
        return;
      }

      // Offline mode: Return data directly without DB calls
      if (onSaveOffline != null) {
        final derivedWeight = totalBudgetCents > 0
            ? clampedAmountCents / totalBudgetCents
            : 0.0;
        final newTemplate = PocketTemplate(
          name: name,
          weight: derivedWeight,
          iconName: selectedIcon.value ?? 'category',
          suggestedCategories: selectedCategories.value,
          color: selectedColor.value != null
              ? Color(
                  int.parse(
                        selectedColor.value!.replaceFirst('#', ''),
                        radix: 16,
                      ) +
                      0xFF000000,
                )
              : null,
        );
        onSaveOffline!(newTemplate);
        if (context.mounted) {
          Navigator.of(context).pop();
        }
        return;
      }

      final user = ref.read(authProvider);
      if (user.uid.isEmpty) {
        AppToast.info(context, l10n.userNotAuthenticated);
        return;
      }

      final isScopedToHousehold =
          scopeParams.scope != PocketsScopeType.personal;
      final householdId = scopeParams.householdId;

      if (isScopedToHousehold && householdId == null) {
        AppToast.info(context, l10n.pleaseSelectHouseholdFirst);
        return;
      }

      if (budgetId == null) {
        AppToast.info(context, l10n.pleaseSetMonthlyBudgetFirst);
        return;
      }

      if (context.mounted) {
        isLoading.value = true;
      }

      final previousPocketsState = ref.read(pocketsProvider(scopeParams));
      final pocketsNotifier = ref.read(pocketsProvider(scopeParams).notifier);
      final cacheInvalidator = ref.read(cacheInvalidatorProvider);
      final currencyTrackingValue = pocketEditorCurrencyTracking(
        switchAvailable: pocketFeatures.canTrackAllCurrencies,
        isNew: !isEditing,
        existingTracking: existingEnvelope?.currencyTracking,
        includeOtherCurrencies: includeOtherCurrencies.value,
      );
      PocketsMutationHandle? queuedMutation;
      try {
        final rebalancedSiblingAmounts = buildRebalancedSiblingAmounts(
          clampedAmountCents,
        );
        final optimisticEnvelopeId = isEditing
            ? existingEnvelope!.id
            : 'optimistic-pocket-${DateTime.now().microsecondsSinceEpoch}';
        final rebalancedByPocketId = <String, int>{
          for (var index = 0; index < siblingPockets.length; index++)
            siblingPockets[index].id: rebalancedSiblingAmounts[index],
        };
        final shouldWriteRolloverFields =
            rolloverEnabledValue ||
            rolloverNegativeValue ||
            rolloverCapCentsValue != null ||
            openingRolloverCentsValue != 0 ||
            existingEnvelope?.hasRolloverFields == true;
        final optimisticPockets = <PocketEnvelope>[
          for (final pocket in allPockets)
            if (pocket.id == existingEnvelope?.id)
              PocketEnvelope(
                id: pocket.id,
                name: name,
                budgetAmountCents: clampedAmountCents,
                spent: pocket.spent,
                currency: selectedCurrency,
                icon: selectedIcon.value,
                color: selectedColor.value,
                logoUrl: selectedLogoUrl.value,
                budgetId: budgetId,
                householdId: pocket.householdId,
                rolloverGroupId: pocket.rolloverGroupId,
                rolloverEnabled: rolloverEnabledValue,
                rolloverNegative: rolloverNegativeValue,
                rolloverCapCents: rolloverCapCentsValue,
                openingRolloverCents: openingRolloverCentsValue,
                rolloverFromPreviousCents:
                    optimisticRolloverBreakdown.rolloverFromPreviousCents,
                automaticIncomingCents:
                    existingEnvelope?.automaticIncomingCents,
                carryOverrideCents: existingEnvelope?.carryOverrideCents,
                hasCarryOverrideFields:
                    existingEnvelope?.hasCarryOverrideFields ?? false,
                hasRolloverFields: shouldWriteRolloverFields,
                availableBudgetCents:
                    optimisticRolloverBreakdown.availableBudgetCents,
                remainingCents: optimisticRolloverBreakdown.remainingCents,
                lastUpdated: DateTime.now(),
                currencyTracking: currencyTrackingValue,
                calculationMode: pocket.calculationMode,
                manualMemberCount: pocket.manualMemberCount,
                fxMissingCount: pocket.fxMissingCount,
                fxEstimatedCount: pocket.fxEstimatedCount,
                fxProvisionalCount: pocket.fxProvisionalCount,
              )
            else
              pocket.copyWith(
                budgetAmountCents:
                    rebalancedByPocketId[pocket.id] ?? pocket.budgetAmountCents,
                currency: selectedCurrency,
                budgetId: budgetId,
              ),
          if (isEditing &&
              !allPockets.any((pocket) => pocket.id == existingEnvelope!.id))
            PocketEnvelope(
              id: existingEnvelope!.id,
              name: name,
              budgetAmountCents: clampedAmountCents,
              spent: existingEnvelope!.spent,
              currency: selectedCurrency,
              icon: selectedIcon.value,
              color: selectedColor.value,
              logoUrl: selectedLogoUrl.value,
              budgetId: budgetId,
              householdId: existingEnvelope!.householdId,
              rolloverGroupId: existingEnvelope!.rolloverGroupId,
              rolloverEnabled: rolloverEnabledValue,
              rolloverNegative: rolloverNegativeValue,
              rolloverCapCents: rolloverCapCentsValue,
              openingRolloverCents: openingRolloverCentsValue,
              rolloverFromPreviousCents:
                  optimisticRolloverBreakdown.rolloverFromPreviousCents,
              automaticIncomingCents: existingEnvelope?.automaticIncomingCents,
              carryOverrideCents: existingEnvelope?.carryOverrideCents,
              hasCarryOverrideFields:
                  existingEnvelope?.hasCarryOverrideFields ?? false,
              hasRolloverFields: shouldWriteRolloverFields,
              availableBudgetCents:
                  optimisticRolloverBreakdown.availableBudgetCents,
              remainingCents: optimisticRolloverBreakdown.remainingCents,
              lastUpdated: DateTime.now(),
              currencyTracking: currencyTrackingValue,
              calculationMode: existingEnvelope!.calculationMode,
              manualMemberCount: existingEnvelope!.manualMemberCount,
              fxMissingCount: existingEnvelope!.fxMissingCount,
              fxEstimatedCount: existingEnvelope!.fxEstimatedCount,
              fxProvisionalCount: existingEnvelope!.fxProvisionalCount,
            ),
          if (!isEditing)
            PocketEnvelope(
              id: optimisticEnvelopeId,
              name: name,
              budgetAmountCents: clampedAmountCents,
              spent: 0,
              currency: selectedCurrency,
              icon: selectedIcon.value,
              color: selectedColor.value,
              logoUrl: selectedLogoUrl.value,
              budgetId: budgetId,
              householdId: scopeParams.scope == PocketsScopeType.personal
                  ? null
                  : householdId,
              rolloverEnabled: rolloverEnabledValue,
              rolloverNegative: rolloverNegativeValue,
              rolloverCapCents: rolloverCapCentsValue,
              openingRolloverCents: openingRolloverCentsValue,
              rolloverFromPreviousCents:
                  optimisticRolloverBreakdown.rolloverFromPreviousCents,
              automaticIncomingCents: existingEnvelope?.automaticIncomingCents,
              carryOverrideCents: existingEnvelope?.carryOverrideCents,
              hasCarryOverrideFields:
                  existingEnvelope?.hasCarryOverrideFields ?? false,
              hasRolloverFields: shouldWriteRolloverFields,
              availableBudgetCents:
                  optimisticRolloverBreakdown.availableBudgetCents,
              remainingCents: optimisticRolloverBreakdown.remainingCents,
              lastUpdated: DateTime.now(),
              currencyTracking: currencyTrackingValue,
            ),
        ];
        final normalizedCategories = selectedCategories.value
            .map((category) => category.trim().toLowerCase())
            .where((category) => category.isNotEmpty)
            .toSet()
            .toList(growable: false);
        pocketsNotifier.applyOptimisticPockets(
          pockets: optimisticPockets,
          totalBudget: totalBudget,
          budgetId: budgetId,
          envelopeCategories: {
            ...previousPocketsState.envelopeCategories,
            if (categoriesKnown.value)
              optimisticEnvelopeId: normalizedCategories,
          },
        );
        queuedMutation = await pocketsNotifier
            .queueCurrentPocketsSnapshotForSync(
              rollbackState: previousPocketsState,
            );

        final writeResult = await pocketsNotifier
            .persistQueuedPocketsSnapshotNow(queuedMutation);
        final envelopeId = isEditing
            ? existingEnvelope!.id
            : writeResult.canonicalPocketIds[optimisticEnvelopeId];
        if (envelopeId == null || envelopeId.isEmpty) {
          throw StateError(
            'The saved Pocket ID was not returned by the server',
          );
        }
        await pocketsNotifier.markQueuedPocketsSnapshotSynced(queuedMutation);

        if (isScopedToHousehold && householdId != null) {
          cacheInvalidator.invalidateHouseholdData(householdId);
        }

        // Keep the active page on its optimistic SQLite-backed state while the
        // backend response reconciles in place.
        await pocketsNotifier.load(bypassCache: true, force: true);

        if (context.mounted) {
          Navigator.of(context).pop();
          final message = isEditing
              ? l10n.budgetUpdated
              : l10n.budgetCreatedSuccessfully;
          AppToast.success(context, message);
        }
      } catch (e) {
        if (queuedMutation != null && e is PocketMonthRevisionConflict) {
          await pocketsNotifier.handlePocketRevisionConflict(queuedMutation, e);
          if (context.mounted) {
            AppToast.error(
              context,
              pocketFeatureErrorMessage(l10n, e) ??
                  ErrorHandler.getUserFriendlyMessage(e),
            );
          }
          return;
        }
        if (queuedMutation != null && shouldKeepQueuedPocketsMutation(e)) {
          if (context.mounted) {
            Navigator.of(context).pop();
            AppToast.info(context, context.l10n.offlineSyncMessage);
          }
          return;
        }
        if (queuedMutation != null) {
          await pocketsNotifier.cancelQueuedPocketsSnapshot(queuedMutation, e);
        }
        final message =
            pocketFeatureErrorMessage(l10n, e) ??
            (isMissingRolloverColumnError(e)
                ? rolloverBackendUnavailableMessage
                : ErrorHandler.getUserFriendlyMessage(e));
        // A queued change's rollback reports it app-wide, with this text
        // when it is localized.
        await pocketsNotifier.restoreOptimisticPockets(
          queuedMutation == null
              ? previousPocketsState
              : previousPocketsState.copyWith(error: message),
          mutation: queuedMutation,
          reportMessage: pocketFeatureErrorMessage(l10n, e),
        );
        if (context.mounted &&
            !pocketsNotifier.hasReportedFailure &&
            !isReportedPocketsFailure(e)) {
          AppToast.error(context, message);
        }
      } finally {
        if (context.mounted) {
          isLoading.value = false;
        }
      }
    }

    Future<void> handleDelete() async {
      if (!isEditing) return;

      if (ref.read(previewModeProvider).isActive) {
        Navigator.of(context, rootNavigator: true).pop();
        AppToast.info(context, context.l10n.previewPocketRemovalSkipped);
        return;
      }

      final l10n = context.l10n;
      final confirmed = await _confirmDelete(context, l10n);
      if (confirmed != true) return;
      if (!context.mounted) return;

      if (budgetId == null || budgetId!.trim().isEmpty) {
        AppToast.error(context, l10n.pleaseSetMonthlyBudgetFirst);
        return;
      }

      if (context.mounted) {
        isLoading.value = true;
      }
      final previousPocketsState = ref.read(pocketsProvider(scopeParams));
      final pocketsNotifier = ref.read(pocketsProvider(scopeParams).notifier);
      final cacheInvalidator = ref.read(cacheInvalidatorProvider);
      PocketsMutationHandle? queuedMutation;
      try {
        // The other Pockets keep their amounts, in Balanced too; what the
        // deleted one had becomes unassigned.
        final optimisticRemaining = <PocketEnvelope>[
          for (final pocket in siblingPockets)
            pocket.copyWith(currency: selectedCurrency, budgetId: budgetId),
        ];
        pocketsNotifier.applyOptimisticPockets(
          pockets: optimisticRemaining,
          totalBudget: totalBudget,
          budgetId: budgetId,
        );
        queuedMutation = await pocketsNotifier
            .queueCurrentPocketsSnapshotForSync(
              deletedPocketIds: [existingEnvelope!.id],
              rollbackState: previousPocketsState,
            );

        await pocketsNotifier.persistQueuedPocketsSnapshotNow(queuedMutation);
        await pocketsNotifier.markQueuedPocketsSnapshotSynced(queuedMutation);

        final isScopedToHousehold =
            scopeParams.scope != PocketsScopeType.personal;
        final householdId = scopeParams.householdId;
        if (isScopedToHousehold && householdId != null) {
          cacheInvalidator.invalidateHouseholdData(householdId);
        }

        // Keep the active page on its optimistic SQLite-backed state while the
        // backend response reconciles in place.
        await pocketsNotifier.load(bypassCache: true, force: true);

        if (context.mounted) {
          Navigator.of(context).pop(); // close sheet
          onDeleteCompleted?.call();
          AppToast.success(context, l10n.pocketDeleted);
        }
      } catch (e) {
        if (queuedMutation != null && e is PocketMonthRevisionConflict) {
          await pocketsNotifier.handlePocketRevisionConflict(queuedMutation, e);
          if (context.mounted) {
            AppToast.error(context, ErrorHandler.getUserFriendlyMessage(e));
          }
          return;
        }
        if (queuedMutation != null && shouldKeepQueuedPocketsMutation(e)) {
          if (context.mounted) {
            Navigator.of(context).pop();
            onDeleteCompleted?.call();
            AppToast.info(context, context.l10n.offlineSyncMessage);
          }
          return;
        }
        if (queuedMutation != null) {
          await pocketsNotifier.cancelQueuedPocketsSnapshot(queuedMutation, e);
        }
        // A queued change's rollback reports it app-wide with this text.
        await pocketsNotifier.restoreOptimisticPockets(
          queuedMutation == null
              ? previousPocketsState
              : previousPocketsState.copyWith(error: l10n.failedToDeletePocket),
          mutation: queuedMutation,
          reportMessage: l10n.failedToDeletePocket,
        );
        if (context.mounted &&
            !pocketsNotifier.hasReportedFailure &&
            !isReportedPocketsFailure(e)) {
          AppToast.error(context, l10n.failedToDeletePocket);
        }
      } finally {
        if (context.mounted) {
          isLoading.value = false;
        }
      }
    }

    confirmController?.attach(handleSave);
    useEffect(() => confirmController?.detach, [confirmController]);

    useEffect(() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        confirmController?.setLoading(isLoading.value);
      });
      return null;
    }, [confirmController, isLoading.value]);

    void openCategoryPicker() {
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: colorScheme.surface.withValues(alpha: 0.0),
        builder: (sheetContext) {
          return CategoryPickerBottomSheet(
            title: l10n.selectCategoriesMultiple,
            allCategories: allCategories,
            customCategories: customExpenseCategories,
            selectedCategories: selectedCategories.value,
            onChanged: (value) {
              categoriesChosen.value = true;
              categoriesKnown.value = true;
              selectedCategories.value = List<String>.from(value);
            },
          );
        },
      );
    }

    Future<void> openAmountKeypad() async {
      final pocketColor = getPocketIconColor(
        selectedColor.value ?? '#6B7280',
        colorScheme,
      );
      final iconData = getPocketIconData(selectedIcon.value ?? 'category');
      final displayName = nameController.text.trim().isEmpty
          ? l10n.thisPocketFallback
          : nameController.text.trim();

      final header = Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: pocketColor.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(100),
          border: Border.all(
            color: pocketColor.withValues(alpha: 0.25),
            width: 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(iconData, size: 12, color: pocketColor),
            const SizedBox(width: 6),
            Text(
              displayName,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: colorScheme.foreground,
              ),
            ),
          ],
        ),
      );

      final value = await showCalculatorKeypadSheet(
        context: context,
        initialValue: amountController.text,
        prefix: resolveCurrencySymbol(currency),
        currency: currency,
        header: header,
      );
      if (value != null) {
        final normalizedValue = normalizeEnteredAmountText(value);
        amountController.value = TextEditingValue(
          text: normalizedValue,
          selection: TextSelection.collapsed(offset: normalizedValue.length),
        );
      }
    }

    void setAmountFromSliderPercent(double value) {
      final pct = value.clamp(0.0, 100.0);
      final newCents = quantizePocketBudgetAmountCents(
        ((pct / 100.0) * maxBudgetCents)
            .round()
            .clamp(0, maxBudgetCents)
            .toInt(),
        stepCents: allocationStepCents,
      );
      amountController.value = TextEditingValue(
        text: formatAmount(centsToAmount(newCents)),
      );
    }

    final currencySymbol = resolveCurrencySymbol(currency);
    final accentColor = _hexOrPrimary(selectedColor.value, colorScheme);
    final animationDuration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 200);

    return PopScope(
      canPop: !isLoading.value,
      child: SafeArea(
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: () => FocusScope.of(context).unfocus(),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (confirmController == null)
                Align(
                  alignment: Alignment.centerRight,
                  child: Padding(
                    padding: const EdgeInsets.only(
                      right: 20,
                      top: 4,
                      bottom: 4,
                    ),
                    child: MonekoSheetConfirmButton(
                      onPressed: handleSave,
                      isLoading: isLoading.value,
                    ),
                  ),
                ),
              Flexible(
                child: SingleChildScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Identity: the avatar opens color and icon, so those
                      // two rows stay out of sight until someone wants them.
                      Row(
                        children: [
                          _PocketAvatarButton(
                            key: const ValueKey('pocket_avatar_button'),
                            icon: getPocketIconData(
                              selectedIcon.value ?? 'category',
                            ),
                            logoUrl: selectedLogoUrl.value,
                            accentColor: accentColor,
                            semanticLabel:
                                '${l10n.pocketColorLabel} / ${l10n.pocketIconLabel}',
                            onTap: () => appearanceExpanded.value =
                                !appearanceExpanded.value,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: CustomTextField(
                              controller: nameController,
                              placeholder: l10n.pocketNamePlaceholder,
                            ),
                          ),
                        ],
                      ),
                      AnimatedSize(
                        duration: animationDuration,
                        curve: Curves.easeOutCubic,
                        alignment: AlignmentDirectional.topStart,
                        child: appearanceExpanded.value
                            ? Padding(
                                padding: const EdgeInsets.only(top: 16),
                                child: _PocketAppearancePanel(
                                  selectedColor: selectedColor.value,
                                  onColorChanged: (color) =>
                                      selectedColor.value = color,
                                  selectedIcon: selectedIcon.value,
                                  selectedLogoUrl: selectedLogoUrl.value,
                                  accentColor: accentColor,
                                  logoPickerEnabled: !ref
                                      .read(previewModeProvider)
                                      .isActive,
                                  onIconSelected: (iconName) {
                                    selectedIcon.value = iconName;
                                    selectedLogoUrl.value = null;
                                  },
                                  onLogoChanged: (value) {
                                    selectedLogoUrl.value = value;
                                    if (value != null) {
                                      selectedIcon.value = null;
                                    }
                                  },
                                ),
                              )
                            : const SizedBox(width: double.infinity),
                      ),
                      const SizedBox(height: _fieldGap),
                      PocketEditorFieldLabel(l10n.pocketCategoriesLabel),
                      const SizedBox(height: _labelGap),
                      _CategoryPickerField(
                        categories: selectedCategories.value,
                        placeholder: pocketFeatures.canAssignTransactions
                            ? l10n.pocketCategoriesOptionalHint
                            : l10n.tapToSelectCategories,
                        onTap: openCategoryPicker,
                      ),
                      const SizedBox(height: _sectionGap),
                      // It decides how the amount below affects the other
                      // Pockets. With none, there is nothing to rebalance, so
                      // the choice would only add noise.
                      if (siblingPockets.isNotEmpty) ...[
                        _OtherPocketsModeSelector(
                          autoAdjust: autoAdjustOtherPockets.value,
                          enabled: !isLoading.value,
                          onChanged: setAutoAdjustOtherPockets,
                        ),
                        const SizedBox(height: _sectionGap),
                      ],
                      PocketEditorFieldLabel(l10n.budgetAmount),
                      const SizedBox(height: _labelGap),
                      _BudgetAmountCard(
                        key: const ValueKey('pocket_budget_amount_card'),
                        amountText: hasAmount
                            ? '$currencySymbol${amountController.text}'
                            : null,
                        totalText:
                            '$currencySymbol${formatLocalizedAmount(totalBudget)}',
                        percentText: '${previewShare.toStringAsFixed(2)}%',
                        sliderPercent: sliderPercent,
                        onAmountTap: openAmountKeypad,
                        onSliderChanged:
                            (maxBudgetCents <= 0 || isLoading.value)
                            ? null
                            : setAmountFromSliderPercent,
                        exceededText: previewExceededBudgetCents > 0
                            ? '${l10n.budgetExceededByLabel} ${formatLocalizedAmount(previewExceededBudgetCents / 100.0)}'
                            : null,
                      ),
                      const SizedBox(height: _fieldGap),
                      _BudgetDistributionPreview(
                        totalBudget: totalBudget,
                        otherPockets: siblingPockets,
                        otherPocketAmountsCents: previewSiblingAmounts,
                        currentAmountCents: previewAmountCents,
                        currentPocketColor: selectedColor.value,
                        currentPocketName: nameController.text.trim().isEmpty
                            ? l10n.thisPocketFallback
                            : nameController.text.trim(),
                        colorScheme: colorScheme,
                        showUnassignedBudget: !autoAdjustOtherPockets.value,
                      ),
                      const SizedBox(height: _sectionGap),
                      PocketEditorGroup(
                        children: [
                          _RolloverSettingsSection(
                            currency: currency,
                            rolloverEnabled: rolloverEnabled.value,
                            rolloverNegative: rolloverNegative.value,
                            openingRolloverController:
                                openingRolloverController,
                            rolloverCapController: rolloverCapController,
                            onRolloverEnabledChanged: isLoading.value
                                ? null
                                : setRolloverEnabled,
                            onRolloverNegativeChanged: isLoading.value
                                ? null
                                : (value) => rolloverNegative.value = value,
                          ),
                          if (pocketFeatures.canTrackAllCurrencies)
                            PocketCurrencyTrackingSwitch(
                              value: includeOtherCurrencies.value,
                              currency: selectedCurrency,
                              onChanged: isLoading.value
                                  ? null
                                  : (value) =>
                                        includeOtherCurrencies.value = value,
                            ),
                        ],
                      ),
                      if (isEditing) ...[
                        const SizedBox(height: 24),
                        SizedBox(
                          width: double.infinity,
                          child: PlainAdaptiveButton(
                            onPressed: isLoading.value ? null : handleDelete,
                            child: Text(
                              l10n.delete,
                              style: TextStyle(
                                color: colorScheme.destructive,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The Pocket's icon (or logo) on its color. Tapping it opens color and icon
/// choices; the small badge says there is more behind it.
class _PocketAvatarButton extends StatelessWidget {
  const _PocketAvatarButton({
    super.key,
    required this.icon,
    required this.logoUrl,
    required this.accentColor,
    required this.semanticLabel,
    required this.onTap,
  });

  final IconData icon;
  final String? logoUrl;
  final Color accentColor;
  final String semanticLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final hasLogo = logoUrl?.trim().isNotEmpty == true;
    final fallback = Icon(icon, size: 24, color: accentColor);
    return Semantics(
      button: true,
      label: semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOut,
              width: pocketEditorFieldMinHeight,
              height: pocketEditorFieldMinHeight,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: accentColor.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(pocketEditorFieldRadius),
              ),
              child: hasLogo
                  ? CachedNetworkImage(
                      imageUrl: logoUrl!,
                      fit: BoxFit.cover,
                      placeholder: (_, __) => Center(child: fallback),
                      errorWidget: (_, __, ___) => Center(child: fallback),
                    )
                  : Center(child: fallback),
            ),
            Positioned(
              right: -4,
              bottom: -4,
              child: Container(
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  color: colorScheme.sheetElementBackground,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: colorScheme.homeCardShadow,
                      blurRadius: 4,
                      offset: const Offset(0, 1),
                    ),
                  ],
                ),
                child: Icon(
                  Icons.palette_outlined,
                  size: 12,
                  color: colorScheme.mutedForeground,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PocketAppearancePanel extends StatelessWidget {
  const _PocketAppearancePanel({
    required this.selectedColor,
    required this.onColorChanged,
    required this.selectedIcon,
    required this.selectedLogoUrl,
    required this.accentColor,
    required this.logoPickerEnabled,
    required this.onIconSelected,
    required this.onLogoChanged,
  });

  final String? selectedColor;
  final ValueChanged<String> onColorChanged;
  final String? selectedIcon;
  final String? selectedLogoUrl;
  final Color accentColor;
  final bool logoPickerEnabled;
  final ValueChanged<String> onIconSelected;
  final ValueChanged<String?> onLogoChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PocketEditorFieldLabel(l10n.pocketColorLabel),
        const SizedBox(height: _labelGap),
        ColorSelectionSwatchRow(
          selectedHex: selectedColor,
          onChanged: onColorChanged,
          presetColors: AppTheme.pocketPresetColors,
          sweepColors: AppTheme.pocketColorSweep,
          fallbackColor: AppTheme.pocketDefaultBlue,
        ),
        const SizedBox(height: _fieldGap),
        PocketEditorFieldLabel(l10n.pocketIconLabel),
        const SizedBox(height: _labelGap),
        _PocketIconRow(
          selectedIcon: selectedIcon,
          selectedLogoUrl: selectedLogoUrl,
          accentColor: accentColor,
          logoPickerEnabled: logoPickerEnabled,
          onIconSelected: onIconSelected,
          onLogoChanged: onLogoChanged,
        ),
      ],
    );
  }
}

/// Opens the category picker. Shares the field surface with the name input so
/// the rows line up.
class _CategoryPickerField extends StatelessWidget {
  const _CategoryPickerField({
    required this.categories,
    required this.placeholder,
    required this.onTap,
  });

  final List<String> categories;
  final String placeholder;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return PocketEditorFieldSurface(
      onTap: onTap,
      child: Row(
        children: [
          Expanded(
            child: categories.isEmpty
                ? Text(
                    placeholder,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w400,
                      color: colorScheme.mutedForeground,
                    ),
                  )
                : Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final category in categories)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: colorScheme.primary.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            getCategoryTranslation(context, category),
                            style: TextStyle(
                              fontSize: 12,
                              color: colorScheme.primary,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
          const SizedBox(width: 8),
          Icon(
            Icons.chevron_right,
            color: colorScheme.mutedForeground,
            size: 20,
          ),
        ],
      ),
    );
  }
}

/// The budget amount, its share of the total and the slider as one card. The
/// amount is the one large number in the sheet.
class _BudgetAmountCard extends StatelessWidget {
  const _BudgetAmountCard({
    super.key,
    required this.amountText,
    required this.totalText,
    required this.percentText,
    required this.sliderPercent,
    required this.onAmountTap,
    required this.onSliderChanged,
    required this.exceededText,
  });

  final String? amountText;
  final String totalText;
  final String percentText;
  final double sliderPercent;
  final VoidCallback onAmountTap;
  final ValueChanged<double>? onSliderChanged;
  final String? exceededText;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 200);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      decoration: pocketEditorSurfaceDecoration(colorScheme),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onAmountTap,
            child: Row(
              children: [
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: amountText ?? l10n.tapToSet,
                          style: amountText != null
                              ? TextStyle(
                                  fontSize: 28,
                                  fontWeight: FontWeight.w700,
                                  color: colorScheme.foreground,
                                )
                              : TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w400,
                                  color: colorScheme.mutedForeground,
                                ),
                        ),
                        TextSpan(
                          text: '  /  $totalText',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: colorScheme.mutedForeground,
                          ),
                        ),
                        WidgetSpan(
                          alignment: PlaceholderAlignment.middle,
                          child: Padding(
                            padding: const EdgeInsetsDirectional.only(
                              start: 10,
                            ),
                            child: Icon(
                              Icons.edit_outlined,
                              size: 16,
                              color: colorScheme.mutedForeground,
                            ),
                          ),
                        ),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  percentText,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: colorScheme.mutedForeground,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          SizedBox(
            width: double.infinity,
            child: AdaptiveSlider(
              value: sliderPercent,
              min: 0,
              max: 100,
              divisions: 100,
              onChanged: onSliderChanged,
            ),
          ),
          AnimatedSize(
            duration: duration,
            curve: Curves.easeOutCubic,
            alignment: AlignmentDirectional.topStart,
            child: AnimatedSwitcher(
              duration: duration,
              child: exceededText != null
                  ? Padding(
                      key: const ValueKey('budget_exceeded_warning'),
                      padding: const EdgeInsets.only(top: 4, bottom: 4),
                      child: Row(
                        children: [
                          Icon(
                            Icons.warning_amber_rounded,
                            size: 16,
                            color: colorScheme.error,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              exceededText!,
                              style: TextStyle(
                                fontSize: 12,
                                color: colorScheme.error,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    )
                  : const SizedBox(
                      key: ValueKey('no_budget_warning'),
                      width: double.infinity,
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PocketIconRow extends StatelessWidget {
  const _PocketIconRow({
    required this.selectedIcon,
    required this.selectedLogoUrl,
    required this.accentColor,
    required this.logoPickerEnabled,
    required this.onIconSelected,
    required this.onLogoChanged,
  });

  final String? selectedIcon;
  final String? selectedLogoUrl;
  final Color accentColor;
  final bool logoPickerEnabled;
  final ValueChanged<String> onIconSelected;
  final ValueChanged<String?> onLogoChanged;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: 44,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: pocketIconNames.length + 1,
        separatorBuilder: (_, __) => const SizedBox(width: 12),
        itemBuilder: (context, index) {
          if (index == 0) {
            return RoundedLogoPicker(
              logoUrl: selectedLogoUrl,
              storagePathPrefix: StorageConfig.pocketLogosPath,
              onChanged: onLogoChanged,
              fallbackIcon: getPocketIconData(selectedIcon ?? 'category'),
              accentColor: accentColor,
              enabled: logoPickerEnabled,
            );
          }

          final iconName = pocketIconNames[index - 1];
          final isSelected =
              selectedLogoUrl == null && selectedIcon == iconName;

          return GestureDetector(
            onTap: () => onIconSelected(iconName),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              curve: Curves.easeOut,
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: isSelected
                    ? accentColor.withValues(alpha: 0.14)
                    : colorScheme.sheetElementBackground,
                shape: BoxShape.circle,
                border: isSelected
                    ? Border.all(color: accentColor, width: 1.5)
                    : null,
              ),
              child: Icon(
                getPocketIconData(iconName),
                color: isSelected ? accentColor : colorScheme.mutedForeground,
                size: 20,
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Balanced vs. manual handling of the other Pockets. This is a choice between
/// two named options, not an on/off setting, so it is a segmented control; the
/// caption beneath explains the selected option.
class _OtherPocketsModeSelector extends StatelessWidget {
  const _OtherPocketsModeSelector({
    required this.autoAdjust,
    required this.enabled,
    required this.onChanged,
  });

  final bool autoAdjust;
  final bool enabled;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        IgnorePointer(
          ignoring: !enabled,
          child: MonekoSegmentedControl(
            // Manual, the default, comes first.
            labels: [l10n.manualMode, l10n.balancedMode],
            selectedIndex: autoAdjust ? 1 : 0,
            height: 44,
            onValueChanged: (index) {
              final nextAutoAdjust = index == 1;
              if (nextAutoAdjust == autoAdjust) return;
              HapticFeedback.selectionClick();
              onChanged(nextAutoAdjust);
            },
          ),
        ),
        const SizedBox(height: 8),
        AnimatedSize(
          duration: duration,
          curve: Curves.easeOutCubic,
          alignment: AlignmentDirectional.topStart,
          child: AnimatedSwitcher(
            duration: duration,
            layoutBuilder: (currentChild, previousChildren) => Stack(
              alignment: AlignmentDirectional.topStart,
              children: [...previousChildren, ?currentChild],
            ),
            child: SizedBox(
              key: ValueKey(autoAdjust),
              width: double.infinity,
              child: Text(
                autoAdjust
                    ? l10n.autoAdjustSubtitle
                    : l10n.manualAdjustSubtitle,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.3,
                  color: colorScheme.mutedForeground,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Rollover is a switch row; its extra settings appear beneath it as rows of
/// the same group, and the long example sits behind the info hint.
class _RolloverSettingsSection extends StatelessWidget {
  const _RolloverSettingsSection({
    required this.currency,
    required this.rolloverEnabled,
    required this.rolloverNegative,
    required this.openingRolloverController,
    required this.rolloverCapController,
    required this.onRolloverEnabledChanged,
    required this.onRolloverNegativeChanged,
  });

  final String currency;
  final bool rolloverEnabled;
  final bool rolloverNegative;
  final TextEditingController openingRolloverController;
  final TextEditingController rolloverCapController;
  final ValueChanged<bool>? onRolloverEnabledChanged;
  final ValueChanged<bool>? onRolloverNegativeChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final currencySymbol = resolveCurrencySymbol(currency);
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 220);

    return Column(
      children: [
        PocketEditorSwitchRow(
          title: l10n.pocketRolloverSettingsTitle,
          description: l10n.pocketRolloverSettingsDescription,
          infoMessage: l10n.pocketRolloverSettingsExample(currencySymbol),
          value: rolloverEnabled,
          onChanged: onRolloverEnabledChanged,
        ),
        AnimatedSize(
          duration: duration,
          curve: Curves.easeInOut,
          alignment: AlignmentDirectional.topStart,
          child: AnimatedSwitcher(
            duration: duration,
            child: rolloverEnabled
                ? Column(
                    key: const ValueKey('rollover_settings_enabled'),
                    children: [
                      const PocketEditorDivider(),
                      PocketEditorSwitchRow(
                        title: l10n.pocketRolloverCarryOverspendingLabel,
                        description:
                            l10n.pocketRolloverOverspendingEnabledDescription,
                        value: rolloverNegative,
                        onChanged: onRolloverNegativeChanged,
                      ),
                      const PocketEditorDivider(),
                      PocketEditorValueRow(
                        label: l10n.pocketRolloverOpeningLabel,
                        infoMessage: l10n.pocketRolloverOpeningDescription,
                        controller: openingRolloverController,
                        hint: '${currencySymbol}0',
                        symbol: currencySymbol,
                        currency: currency,
                        keyboardType: const TextInputType.numberWithOptions(
                          signed: true,
                          decimal: true,
                        ),
                      ),
                      const PocketEditorDivider(),
                      PocketEditorValueRow(
                        label: l10n.pocketNextCycleCarryLimit,
                        controller: rolloverCapController,
                        hint: l10n.pocketRolloverUnlimitedPlaceholder,
                        symbol: currencySymbol,
                        currency: currency,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                      ),
                    ],
                  )
                : const SizedBox(
                    key: ValueKey('rollover_settings_disabled'),
                    width: double.infinity,
                  ),
          ),
        ),
      ],
    );
  }
}

class _BudgetDistributionPreview extends StatelessWidget {
  const _BudgetDistributionPreview({
    required this.totalBudget,
    required this.otherPockets,
    required this.otherPocketAmountsCents,
    required this.currentAmountCents,
    required this.currentPocketColor,
    required this.currentPocketName,
    required this.colorScheme,
    required this.showUnassignedBudget,
  });

  final double totalBudget;
  final List<PocketEnvelope> otherPockets;
  final List<int> otherPocketAmountsCents;
  final int currentAmountCents;
  final String? currentPocketColor;
  final String currentPocketName;
  final ColorScheme colorScheme;
  final bool showUnassignedBudget;

  @override
  Widget build(BuildContext context) {
    if (totalBudget <= 0) return const SizedBox.shrink();
    final l10n = context.l10n;

    final totalBudgetCents = (totalBudget * 100).round();
    final unassignedColor = colorScheme.surfaceContainerHighest;
    final rawSegments = <_Segment>[
      for (var index = 0; index < otherPockets.length; index++)
        _Segment(
          label: otherPockets[index].name.isEmpty
              ? context.l10n.pocketSegmentLabel
              : otherPockets[index].name,
          share: totalBudgetCents > 0
              ? (math.max(0, otherPocketAmountsCents[index]) /
                        totalBudgetCents) *
                    100
              : 0.0,
          color: _hexOrPrimary(otherPockets[index].color, colorScheme),
        ),
      _Segment(
        label: currentPocketName.isEmpty
            ? context.l10n.thisPocketSegmentLabel
            : currentPocketName,
        share: totalBudgetCents > 0
            ? (math.max(0, currentAmountCents) / totalBudgetCents) * 100
            : 0.0,
        color: _hexOrPrimary(currentPocketColor, colorScheme),
        isCurrent: true,
      ),
    ];
    final totalAllocatedShare = rawSegments.fold<double>(
      0.0,
      (sum, segment) => sum + segment.share,
    );
    final unassignedShare = (100.0 - totalAllocatedShare)
        .clamp(0.0, 100.0)
        .toDouble();
    final visibleSegments = <_Segment>[];
    var remainingCapacity = 100.0;
    for (final segment in rawSegments) {
      if (remainingCapacity <= 0) break;
      final visibleShare = segment.share
          .clamp(0.0, remainingCapacity)
          .toDouble();
      if (visibleShare > 0) {
        visibleSegments.add(segment.copyWith(share: visibleShare));
        remainingCapacity -= visibleShare;
      }
    }
    if (showUnassignedBudget && unassignedShare > 0) {
      visibleSegments.add(
        _Segment(
          label: l10n.unassigned,
          share: unassignedShare,
          color: unassignedColor,
          isUnassigned: true,
        ),
      );
    }
    final legendSegments = <_Segment>[
      ...rawSegments.where((segment) => segment.share > 0),
      if (showUnassignedBudget && unassignedShare > 0)
        _Segment(
          label: l10n.unassigned,
          share: unassignedShare,
          color: unassignedColor,
          isUnassigned: true,
        ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PocketEditorFieldLabel(context.l10n.budgetImpactTitle),
        const SizedBox(height: 12),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: Container(
            height: 12,
            width: double.infinity,
            color: colorScheme.surfaceContainerHighest,
            child: Row(
              children: [
                for (final seg in visibleSegments)
                  if (seg.share > 0)
                    Flexible(
                      flex: math.max(1, (seg.share * 10).round()),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        decoration: BoxDecoration(
                          color: seg.color,
                          border: seg.isUnassigned
                              ? Border.all(
                                  color: colorScheme.outline.withValues(
                                    alpha: 0.12,
                                  ),
                                )
                              : null,
                        ),
                      ),
                    ),
                if (!showUnassignedBudget && remainingCapacity > 0)
                  Flexible(
                    flex: math.max(1, (remainingCapacity * 10).round()),
                    child: Container(
                      color: colorScheme.surface.withValues(alpha: 0.0),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            for (final seg in legendSegments)
              _LegendItem(
                color: seg.color,
                label: seg.label,
                colorScheme: colorScheme,
                outlined: seg.isUnassigned,
              ),
          ],
        ),
      ],
    );
  }
}

class _Segment {
  const _Segment({
    required this.label,
    required this.share,
    required this.color,
    this.isCurrent = false,
    this.isUnassigned = false,
  });

  final String label;
  final double share;
  final Color color;
  final bool isCurrent;
  final bool isUnassigned;

  _Segment copyWith({double? share}) {
    return _Segment(
      label: label,
      share: share ?? this.share,
      color: color,
      isCurrent: isCurrent,
      isUnassigned: isUnassigned,
    );
  }
}

Color _hexOrPrimary(String? hex, ColorScheme scheme) {
  if (hex == null || hex.isEmpty) return scheme.primary;
  try {
    final value = int.parse(hex.replaceFirst('#', ''), radix: 16);
    return Color(0xFF000000 | value);
  } catch (_) {
    return scheme.primary;
  }
}

class _LegendItem extends StatelessWidget {
  const _LegendItem({
    required this.color,
    required this.label,
    required this.colorScheme,
    this.outlined = false,
  });

  final Color color;
  final String label;
  final ColorScheme colorScheme;
  final bool outlined;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: outlined
                ? Border.all(color: colorScheme.outline.withValues(alpha: 0.35))
                : null,
          ),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            color: colorScheme.mutedForeground,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

/// The currency policy a Pocket editor save sends. "Auto-add other
/// currencies" governs automatic category matching only; explicitly added
/// expenses count in any currency either way. A new Pocket sends the switch
/// (on by default). An existing Pocket keeps its stored policy, a legacy null
/// staying native-only, unless the user changed the switch. Without the
/// switch nothing changes. Same contract as Desktop's
/// pocketEditCurrencyTrackingIntent.
String? pocketEditorCurrencyTracking({
  required bool switchAvailable,
  required bool isNew,
  required String? existingTracking,
  required bool includeOtherCurrencies,
}) {
  if (!switchAvailable) return existingTracking;
  if (!isNew && includeOtherCurrencies == (existingTracking == 'all')) {
    return existingTracking;
  }
  return includeOtherCurrencies ? 'all' : 'base';
}
