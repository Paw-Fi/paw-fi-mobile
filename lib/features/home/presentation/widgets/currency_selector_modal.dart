import 'package:flutter/material.dart';

import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:moneko/core/constants/links.dart';
import 'package:moneko/core/services/widget_service.dart';
import 'package:moneko/features/home/presentation/models/models.dart';
import 'package:moneko/features/home/presentation/state/state.dart';
import 'package:moneko/features/utils/currency.dart';
import 'package:moneko/features/utils/currency_flags.dart';
import 'package:moneko/core/resources/lib/supabase.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/core/subscription/plan_access.dart';
import 'package:moneko/core/theme/app_theme.dart';

import 'package:moneko/features/recurring/presentation/providers/recurring_page_command_provider.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_provider.dart';
import 'package:moneko/features/subscription/presentation/widgets/plus_locked_sheet.dart';

/// Shows a full-screen currency selector modal and returns the selected currency code
Future<String?> showCurrencySelectorModal(
  BuildContext context,
  WidgetRef ref, {
  bool showAllByDefault = false,
  bool preselectPrimary = true,
  bool isOnboardingFlow = false,
  bool filterActiveSpace = false,
}) async {
  final navigator = Navigator.maybeOf(context, rootNavigator: true);
  if (navigator == null) return null;
  return navigator.push<String>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => CurrencySelectorScreen(
        showAllByDefault: showAllByDefault,
        preselectPrimary: preselectPrimary,
        isOnboardingFlow: isOnboardingFlow,
        filterActiveSpace: filterActiveSpace,
      ),
    ),
  );
}

Future<void> _syncPreferredCurrencyOnBackend(
  String currency,
  BuildContext context,
) async {
  final userId = supabase.auth.currentSession?.user.id;
  if (userId == null || userId.isEmpty) {
    throw Exception(context.l10n.missingUserSession);
  }
  final response = await supabase.functions.invoke(
    'update-preferred-currency',
    body: {
      'currency': currency,
      'userId': userId,
    },
  );

  if (response.status >= 400) {
    throw Exception(context.l10n.requestFailed(response.status));
  }

  final payloadData = response.data;
  if (payloadData is! Map) {
    throw Exception(context.l10n.invalidResponse);
  }
  final payload = payloadData.cast<String, dynamic>();
  if (payload['ok'] != true) {
    throw Exception(
      (payload['error'] ?? context.l10n.unableToUpdateCurrency).toString(),
    );
  }
}

/// [isPicked] is false for a currency its user never picked, such as the app's
/// USD: it is shown again, but not stored as their choice.
Future<void> _applyLocalCurrencySelection(
  ProviderContainer container, {
  required String primaryCurrency,
  required List<String> selectedCurrencies,
  bool isPicked = true,
}) async {
  final service = container.read(currencyPreferenceServiceProvider);
  final filterNotifier = container.read(homeFilterProvider.notifier);
  final analyticsNotifier = container.read(analyticsProvider.notifier);

  isPicked
      ? await service.setSelectedCurrency(primaryCurrency)
      : await service.clearSelectedCurrency();
  await service.setSelectedCurrencies(selectedCurrencies);
  filterNotifier.setAccountDefaults(
    HomeFilterState(
      selectedCurrency: primaryCurrency,
      selectedCurrencies: selectedCurrencies,
      hasExplicitCurrency: isPicked,
    ),
  );
  if (isPicked) analyticsNotifier.updatePreferredCurrency(primaryCurrency);
  await WidgetService().saveSelectedWidgetCurrency(primaryCurrency);
  await WidgetService().reloadWidgets();
}

Future<void> _retryCurrencySelectionSync({
  required ProviderContainer container,
  required BuildContext toastContext,
  required String primaryCurrency,
  required List<String> selectedCurrencies,
  required String successMessage,
  required String retryFailedMessage,
}) async {
  try {
    await _applyLocalCurrencySelection(
      container,
      primaryCurrency: primaryCurrency,
      selectedCurrencies: selectedCurrencies,
    );
    await _syncPreferredCurrencyOnBackend(primaryCurrency, toastContext);
    if (toastContext.mounted) {
      AppToast.success(toastContext, successMessage);
    }
  } catch (error) {
    if (toastContext.mounted) {
      AppToast.error(toastContext, retryFailedMessage);
    }
  }
}

/// Full-screen currency selector screen
class CurrencySelectorScreen extends ConsumerStatefulWidget {
  final bool showAllByDefault;
  final bool preselectPrimary;
  final bool isOnboardingFlow;
  final bool filterActiveSpace;

  const CurrencySelectorScreen({
    super.key,
    this.showAllByDefault = false,
    this.preselectPrimary = true,
    this.isOnboardingFlow = false,
    this.filterActiveSpace = false,
  });

  @override
  ConsumerState<CurrencySelectorScreen> createState() =>
      _CurrencySelectorScreenState();
}

class _CurrencySelectorScreenState
    extends ConsumerState<CurrencySelectorScreen> {
  bool _showAllCurrencies = false;
  List<String>? _customOrder;
  List<String>? _selectedCurrencies;
  String? _primaryCurrency;
  bool _hasEnforcedFreeCurrencySelection = false;
  bool _isSavingSpaceSelection = false;
  late final CurrencyFilterScope? _openedScope;
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  List<String>? _stableCurrencyCodes;

  @override
  void initState() {
    super.initState();
    _openedScope = widget.filterActiveSpace
        ? ref.read(activeCurrencyFilterSpaceProvider)?.scope
        : null;
    // When requested (e.g., onboarding), start with all currencies expanded
    _showAllCurrencies = widget.showAllByDefault;
    _loadPreferences();
  }

  Future<void> _loadPreferences() async {
    try {
      if (!mounted) return;
      final service = ref.read(currencyPreferenceServiceProvider);
      final order = await service.getCurrencyOrder();
      final selectedCurrencies = widget.filterActiveSpace
          ? null
          : await service.getSelectedCurrencies();
      if (order != null && mounted) {
        setState(() {
          _customOrder = order;
          _selectedCurrencies ??= selectedCurrencies;
          _stableCurrencyCodes = order;
        });
      } else if (mounted) {
        setState(() {
          _selectedCurrencies ??= selectedCurrencies;
        });
      }
    } catch (e) {}
  }

  Future<void> _saveCustomOrder(List<String> order) async {
    try {
      if (!mounted) return;
      final service = ref.read(currencyPreferenceServiceProvider);
      await service.setCurrencyOrder(order);
      if (mounted) {
        setState(() {
          _customOrder = order;
          _stableCurrencyCodes = order;
        });
      }
    } catch (e) {}
  }

  void _initializeStableCurrencyList(List<CurrencySummary> activeCurrencies,
      List<CurrencySummary> inactiveCurrencies, String primaryCurrency) {
    if (_stableCurrencyCodes != null) return;

    final allOrdered = <CurrencySummary>[
      ...activeCurrencies,
      ...inactiveCurrencies,
    ];

    // Initial sort: Primary at top
    if (primaryCurrency.isNotEmpty) {
      final index =
          allOrdered.indexWhere((s) => s.currencyCode == primaryCurrency);
      if (index > 0) {
        final selected = allOrdered.removeAt(index);
        allOrdered.insert(0, selected);
      }
    }

    _stableCurrencyCodes = allOrdered.map((s) => s.currencyCode).toList();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<CurrencySummary> _applyCustomOrder(List<CurrencySummary> currencies) {
    if (_customOrder == null || _customOrder!.isEmpty) {
      return currencies;
    }

    final orderedList = <CurrencySummary>[];
    final currencyMap = {for (var c in currencies) c.currencyCode: c};

    // Add currencies in custom order
    for (final code in _customOrder!) {
      if (currencyMap.containsKey(code)) {
        orderedList.add(currencyMap[code]!);
        currencyMap.remove(code);
      }
    }

    // Add any remaining currencies not in custom order
    orderedList.addAll(currencyMap.values);

    return orderedList;
  }

  List<String> _normalizeCurrencySelection(Iterable<String> currencies) {
    final seen = <String>{};
    final normalized = <String>[];
    for (final currency in currencies) {
      final code = currency.trim().toUpperCase();
      if (code.isEmpty || seen.contains(code)) continue;
      seen.add(code);
      normalized.add(code);
    }
    return normalized;
  }

  void _updateDraft(String primary, Iterable<String> included) {
    setState(() {
      _primaryCurrency = primary;
      _selectedCurrencies = _normalizeCurrencySelection([primary, ...included]);
    });
  }

  Future<void> _saveSelection({
    required String primaryCurrency,
    required List<String> selectedCurrencies,
  }) async {
    final previousFilterState = widget.filterActiveSpace
        ? ref.read(homeFilterProvider)
        : ref.read(homeFilterProvider.notifier).accountDefaults;
    final previousCurrency = previousFilterState.selectedCurrency;
    final previousCurrencies = previousFilterState.normalizedSelectedCurrencies;
    final normalizedPrimary = primaryCurrency.trim().toUpperCase();
    final normalizedSelected = _normalizeCurrencySelection([
      normalizedPrimary,
      ...selectedCurrencies,
    ]);
    final resolvedPrimary = normalizedPrimary.isNotEmpty
        ? normalizedPrimary
        : (normalizedSelected.isNotEmpty
            ? normalizedSelected.first
            : (previousCurrency?.trim().toUpperCase() ?? ''));

    if (resolvedPrimary.isEmpty) {
      AppToast.warning(context, context.l10n.selectCurrencyFirst);
      return;
    }

    final resolvedSelected = _normalizeCurrencySelection([
      resolvedPrimary,
      ...normalizedSelected,
    ]);
    ref.read(recurringPushVisitProvider.notifier).state = null;
    if (widget.filterActiveSpace) {
      await _saveSpaceSelection(resolvedPrimary, resolvedSelected);
      return;
    }
    final container = ProviderScope.containerOf(context, listen: false);
    final toastContext = Navigator.maybeOf(
      context,
      rootNavigator: true,
    )?.context;
    final failedToSyncCurrencyMessage = context.l10n.failedToSyncCurrency;
    final retryLabel = context.l10n.retry;
    final successMessage = context.l10n.currencyUpdatedSuccess;
    final retryFailedMessage = context.l10n.retryFailed('');
    final service = ref.read(currencyPreferenceServiceProvider);
    final analytics = ref.read(analyticsProvider.notifier);
    final previousPreferred =
        ref.read(analyticsProvider).contact?.preferredCurrency;
    final previousStoredCurrencies = await service.getSelectedCurrencies();

    await _applyLocalCurrencySelection(
      container,
      primaryCurrency: resolvedPrimary,
      selectedCurrencies: resolvedSelected,
    );

    if (mounted) {
      Navigator.pop(context, resolvedPrimary);
    }

    final hasSession = supabase.auth.currentSession != null;
    if (!hasSession) return;

    try {
      await _syncPreferredCurrencyOnBackend(resolvedPrimary, context);
    } catch (error) {
      if (previousCurrency != null) {
        await _applyLocalCurrencySelection(
          container,
          primaryCurrency: previousCurrency,
          selectedCurrencies: previousCurrencies ?? <String>[previousCurrency],
          isPicked: previousFilterState.hasExplicitCurrency,
        );
        if (!previousFilterState.hasExplicitCurrency) {
          analytics.updatePreferredCurrency(previousPreferred);
          if (previousStoredCurrencies == null) {
            await service.clearSelectedCurrencies();
          }
        }
      }

      if (toastContext != null && toastContext.mounted) {
        AppToast.action(
          toastContext,
          failedToSyncCurrencyMessage,
          actionLabel: retryLabel,
          type: AppToastType.warning,
          onPressed: () => _retryCurrencySelectionSync(
            container: container,
            toastContext: toastContext,
            primaryCurrency: resolvedPrimary,
            selectedCurrencies: resolvedSelected,
            successMessage: successMessage,
            retryFailedMessage: retryFailedMessage,
          ),
        );
      }
    }
  }

  Future<void> _saveSpaceSelection(
    String primaryCurrency,
    List<String> currencies,
  ) async {
    if (_isSavingSpaceSelection ||
        _openedScope != ref.read(activeCurrencyFilterSpaceProvider)?.scope) {
      return;
    }
    final subscription = ref.read(subscriptionNotifierProvider);
    final primaryOnly = subscription.hasValue &&
        !hasPremiumFeatureAccess(subscription.valueOrNull);

    setState(() => _isSavingSpaceSelection = true);
    try {
      await ref.read(homeFilterProvider.notifier).saveSpaceSelection(
            _openedScope,
            primaryCurrency,
            primaryOnly ? [primaryCurrency] : currencies,
          );
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context, primaryCurrency);
      }
    } catch (_) {
      if (mounted) AppToast.error(context, context.l10n.preferenceUpdateFailed);
    } finally {
      if (mounted) setState(() => _isSavingSpaceSelection = false);
    }
  }

  Future<void> _enforcePrimaryCurrencyOnlyForFreePlan(
    String primaryCurrency,
    Set<String> selectedCurrencySet,
  ) async {
    if (_hasEnforcedFreeCurrencySelection || selectedCurrencySet.length <= 1) {
      return;
    }

    final normalizedPrimary = primaryCurrency.trim().toUpperCase();
    if (normalizedPrimary.isEmpty) return;

    _hasEnforcedFreeCurrencySelection = true;
    final primaryOnly = <String>[normalizedPrimary];
    setState(() {
      _primaryCurrency = normalizedPrimary;
      _selectedCurrencies = primaryOnly;
    });

    final container = ProviderScope.containerOf(context, listen: false);
    await _applyLocalCurrencySelection(
      container,
      primaryCurrency: normalizedPrimary,
      selectedCurrencies: primaryOnly,
      isPicked: ref
          .read(homeFilterProvider.notifier)
          .accountDefaults
          .hasExplicitCurrency,
    );
  }

  @override
  Widget build(BuildContext context) {
    final spaceChanged = widget.filterActiveSpace &&
        ref.watch(activeCurrencyFilterSpaceProvider)?.scope != _openedScope;
    final subscriptionAsync = ref.watch(subscriptionNotifierProvider);
    final subscription = subscriptionAsync.valueOrNull;
    final isSubscriptionResolved = subscriptionAsync.hasValue;
    final canUsePremiumCurrencyFeatures =
        !isSubscriptionResolved || hasPremiumFeatureAccess(subscription);
    final colorScheme = Theme.of(context).colorScheme;
    final summariesAsync = ref.watch(dashboardCurrencySummariesProvider);
    final summaries = summariesAsync.valueOrNull ?? const <CurrencySummary>[];
    final filterState = ref.watch(homeFilterProvider);
    final currencyCountsAsync =
        ref.watch(dashboardCurrencyTransactionCountsProvider);
    final summaryCurrencyCounts =
        ref.watch(dashboardCurrencySummaryTransactionCountsProvider);
    final currencyCounts = currencyCountsAsync.valueOrNull ??
        (summaryCurrencyCounts.isNotEmpty
            ? summaryCurrencyCounts
            : const <String, int>{});

    final currencyOptions = getAvailableCurrencyOptions();

    // Create a map of existing summaries for quick lookup
    final summaryMap = {for (var s in summaries) s.currencyCode: s};

    // The server also saves currencies that are not offered for new entries.
    // One with entries, or already selected, can be chosen here too.
    final allCurrencies = {
      ...currencyOptions.keys,
      ...summaryMap.keys,
      ...currencyCounts.keys,
      ...?_selectedCurrencies,
      ...?filterState.normalizedSelectedCurrencies,
    }..remove('');
    int transactionCountFor(String code) =>
        currencyCounts[code] ?? summaryMap[code]?.transactionCount ?? 0;

    final allCurrencySummaries = allCurrencies.map((code) {
      return summaryMap[code] ??
          CurrencySummary(
            currencyCode: code,
            totalExpenses: 0,
            totalIncome: 0,
            totalBudget: 0,
            transactionCount: 0,
          );
    }).toList();

    // Separate currencies into active (with transactions) and inactive
    final activeCurrencies = allCurrencySummaries.where((s) {
      return transactionCountFor(s.currencyCode) > 0;
    }).toList();

    final inactiveCurrencies = allCurrencySummaries.where((s) {
      return transactionCountFor(s.currencyCode) == 0;
    }).toList()
      ..sort((a, b) => a.currencyCode.compareTo(b.currencyCode));

    final fallbackPrimary = ref.watch(selectedHomeCurrencyCodeProvider);
    final defaultPrimary = widget.preselectPrimary
        ? (filterState.selectedCurrency ?? fallbackPrimary)
        : null;
    final primaryCurrency =
        (_primaryCurrency ?? defaultPrimary ?? '').trim().toUpperCase();
    Set<String> currentSelection(String primary) =>
        _normalizeCurrencySelection([
          primary,
          if (!widget.filterActiveSpace || canUsePremiumCurrencyFeatures)
            ...?(_selectedCurrencies ??
                filterState.normalizedSelectedCurrencies),
        ]).toSet();
    final selectedCurrencySet = currentSelection(primaryCurrency);
    final canEditSelection = !_isSavingSpaceSelection && !spaceChanged;

    Future<void> toggleCurrency(String code,
        {bool fromCheckbox = false}) async {
      final primary = _primaryCurrency ?? primaryCurrency;
      final included = currentSelection(primary);
      if (primary.isEmpty) {
        HapticFeedback.selectionClick();
        _updateDraft(code, included);
        return;
      }

      if (included.remove(code)) {
        if (included.isEmpty) return;
        final nextPrimary = code == primary
            ? included.reduce((best, candidate) =>
                transactionCountFor(candidate) > transactionCountFor(best)
                    ? candidate
                    : best)
            : primary;
        HapticFeedback.selectionClick();
        _updateDraft(nextPrimary, included);
        return;
      }

      if (!fromCheckbox && !canUsePremiumCurrencyFeatures) {
        HapticFeedback.selectionClick();
        _updateDraft(code, [code]);
        return;
      }

      if (!widget.isOnboardingFlow) {
        final hasAccess = await PlusLockedSheet.ensureAccess(
          context,
          ref,
          feature: PlusFeature.multipleCurrencies,
        );
        if (!hasAccess || !mounted || _isSavingSpaceSelection) return;
        if (ModalRoute.of(this.context)?.isCurrent != true ||
            (widget.filterActiveSpace &&
                ref.read(activeCurrencyFilterSpaceProvider)?.scope !=
                    _openedScope)) {
          return;
        }
      }

      final latestPrimary = _primaryCurrency ?? primaryCurrency;
      final latestIncluded = currentSelection(latestPrimary);
      if (latestIncluded.add(code)) {
        HapticFeedback.selectionClick();
        _updateDraft(latestPrimary, latestIncluded);
      }
    }

    Widget currencyRow(CurrencySummary summary) {
      final code = summary.currencyCode;
      final isIncluded = selectedCurrencySet.contains(code);
      final isPrimary = primaryCurrency == code;
      final isLastCurrency = isPrimary && selectedCurrencySet.length == 1;
      final canToggle = canEditSelection && !isLastCurrency;
      return Padding(
        key: Key(code),
        padding: const EdgeInsets.only(bottom: 12),
        child: _CurrencyCard(
          summary: summary,
          transactionCount: transactionCountFor(code),
          isIncluded: isIncluded,
          isPrimary: isPrimary,
          isLastCurrency: isLastCurrency,
          onTap: canToggle ? () => toggleCurrency(code) : null,
          onCheckboxTap:
              canToggle ? () => toggleCurrency(code, fromCheckbox: true) : null,
          onPrimaryTap: canEditSelection && !isPrimary
              ? () {
                  HapticFeedback.selectionClick();
                  _updateDraft(code,
                      currentSelection(_primaryCurrency ?? primaryCurrency));
                }
              : null,
        ),
      );
    }

    if (!widget.filterActiveSpace &&
        isSubscriptionResolved &&
        !canUsePremiumCurrencyFeatures &&
        selectedCurrencySet.length > 1) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _enforcePrimaryCurrencyOnlyForFreePlan(
          primaryCurrency,
          selectedCurrencySet,
        );
      });
    } else if (canUsePremiumCurrencyFeatures) {
      _hasEnforcedFreeCurrencySelection = false;
    }

    // Initialize stable list on first load
    if (_stableCurrencyCodes == null && allCurrencySummaries.isNotEmpty) {
      _initializeStableCurrencyList(
        _applyCustomOrder(activeCurrencies),
        _applyCustomOrder(inactiveCurrencies),
        primaryCurrency,
      );
    }

    // Map stable codes back to summaries (preserving the stable order). A
    // currency the order does not know yet comes last.
    final stableSummaries =
        {...?_stableCurrencyCodes, ...allCurrencies}.map((code) {
      return allCurrencySummaries.firstWhere(
        (s) => s.currencyCode == code,
        orElse: () => CurrencySummary(
          currencyCode: code,
          totalExpenses: 0,
          totalIncome: 0,
          totalBudget: 0,
          transactionCount: 0,
        ),
      );
    }).toList();

    // Apply search filter (by currency code or symbol)
    final query = _searchQuery.trim().toLowerCase();
    List<CurrencySummary> visibleCurrencies;
    if (query.isNotEmpty) {
      // When searching, bypass the "show all" toggle and search across all summaries
      visibleCurrencies = allCurrencySummaries.where((s) {
        final code = s.currencyCode.toLowerCase();
        final symbol = (currencyOptions[s.currencyCode] ?? '').toLowerCase();
        return code.contains(query) || symbol.contains(query);
      }).toList();
      // Sort search results by primary and selected (optional, but good for UX)
      visibleCurrencies.sort((left, right) {
        int rank(CurrencySummary summary) {
          if (summary.currencyCode == primaryCurrency) return 0;
          if (selectedCurrencySet.contains(summary.currencyCode)) return 1;
          return 2;
        }

        return rank(left).compareTo(rank(right));
      });
    } else {
      // Respect the "show all currencies" toggle using the stable list
      if (_showAllCurrencies) {
        visibleCurrencies = stableSummaries;
      } else {
        visibleCurrencies = stableSummaries.where((s) {
          final txCount = transactionCountFor(s.currencyCode);
          // Always show primary or included currencies even if inactive
          return txCount > 0 ||
              s.currencyCode == primaryCurrency ||
              selectedCurrencySet.contains(s.currencyCode);
        }).toList();
      }
    }

    return Scaffold(
      backgroundColor: colorScheme.appBackground,
      appBar: AppBar(
        backgroundColor: colorScheme.card,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          tooltip: context.l10n.close,
          icon: Icon(Icons.close, color: colorScheme.foreground),
          onPressed: () => Navigator.pop(context, null),
        ),
        title: Text(
          context.l10n.selectCurrency,
          style: TextStyle(
            color: colorScheme.foreground,
            fontSize: 17,
            fontWeight: FontWeight.w600,
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: TextButton(
              onPressed: !canEditSelection
                  ? null
                  : () => _saveSelection(
                        primaryCurrency: primaryCurrency,
                        selectedCurrencies: selectedCurrencySet.toList(
                          growable: false,
                        ),
                      ),
              child: Text(
                context.l10n.save,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: _searchController,
                    onChanged: (value) {
                      setState(() {
                        _searchQuery = value;
                      });
                    },
                    decoration: InputDecoration(
                      prefixIcon: Icon(
                        Icons.search,
                        size: 20,
                        color: colorScheme.mutedForeground,
                      ),
                      suffixIcon: _searchQuery.isNotEmpty
                          ? IconButton(
                              tooltip: context.l10n.browseClearSearch,
                              icon: Icon(
                                Icons.clear,
                                size: 18,
                                color: colorScheme.mutedForeground,
                              ),
                              onPressed: () {
                                _searchController.clear();
                                setState(() {
                                  _searchQuery = '';
                                });
                              },
                            )
                          : null,
                      hintText: context.l10n.search,
                      filled: true,
                      fillColor: colorScheme.muted.withValues(alpha: 0.5),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide.none,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide.none,
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(
                          color: colorScheme.primary.withValues(alpha: 0.5),
                          width: 1,
                        ),
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  if (!widget.isOnboardingFlow)
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        onPressed: () async {
                          final hasAccess = await PlusLockedSheet.ensureAccess(
                            context,
                            ref,
                            feature: PlusFeature.currencyConverter,
                          );
                          if (!hasAccess || !context.mounted) return;
                          context.push('/currency-rates');
                        },
                        icon: const Icon(
                          Icons.currency_exchange_rounded,
                          size: 16,
                        ),
                        label: Text(context.l10n.converter),
                        style: TextButton.styleFrom(
                          foregroundColor: colorScheme.primary,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          minimumSize: Size.zero,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: visibleCurrencies.isEmpty && query.isNotEmpty
                  ? _buildEmptySearchState(context, colorScheme, query)
                  : ReorderableListView(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                      onReorderStart: (index) {
                        HapticFeedback.mediumImpact();
                      },
                      onReorder: (oldIndex, newIndex) {
                        HapticFeedback.lightImpact();

                        if (newIndex > oldIndex) {
                          newIndex -= 1;
                        }

                        // Reorder the current visible list
                        final reorderedList =
                            List<CurrencySummary>.from(visibleCurrencies);
                        final item = reorderedList.removeAt(oldIndex);
                        reorderedList.insert(newIndex, item);

                        // Update the stable list with the new position of this item
                        if (_stableCurrencyCodes != null) {
                          final newStableOrder =
                              List<String>.from(_stableCurrencyCodes!);
                          final code = item.currencyCode;
                          newStableOrder.remove(code);

                          // Find where to insert in the stable list relative to its neighbors in visible list
                          // If it's the first in visible, put it at index 0 of stable or after other filtered out items
                          // For simplicity, we can just rebuild the stable order by taking all codes in the reordered visible list
                          // and keeping the rest (filtered out) at the end.

                          final visibleCodes =
                              reorderedList.map((s) => s.currencyCode).toSet();
                          final updatedStableOrder = [
                            ...reorderedList.map((s) => s.currencyCode),
                            ..._stableCurrencyCodes!
                                .where((c) => !visibleCodes.contains(c)),
                          ];

                          _saveCustomOrder(updatedStableOrder);
                        }
                      },
                      children: [
                        // Individual currency cards
                        ...visibleCurrencies.map(currencyRow),

                        // Show all currencies toggle button
                        if (inactiveCurrencies.isNotEmpty && query.isEmpty)
                          GestureDetector(
                            key: const Key('show_all_toggle'),
                            onTap: () {
                              HapticFeedback.selectionClick();
                              setState(() {
                                _showAllCurrencies = !_showAllCurrencies;
                              });
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              child: Center(
                                child: Text(
                                  _showAllCurrencies
                                      ? context.l10n.showLessCurrencies
                                      : context.l10n.showAllCurrencies(
                                          inactiveCurrencies.length),
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w500,
                                    color: colorScheme.primary,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptySearchState(
      BuildContext context, ColorScheme colorScheme, String searchQuery) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 48),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.search_off_outlined,
            size: 48,
            color: colorScheme.mutedForeground.withValues(alpha: 0.5),
          ),
          const SizedBox(height: 16),
          Text(
            context.l10n.currencyNotFound,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w600,
              color: colorScheme.foreground,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          Text(
            context.l10n.currencyNotFoundDescription,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w400,
              color: colorScheme.mutedForeground,
              height: 1.4,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _ContactButton(
                label: context.l10n.email,
                icon: Icons.email_outlined,
                onTap: () {
                  // Launch email with predefined subject and body
                  final subject =
                      Uri.encodeComponent('Request: Add my local currency');
                  final body = Uri.encodeComponent(
                      "Hi Moneko team,\n\nI'd love to use Moneko with my local currency. Could you please add support for $searchQuery?\n\nThanks!");
                  final uri = Uri.parse(
                      'mailto:hello@moneko.io?subject=$subject&body=$body');
                  launchUrl(uri);
                },
                colorScheme: colorScheme,
              ),
              const SizedBox(width: 12),
              _ContactButton(
                label: 'Discord',
                icon: Icons.chat_bubble_outline,
                onTap: () {
                  // Launch Discord invite link
                  final uri = Uri.parse(Links.discordSupport);
                  launchUrl(uri, mode: LaunchMode.externalApplication);
                },
                colorScheme: colorScheme,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Currency icon widget with flag image and fallback
class _CurrencyIcon extends StatelessWidget {
  final String currencyCode;
  final String currencySymbol;
  final ColorScheme colorScheme;

  const _CurrencyIcon({
    required this.currencyCode,
    required this.currencySymbol,
    required this.colorScheme,
  });

  @override
  Widget build(BuildContext context) {
    final flagPath = getCurrencyFlagPath(currencyCode);

    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: colorScheme.outline.withValues(alpha: 0.1),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 4,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: ClipOval(
        child: flagPath != null
            ? Image.asset(
                flagPath,
                fit: BoxFit.cover,
                errorBuilder: (context, error, stackTrace) =>
                    _buildSymbolFallback(),
              )
            : _buildSymbolFallback(),
      ),
    );
  }

  Widget _buildSymbolFallback() {
    return Container(
      color: colorScheme.muted,
      child: Center(
        child: Text(
          currencySymbol,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.bold,
            color: colorScheme.primary,
          ),
        ),
      ),
    );
  }
}

/// Individual currency card widget
class _CurrencyCard extends StatelessWidget {
  final CurrencySummary summary;
  final int transactionCount;
  final bool isIncluded;
  final bool isPrimary;
  final bool isLastCurrency;
  final VoidCallback? onTap;
  final VoidCallback? onPrimaryTap;
  final VoidCallback? onCheckboxTap;

  const _CurrencyCard({
    required this.summary,
    required this.transactionCount,
    required this.isIncluded,
    required this.isPrimary,
    required this.isLastCurrency,
    required this.onTap,
    required this.onPrimaryTap,
    this.onCheckboxTap,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final currencySymbol = resolveCurrencySymbol(summary.currencyCode);
    final checkbox = Semantics(
      label: summary.currencyCode,
      checked: isIncluded,
      enabled: onCheckboxTap != null,
      child: GestureDetector(
        onTap: onCheckboxTap,
        behavior: HitTestBehavior.opaque,
        child: Padding(
          padding: const EdgeInsets.only(right: 12, top: 8, bottom: 8),
          child: Icon(
            isIncluded
                ? Icons.check_box_rounded
                : Icons.check_box_outline_blank_rounded,
            size: 24,
            color: isIncluded && onCheckboxTap != null
                ? colorScheme.success
                : colorScheme.mutedForeground.withValues(
                    alpha: isIncluded ? 1 : 0.4,
                  ),
          ),
        ),
      ),
    );

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
          decoration: BoxDecoration(
            color: isPrimary
                ? colorScheme.primary.withValues(alpha: 0.04)
                : colorScheme.card,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isPrimary
                  ? colorScheme.primary.withValues(alpha: 0.3)
                  : colorScheme.surfaceBorder.withValues(alpha: 0.12),
              width: isPrimary ? 1.5 : 1,
            ),
            boxShadow: isPrimary
                ? [
                    BoxShadow(
                      color: colorScheme.primary.withValues(alpha: 0.05),
                      blurRadius: 8,
                      offset: const Offset(0, 4),
                    )
                  ]
                : null,
          ),
          child: Row(
            children: [
              if (isLastCurrency)
                Tooltip(
                  message: context.l10n.atLeastOneCurrencyVisible,
                  triggerMode: TooltipTriggerMode.tap,
                  child: checkbox,
                )
              else
                checkbox,

              // 2. Currency Icon
              _CurrencyIcon(
                currencyCode: summary.currencyCode,
                currencySymbol: currencySymbol,
                colorScheme: colorScheme,
              ),
              const SizedBox(width: 14),

              // 3. Body: Currency Code & Transaction Count
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      summary.currencyCode,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: colorScheme.foreground,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '$transactionCount ${transactionCount != 1 ? context.l10n.txns : context.l10n.txn}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: colorScheme.mutedForeground,
                      ),
                    ),
                  ],
                ),
              ),

              // 4. Primary Selection on the right
              if (isIncluded)
                _PrimaryPill(
                  isPrimary: isPrimary,
                  onTap: onPrimaryTap,
                  colorScheme: colorScheme,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A pill-shaped toggle for setting the primary currency with an external tooltip
class _PrimaryPill extends StatelessWidget {
  final bool isPrimary;
  final VoidCallback? onTap;
  final ColorScheme colorScheme;

  const _PrimaryPill({
    required this.isPrimary,
    required this.onTap,
    required this.colorScheme,
  });

  @override
  Widget build(BuildContext context) {
    final tooltipMessage = context.l10n.baseCurrencyTooltip;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: isPrimary ? colorScheme.primary : Colors.transparent,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: isPrimary
                    ? colorScheme.primary
                    : colorScheme.primary.withValues(alpha: 0.4),
                width: 1,
              ),
            ),
            child: Text(
              isPrimary ? context.l10n.base : context.l10n.makeBase,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: isPrimary ? Colors.white : colorScheme.primary,
                letterSpacing: 0.2,
              ),
            ),
          ),
        ),
        if (isPrimary) ...[
          const SizedBox(width: 8),
          Tooltip(
            message: tooltipMessage,
            triggerMode: TooltipTriggerMode.tap,
            preferBelow: false,
            margin: const EdgeInsets.symmetric(horizontal: 24),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colorScheme.foreground.withValues(alpha: 0.9),
              borderRadius: BorderRadius.circular(8),
            ),
            textStyle: TextStyle(
              color: colorScheme.appBackground,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
            child: Icon(
              Icons.info_outline_rounded,
              size: 18,
              color: colorScheme.mutedForeground.withValues(alpha: 0.5),
            ),
          ),
        ],
      ],
    );
  }
}

/// Contact button widget for empty state
class _ContactButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final ColorScheme colorScheme;

  const _ContactButton({
    required this.label,
    required this.icon,
    required this.onTap,
    required this.colorScheme,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: colorScheme.surface.withValues(alpha: 0.0),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: colorScheme.card,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: colorScheme.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 18,
                color: colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: colorScheme.foreground,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
