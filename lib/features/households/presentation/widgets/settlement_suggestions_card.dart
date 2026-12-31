import 'package:flutter/material.dart';
import 'package:moneko/shared/widgets/async_data_skeleton.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/utils/currency_rate_provider.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/domain/entities/settlement_v2.dart';
import 'package:moneko/features/households/domain/utils/settlement_net_calculator.dart';
import 'package:moneko/features/households/presentation/pages/settlement_history_page.dart';
import 'package:moneko/features/households/presentation/providers/former_space_balances_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/widgets/settle_up_sheet.dart';
import 'package:moneko/features/utils/currency.dart';
import 'package:moneko/features/utils/currency_flags.dart';
import 'package:moneko/features/home/presentation/widgets/animated_amount_text.dart';
import '../../../../../core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/theme/moneko_text_scaling.dart';
import 'package:skeletonizer/skeletonizer.dart';

/// Settlement suggestions card with toggle for express netting mode
class SettlementSuggestionsCard extends ConsumerStatefulWidget {
  final String householdId;
  final String? currency;
  final List<String>? selectedCurrencies;
  final List<HouseholdMember>? members;
  final String? currentUserId;

  const SettlementSuggestionsCard({
    super.key,
    required this.householdId,
    this.currency,
    this.selectedCurrencies,
    this.members,
    this.currentUserId,
  });

  @override
  ConsumerState<SettlementSuggestionsCard> createState() =>
      _SettlementSuggestionsCardState();
}

class _SettlementSuggestionsCardState
    extends ConsumerState<SettlementSuggestionsCard> {
  List<SettlementPaymentRecord>? _retainedDurablePendingPayments;

  /// Last complete per-currency balances (authoritative pairwise RPC plus any
  /// unconfirmed pending payments). Kept visible while an input refreshes so
  /// a retiring pending payment can never flash the pre-payment debt.
  final Map<String, List<SettlementPairwiseBalance>> _retainedBalances = {};

  @override
  void didUpdateWidget(covariant SettlementSuggestionsCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.householdId != widget.householdId ||
        oldWidget.currency != widget.currency ||
        oldWidget.currentUserId != widget.currentUserId ||
        !_sameCurrencies(
          oldWidget.selectedCurrencies,
          widget.selectedCurrencies,
        )) {
      _retainedDurablePendingPayments = null;
      _retainedBalances.clear();
    }
  }

  bool _sameCurrencies(List<String>? left, List<String>? right) {
    final normalizedLeft = normalizeSettlementCurrencies(left).toSet();
    final normalizedRight = normalizeSettlementCurrencies(right).toSet();
    return normalizedLeft.length == normalizedRight.length &&
        normalizedLeft.containsAll(normalizedRight);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isLargeText = MonekoTextScale.isAtLeast(context, 1.5);
    final currentUserId = widget.currentUserId;
    final selectedCurrency = (widget.currency ??
            ref.watch(selectedHomeCurrencyCodeProvider) ??
            'USD')
        .trim()
        .toUpperCase();
    final selectedCurrencyFilters = normalizeSettlementCurrencies(
      widget.selectedCurrencies ??
          ref.watch(
            homeFilterProvider.select(
              (state) => state.normalizedSelectedCurrencies,
            ),
          ),
    );
    final hasMultiCurrencySelection = selectedCurrencyFilters.length > 1;
    final rateTable = ref.watch(currencyRateTableProvider).valueOrNull ??
        const CurrencyRateTable(
          baseCurrency: 'USD',
          rates: CurrencyRates.rates,
          isStale: true,
        );

    if (currentUserId == null || currentUserId.isEmpty) {
      return const SizedBox.shrink();
    }
    if (!isBackendHouseholdId(widget.householdId)) {
      return const SizedBox.shrink();
    }

    final optimisticPayments = ref.watch(
      optimisticSettlementPaymentsProvider.select(
        (state) =>
            state[widget.householdId] ?? const <SettlementPaymentRecord>[],
      ),
    );
    final durablePendingPaymentsAsync = ref.watch(
      pendingHouseholdSettlementPaymentsProvider(widget.householdId),
    );
    final resolvedDurablePendingPayments =
        durablePendingPaymentsAsync.valueOrNull;
    if (resolvedDurablePendingPayments != null) {
      _retainedDurablePendingPayments = resolvedDurablePendingPayments;
    }
    final durablePendingPayments =
        resolvedDurablePendingPayments ?? _retainedDurablePendingPayments;

    // Every amount on this card comes from the same authoritative pairwise
    // provider the settle-up sheet reads (`_recomputeFromSplits`). One
    // instance per visible currency keeps the two surfaces identical and
    // avoids re-deriving nets from the persisted split cache, which can lag
    // the server by a full refresh cycle after an expense mutation.
    final currencies = hasMultiCurrencySelection
        ? selectedCurrencyFilters
        : <String>[selectedCurrency];
    PairwiseSettlementBalancesParams paramsFor(String currency) =>
        PairwiseSettlementBalancesParams(
          householdId: widget.householdId,
          currency: currency,
        );
    final pairwiseByCurrency =
        <String, AsyncValue<List<SettlementPairwiseBalance>>>{
      for (final currency in currencies)
        currency: ref.watch(
          householdPairwiseSettlementBalancesV2Provider(paramsFor(currency)),
        ),
    };

    // Pending settlement payments are overlaid on the RPC result only until
    // the confirmed ledger carries the same identity; otherwise a durable
    // acknowledgement that outlives its server event would count twice.
    final pendingPayments = mergeSettlementPayments(
      confirmed: const <SettlementPaymentRecord>[],
      pending: [...?durablePendingPayments, ...optimisticPayments],
    );
    final confirmedPaymentsAsync = pendingPayments.isEmpty
        ? null
        : ref.watch(householdSettlementPaymentsProvider(widget.householdId));

    if (durablePendingPayments == null) {
      if (durablePendingPaymentsAsync.hasError) {
        return _buildErrorCard(context, colorScheme,
            onRetry: () => ref.invalidate(
                pendingHouseholdSettlementPaymentsProvider(
                    widget.householdId)));
      }
      return _buildLoadingCard(context, colorScheme);
    }

    void invalidateBalances() {
      for (final currency in currencies) {
        ref.invalidate(
          householdPairwiseSettlementBalancesV2Provider(paramsFor(currency)),
        );
      }
      if (confirmedPaymentsAsync != null) {
        ref.invalidate(householdSettlementPaymentsProvider(widget.householdId));
      }
    }

    final balancesByCurrency = <String, List<SettlementPairwiseBalance>>{};
    for (final currency in currencies) {
      final resolved = _resolveBalances(
        currency: currency,
        pairwiseAsync: pairwiseByCurrency[currency]!,
        pendingPayments: pendingPayments,
        confirmedPaymentsAsync: confirmedPaymentsAsync,
        currentUserId: currentUserId,
      );
      if (resolved == null) {
        // Fail closed: never render a partial or stale amount. A cached value
        // remains visible during refresh via the retained balances above.
        final hasError = pairwiseByCurrency[currency]!.hasError ||
            (confirmedPaymentsAsync?.hasError ?? false);
        return hasError
            ? _buildErrorCard(context, colorScheme, onRetry: invalidateBalances)
            : _buildLoadingCard(context, colorScheme);
      }
      balancesByCurrency[currency] = resolved;
    }

    // Who left keeps what is still open, and is no longer among the members.
    // Only their name waits until it is read, never the amounts.
    final formerMemberNames = <String, String>{};
    final unreadNames = <String>{};
    if (widget.members case final members?) {
      final memberIds = {for (final member in members) member.userId};
      for (final balance in balancesByCurrency.values.expand((list) => list)) {
        final userId = balance.otherUserId;
        if (balance.netCents == 0 || memberIds.contains(userId)) continue;
        final name = ref.watch(formerMemberNameProvider(userId));
        if (name.isLoading && !name.hasValue && !name.hasError) {
          unreadNames.add(userId);
        }
        formerMemberNames[userId] =
            name.valueOrNull ?? context.l10n.formerSpaceBalanceUnknownPerson;
      }
    }

    return Builder(
      builder: (context) {
        String nameFor(String userId) {
          if (formerMemberNames[userId] case final name?) return name;
          final fromMembers = widget.members?.firstWhere(
            (m) => m.userId == userId,
            orElse: () => HouseholdMember(
              id: '',
              householdId: '',
              userId: userId,
              role: HouseholdRole.member,
              joinedAt: DateTime.now(),
              createdAt: DateTime.now(),
              updatedAt: DateTime.now(),
              userEmail: null,
              userName: null,
            ),
          );
          if (fromMembers?.userName != null &&
              fromMembers!.userName!.isNotEmpty) {
            return fromMembers.userName!;
          }
          return fromMembers?.userEmail ?? context.l10n.member;
        }

        final mySuggestions = _buildSuggestionsFromBalances(
          balancesByCurrency,
          currentUserId,
          nameFor,
          displayCurrency: selectedCurrency,
          rates: rateTable,
        );

        // 4. Calculate Stats for Current User
        // Null: an exchange rate is missing, so there is no total to show.
        int? totalFor(bool Function(_Suggestion) include) {
          var total = 0;
          for (final s in mySuggestions.where(include)) {
            final cents = s.displayAmountCents;
            if (cents == null) return null;
            total += cents;
          }
          return total;
        }

        final youOweTotal = totalFor((s) => s.fromUserId == currentUserId);
        final owedToYouTotal = totalFor((s) => s.toUserId == currentUserId);

        final isAllSettled = mySuggestions.isEmpty;

        Widget buildSuggestionRow(int index) {
          final suggestion = mySuggestions[index];
          final isPayer = suggestion.fromUserId == currentUserId;
          return _SuggestionRow(
            suggestion: suggestion,
            isPayer: isPayer,
            isNameLoading: unreadNames.contains(
                isPayer ? suggestion.toUserId : suggestion.fromUserId),
            scheme: colorScheme,
            showCurrencyFlag: hasMultiCurrencySelection,
            isLargeText: isLargeText,
            onTap: () => _openSettleUpSheet(
              context,
              householdId: widget.householdId,
              isExpress: true,
              amountHintCents: suggestion.amountCents,
              targetUserId:
                  isPayer ? suggestion.toUserId : suggestion.fromUserId,
              currency: suggestion.currency,
            ),
          );
        }

        return Material(
          color: colorScheme.surface.withValues(alpha: 0.0),
          child: InkWell(
            borderRadius: BorderRadius.circular(24),
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => SettlementHistoryPage(
                    householdId: widget.householdId,
                  ),
                ),
              );
            },
            child: Container(
              margin: const EdgeInsets.symmetric(vertical: 12),
              decoration: BoxDecoration(
                color: colorScheme.homeCardSurface,
                borderRadius: BorderRadius.circular(24),
                boxShadow: [
                  BoxShadow(
                    color: colorScheme.homeCardShadow,
                    blurRadius: 20,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Header
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                    child: Flex(
                      direction: Axis.horizontal,
                      crossAxisAlignment: isLargeText
                          ? CrossAxisAlignment.start
                          : CrossAxisAlignment.center,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          context.l10n.settlement,
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.5,
                            color: colorScheme.foreground,
                          ),
                        ),
                        Row(
                          children: [
                            _HistoryButton(
                              onTap: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => SettlementHistoryPage(
                                      householdId: widget.householdId,
                                    ),
                                  ),
                                );
                              },
                              colorScheme: colorScheme,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                  if (isAllSettled)
                    _buildAllSettledState(context, colorScheme)
                  else ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: isLargeText
                          ? LayoutBuilder(
                              builder: (context, constraints) {
                                final cardWidth =
                                    (constraints.maxWidth - 12) / 2;
                                return Wrap(
                                  spacing: 12,
                                  runSpacing: 8,
                                  children: [
                                    SizedBox(
                                      width: cardWidth,
                                      child: _StatCard(
                                        label: context.l10n.youOwe,
                                        amountCents: youOweTotal,
                                        color: colorScheme.destructive,
                                        currency: selectedCurrency,
                                        onTap: youOweTotal != null &&
                                                youOweTotal > 0 &&
                                                !hasMultiCurrencySelection
                                            ? () => _openSettleUpSheet(
                                                  context,
                                                  householdId:
                                                      widget.householdId,
                                                  isExpress: true,
                                                  amountHintCents: youOweTotal,
                                                  targetUserId: null,
                                                  currency: selectedCurrency,
                                                )
                                            : null,
                                      ),
                                    ),
                                    SizedBox(
                                      width: cardWidth,
                                      child: _StatCard(
                                        label: context.l10n.youAreOwed,
                                        amountCents: owedToYouTotal,
                                        color: colorScheme.success,
                                        currency: selectedCurrency,
                                        onTap: null,
                                      ),
                                    ),
                                  ],
                                );
                              },
                            )
                          : Flex(
                              direction: Axis.horizontal,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Flexible(
                                  fit: FlexFit.loose,
                                  child: _StatCard(
                                    label: context.l10n.youOwe,
                                    amountCents: youOweTotal,
                                    color: colorScheme.destructive,
                                    currency: selectedCurrency,
                                    onTap: youOweTotal != null &&
                                            youOweTotal > 0 &&
                                            !hasMultiCurrencySelection
                                        ? () => _openSettleUpSheet(
                                              context,
                                              householdId: widget.householdId,
                                              isExpress: true,
                                              amountHintCents: youOweTotal,
                                              targetUserId: null,
                                              currency: selectedCurrency,
                                            )
                                        : null,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Flexible(
                                  fit: FlexFit.loose,
                                  child: _StatCard(
                                    label: context.l10n.youAreOwed,
                                    amountCents: owedToYouTotal,
                                    color: colorScheme.success,
                                    currency: selectedCurrency,
                                    onTap: null,
                                  ),
                                ),
                              ],
                            ),
                    ),
                    if (mySuggestions.isNotEmpty) ...[
                      const SizedBox(height: 20),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                context.l10n.suggestedNetTransfers,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: colorScheme.mutedForeground,
                                  letterSpacing: 0.5,
                                ),
                                maxLines: isLargeText ? 2 : 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (isLargeText)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                          child: Column(
                            children: [
                              for (var index = 0;
                                  index < mySuggestions.length;
                                  index++) ...[
                                buildSuggestionRow(index),
                                if (index < mySuggestions.length - 1)
                                  const SizedBox(height: 12),
                              ],
                            ],
                          ),
                        )
                      else
                        ListView.separated(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                          itemCount: mySuggestions.length,
                          separatorBuilder: (context, index) =>
                              const SizedBox(height: 12),
                          itemBuilder: (context, index) =>
                              buildSuggestionRow(index),
                        ),
                    ] else
                      const SizedBox(height: 20),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildLoadingCard(BuildContext context, ColorScheme colorScheme) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        color: colorScheme.homeCardSurface,
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: colorScheme.homeCardShadow,
            blurRadius: 20,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      padding: const EdgeInsets.all(12),
      child: const AsyncDataSkeleton(
        rowCount: 2,
        shrinkWrap: true,
        padding: EdgeInsets.zero,
      ),
    );
  }

  Widget _buildErrorCard(
    BuildContext context,
    ColorScheme colorScheme, {
    required VoidCallback onRetry,
  }) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        color: colorScheme.homeCardSurface,
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: colorScheme.homeCardShadow,
            blurRadius: 20,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      padding: const EdgeInsets.all(24),
      child: Row(
        children: [
          Icon(Icons.error_outline_rounded, color: colorScheme.error),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              context.l10n.errorLoadingDashboard,
              style: TextStyle(color: colorScheme.foreground),
            ),
          ),
          IconButton(
            onPressed: onRetry,
            tooltip: context.l10n.errorLoadingDashboard,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
    );
  }

  Widget _buildAllSettledState(BuildContext context, ColorScheme colorScheme) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 32),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: colorScheme.primary.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.check_rounded,
                size: 40,
                color: colorScheme.primary,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              context.l10n.allSettledUp,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: colorScheme.foreground,
                letterSpacing: -0.5,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              context.l10n.noPendingSettlements,
              style: TextStyle(
                fontSize: 15,
                color: colorScheme.mutedForeground,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Resolves the balances to render for one currency, or `null` when no
  /// trustworthy value exists yet.
  ///
  /// While either the pairwise RPC or the confirmed ledger is refreshing, the
  /// previously rendered balances are kept so that a pending payment retiring
  /// at the same moment the RPC refreshes cannot expose an intermediate value.
  List<SettlementPairwiseBalance>? _resolveBalances({
    required String currency,
    required AsyncValue<List<SettlementPairwiseBalance>> pairwiseAsync,
    required List<SettlementPaymentRecord> pendingPayments,
    required AsyncValue<List<SettlementPaymentRecord>>? confirmedPaymentsAsync,
    required String currentUserId,
  }) {
    final retained = _retainedBalances[currency];
    final authoritative = pairwiseAsync.valueOrNull;
    if (authoritative == null) return retained;
    final isRefreshing =
        pairwiseAsync.isLoading || (confirmedPaymentsAsync?.isLoading ?? false);
    if (isRefreshing && retained != null) return retained;

    var overlay = const <SettlementPaymentRecord>[];
    if (pendingPayments.isNotEmpty) {
      final confirmed = confirmedPaymentsAsync?.valueOrNull;
      if (confirmed == null) return retained;
      overlay = unconfirmedSettlementPayments(
        pending: pendingPayments,
        confirmed: confirmed,
      );
    }
    final balances = applyPendingPaymentsToPairwiseBalances(
      balances: authoritative,
      pendingPayments: overlay,
      currentUserId: currentUserId,
      currency: currency,
    );
    _retainedBalances[currency] = balances;
    return balances;
  }

  List<_Suggestion> _buildSuggestionsFromBalances(
    Map<String, List<SettlementPairwiseBalance>> balancesByCurrency,
    String currentUserId,
    String Function(String) nameFor, {
    required String displayCurrency,
    required CurrencyRateTable rates,
  }) {
    int? displayAmount(int amountCents, String currency) {
      if (currency == displayCurrency) return amountCents;
      final converted =
          rates.tryConvert(amountCents / 100.0, currency, displayCurrency);
      return converted == null ? null : (converted * 100).round();
    }

    final out = <_Suggestion>[];
    for (final entry in balancesByCurrency.entries) {
      final currency = entry.key;
      for (final balance in entry.value) {
        if (balance.netCents > 0) {
          out.add(_Suggestion(
            fromUserId: currentUserId,
            toUserId: balance.otherUserId,
            fromName: nameFor(currentUserId),
            toName: nameFor(balance.otherUserId),
            amountCents: balance.netCents,
            displayAmountCents: displayAmount(balance.netCents, currency),
            currency: currency,
          ));
        } else if (balance.netCents < 0) {
          final amountCents = balance.netCents.abs();
          out.add(_Suggestion(
            fromUserId: balance.otherUserId,
            toUserId: currentUserId,
            fromName: nameFor(balance.otherUserId),
            toName: nameFor(currentUserId),
            amountCents: amountCents,
            displayAmountCents: displayAmount(amountCents, currency),
            currency: currency,
          ));
        }
      }
    }

    // Rows without a rate can't be compared, so they come last.
    out.sort((a, b) =>
        (b.displayAmountCents ?? -1).compareTo(a.displayAmountCents ?? -1));
    return out;
  }
}

List<String> normalizeSettlementCurrencies(List<String>? currencies) {
  final normalized = (currencies ?? const <String>[])
      .map((currency) => currency.trim().toUpperCase())
      .where((currency) => currency.isNotEmpty)
      .toSet()
      .toList()
    ..sort();
  return normalized;
}

class _Suggestion {
  final String fromUserId;
  final String toUserId;
  final String fromName;
  final String toName;
  final int amountCents;

  /// In the display currency; null without an exchange rate.
  final int? displayAmountCents;
  final String currency;
  _Suggestion({
    required this.fromUserId,
    required this.toUserId,
    required this.fromName,
    required this.toName,
    required this.amountCents,
    required this.displayAmountCents,
    required this.currency,
  });
}

class _HistoryButton extends StatelessWidget {
  final VoidCallback onTap;
  final ColorScheme colorScheme;

  const _HistoryButton({
    required this.onTap,
    required this.colorScheme,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Icon(
          Icons.history_rounded,
          size: 18,
          color: colorScheme.mutedForeground,
        ),
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  final String label;

  /// Null when the total can't be calculated.
  final int? amountCents;
  final Color color;
  final String? currency;
  final VoidCallback? onTap;

  const _StatCard({
    required this.label,
    required this.amountCents,
    required this.color,
    this.onTap,
    this.currency,
  });

  @override
  Widget build(BuildContext context) {
    final isZero = amountCents == 0;
    final cents = amountCents;
    final labelColor = isZero
        ? Theme.of(context).colorScheme.mutedForeground
        : color.withValues(alpha: 0.8);
    final valueColor =
        isZero ? Theme.of(context).colorScheme.mutedForeground : color;

    final content = Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: labelColor,
            ),
          ),
          const SizedBox(height: 2),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            layoutBuilder: (current, previous) => Stack(
              alignment: AlignmentDirectional.topStart,
              children: [...previous, if (current != null) current],
            ),
            child: cents == null
                ? Text(
                    context.l10n.failedToLoad,
                    key: const ValueKey('unavailable'),
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: Theme.of(context).colorScheme.mutedForeground,
                    ),
                  )
                : AnimatedAmountText(
                    key: const ValueKey('amount'),
                    value: cents / 100.0,
                    symbol: currency != null && currency!.isNotEmpty
                        ? resolveCurrencySymbol(currency)
                        : '',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: valueColor,
                      letterSpacing: -1,
                    ),
                  ),
          ),
        ],
      ),
    );

    if (onTap != null && !isZero) {
      return GestureDetector(
        onTap: () {
          HapticFeedback.lightImpact();
          onTap!();
        },
        child: content,
      );
    }
    return content;
  }
}

class _SuggestionRow extends StatelessWidget {
  final _Suggestion suggestion;
  final bool isPayer;
  final bool isNameLoading;
  final ColorScheme scheme;
  final bool showCurrencyFlag;
  final bool isLargeText;
  final VoidCallback onTap;

  const _SuggestionRow({
    required this.suggestion,
    required this.isPayer,
    required this.isNameLoading,
    required this.scheme,
    required this.showCurrencyFlag,
    required this.isLargeText,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final otherName = isPayer ? suggestion.toName : suggestion.fromName;
    final rowCurrency = suggestion.currency.trim().toUpperCase().isEmpty
        ? 'USD'
        : suggestion.currency.trim().toUpperCase();
    final amountValue = suggestion.amountCents / 100.0;
    final symbol = resolveCurrencySymbol(rowCurrency);
    final color = isPayer ? scheme.destructive : scheme.success;

    // Left text: "Alice owes you" or "You owe Bob"
    final label = isPayer
        ? '${context.l10n.youOweOthers} $otherName'
        : '$otherName ${context.l10n.owesYou}';

    return InkWell(
      onTap: isNameLoading
          ? null
          : () {
              HapticFeedback.lightImpact();
              onTap();
            },
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Flex(
          direction: Axis.horizontal,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (isLargeText)
              Flexible(
                fit: FlexFit.loose,
                child: Skeletonizer(
                  enabled: isNameLoading,
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: scheme.foreground,
                    ),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              )
            else
              Flexible(
                fit: FlexFit.tight,
                child: Skeletonizer(
                  enabled: isNameLoading,
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: scheme.foreground,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            SizedBox(
              width: isLargeText ? 0 : 8,
              height: isLargeText ? 6 : 0,
            ),
            if (isLargeText)
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnimatedAmountText(
                      value: amountValue,
                      symbol: symbol,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: color,
                      ),
                    ),
                    if (showCurrencyFlag) ...[
                      const SizedBox(width: 8),
                      _CurrencyFlagMark(
                        currencyCode: rowCurrency,
                        fallbackSymbol: symbol,
                        scheme: scheme,
                      ),
                    ],
                    const SizedBox(width: 4),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: scheme.mutedForeground,
                    ),
                  ],
                ),
              )
            else
              Flexible(
                fit: FlexFit.loose,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AnimatedAmountText(
                        value: amountValue,
                        symbol: symbol,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: color,
                        ),
                      ),
                      if (showCurrencyFlag) ...[
                        const SizedBox(width: 8),
                        _CurrencyFlagMark(
                          currencyCode: rowCurrency,
                          fallbackSymbol: symbol,
                          scheme: scheme,
                        ),
                      ],
                      const SizedBox(width: 4),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: scheme.mutedForeground,
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _CurrencyFlagMark extends StatelessWidget {
  final String currencyCode;
  final String fallbackSymbol;
  final ColorScheme scheme;

  const _CurrencyFlagMark({
    required this.currencyCode,
    required this.fallbackSymbol,
    required this.scheme,
  });

  @override
  Widget build(BuildContext context) {
    final flagPath = getCurrencyFlagPath(currencyCode);

    return Semantics(
      label: currencyCode,
      image: true,
      child: Container(
        width: 22,
        height: 22,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: scheme.outline.withValues(alpha: 0.12),
            width: 0.5,
          ),
        ),
        child: ClipOval(
          child: flagPath != null
              ? Image.asset(
                  flagPath,
                  fit: BoxFit.cover,
                  errorBuilder: (context, error, stackTrace) =>
                      _buildFallback(),
                )
              : _buildFallback(),
        ),
      ),
    );
  }

  Widget _buildFallback() {
    return Container(
      color: scheme.surfaceContainerHighest,
      alignment: Alignment.center,
      child: Text(
        fallbackSymbol,
        style: TextStyle(
          fontSize: 9,
          fontWeight: FontWeight.w700,
          color: scheme.mutedForeground,
        ),
      ),
    );
  }
}

Future<void> _openSettleUpSheet(
  BuildContext context, {
  required String householdId,
  required bool isExpress,
  int? amountHintCents,
  String? targetUserId,
  String? currency,
  bool settleTheyOweYou = false,
}) async {
  await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor:
        Theme.of(context).colorScheme.surface.withValues(alpha: 0.0),
    builder: (sheetContext) {
      final mediaQuery = MediaQuery.maybeOf(sheetContext);
      final bottomInset = mediaQuery?.viewInsets.bottom ?? 0.0;
      return Padding(
        padding: EdgeInsets.only(
          bottom: bottomInset,
        ),
        child: SettleUpSheet(
          householdId: householdId,
          specificMemberId: targetUserId,
          amount: amountHintCents != null ? (amountHintCents / 100.0) : null,
          isExpressNetting: isExpress,
          currency: currency,
          settleTheyOweYou: settleTheyOweYou,
        ),
      );
    },
  );
}
