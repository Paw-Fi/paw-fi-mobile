import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/resources/lib/supabase.dart';
import 'package:moneko/core/util/logger.dart';
import 'package:moneko/core/utils/financial_period.dart';
import 'package:moneko/features/home/presentation/constants/category_names.dart';
import 'package:moneko/features/home/presentation/state/state.dart';
import 'package:moneko/features/onboarding/domain/onboarding_account_sync_policy.dart';
import 'package:moneko/features/pockets/data/pocket_month_mutation_service.dart';
import 'package:moneko/features/pockets/presentation/constants/budget_templates.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';

enum StarterBudgetOutcome {
  /// The starter budget and Pockets were saved.
  created,

  /// The month already had Pockets in this currency, or a change to it still
  /// waits on this device; nothing was written.
  keptExisting,
}

/// The starter plan as one Pocket month snapshot.
class StarterPocketPlan {
  const StarterPocketPlan({
    required this.totalBudgetCents,
    required this.pockets,
    required this.customCategories,
  });

  final int totalBudgetCents;

  /// `save_pockets_month_v1` snapshot rows for the new Pockets.
  final List<Map<String, dynamic>> pockets;

  /// Linked categories that are not built in, as category rows without
  /// their owner.
  final List<Map<String, dynamic>> customCategories;
}

/// Builds the starter Pockets for one currency.
///
/// Amounts are whole cents that add up exactly to the total. Category links
/// must be category keys: the server and both apps match a link to an
/// expense by its exact key, so a localized recommender label is stored as
/// its built-in key in any language, and a label that is not built in stays
/// the user's own custom category. A category is linked to one Pocket only.
StarterPocketPlan buildStarterPocketPlan({
  required int totalBudgetCents,
  required String currency,
  required List<PocketTemplate> pockets,
}) {
  final amounts = rebalancePocketBudgetAmounts(
    currentAmountsCents: [
      for (final pocket in pockets) (totalBudgetCents * pocket.weight).round(),
    ],
    newTotalBudgetCents: totalBudgetCents,
  );
  final linked = <String>{};
  final customCategories = <Map<String, dynamic>>[];
  final rows = <Map<String, dynamic>>[];
  for (var index = 0; index < pockets.length; index++) {
    final template = pockets[index];
    final categories = <String>[];
    for (final label in template.suggestedCategories) {
      final builtin = resolveBuiltinCategoryKeyAcrossLocales(label);
      final key = builtin ?? label.trim().toLowerCase();
      if (key.isEmpty || !linked.add(key)) continue;
      categories.add(key);
      if (builtin == null) {
        customCategories.add({
          'name': key,
          'transaction_type': 'expense',
          'color_argb': template.color?.toARGB32(),
          'icon_key': _iconKeyForPocketIcon(template.iconName),
        });
      }
    }
    rows.add({
      'id': 'optimistic-onboarding-$index',
      'name': template.name.trim(),
      'budgetAmountCents': amounts[index],
      'currency': currency,
      'icon': template.iconName,
      'color': _hexColor(template),
      'logoUrl': null,
      'categories': categories,
    });
  }
  return StarterPocketPlan(
    totalBudgetCents: totalBudgetCents,
    pockets: rows,
    customCategories: customCategories,
  );
}

class OnboardingBudgetSyncService {
  /// Creates the starter budget and Pockets of [scopeParams]'s current month
  /// in [selectedCurrency] with one revisioned month save, so the plan is
  /// written completely or not at all.
  ///
  /// Onboarding never deletes or overwrites a plan: a month that already has
  /// Pockets in that currency (including Pockets continued from an earlier
  /// month) is kept, and a retry after a save whose answer was lost finds the
  /// saved Pockets and stops.
  static Future<StarterBudgetOutcome> createStarterBudget({
    required WidgetRef ref,
    required PocketsScopeParams scopeParams,
    required String userId,
    required String selectedCurrency,
    required double totalBudget,
    required List<PocketTemplate> pockets,
  }) async {
    final monthStart = financialCycleStartForDate(
      scopeParams.periodMonth ?? DateTime.now(),
      startDay: scopeParams.normalizedFinancialMonthStartDay,
    );
    final month = _StarterMonthScope(
      userId: userId,
      scope: scopeParams.scope,
      householdId: scopeParams.scope == PocketsScopeType.personal
          ? null
          : scopeParams.householdId,
      budgetMonth: _formatDate(DateTime(monthStart.year, monthStart.month, 1)),
      currency: selectedCurrency.trim().toUpperCase(),
    );
    // The waiting plan is the user's and syncs on its own. A starter plan saved
    // first would move the month on, and the waiting one would be refused.
    if (await _hasWaitingPocketsChange(
      ref,
      month,
      periodMonth: _formatDate(monthStart),
    )) {
      return StarterBudgetOutcome.keptExisting;
    }
    final plan = buildStarterPocketPlan(
      totalBudgetCents: (totalBudget * 100).round(),
      currency: month.currency,
      pockets: pockets,
    );

    var current = await _readMonth(month);
    if (!shouldCreateStarterBudget(
      hasExistingBudgetPockets: current.hasPockets,
    )) {
      return StarterBudgetOutcome.keptExisting;
    }
    if (plan.customCategories.isNotEmpty) {
      // Adds missing categories only; a category the user already has keeps
      // its colour and icon.
      await supabase
          .from('user_transaction_categories')
          .upsert(
            [
              for (final category in plan.customCategories)
                {'user_id': userId, ...category},
            ],
            onConflict: 'user_id,name,transaction_type',
            ignoreDuplicates: true,
          );
    }
    try {
      await _save(month, current, plan);
    } on PocketMonthRevisionConflict {
      // Another session changed this month after it was read.
      current = await _readMonth(month);
      if (!shouldCreateStarterBudget(
        hasExistingBudgetPockets: current.hasPockets,
      )) {
        return StarterBudgetOutcome.keptExisting;
      }
      await _save(month, current, plan);
    }

    if (ref.context.mounted) {
      ref.invalidate(pocketsProvider(scopeParams));
      ref.read(pocketsRefreshSignalProvider.notifier).state++;
      ref.read(analyticsProvider.notifier).refresh(userId);
      ref.read(widgetSyncVersionProvider.notifier).state++;
    }
    return StarterBudgetOutcome.created;
  }

  static Future<bool> _hasWaitingPocketsChange(
    WidgetRef ref,
    _StarterMonthScope month, {
    required String periodMonth,
  }) async {
    final mutationId = pocketsMonthMutationId(
      userId: month.userId,
      scopeType: month.scope,
      householdId: month.householdId,
      periodMonth: periodMonth,
      currency: month.currency,
    );
    try {
      final database = await ref.read(localDatabaseProvider.future);
      return (await database.getOutboxMutations()).any(
        (row) =>
            row.clientMutationId == mutationId &&
            isWaitingOutboxStatus(row.status),
      );
    } catch (error, stackTrace) {
      // Setup itself only needs the server.
      appLog(
        'Waiting Pocket changes could not be read',
        name: 'OnboardingBudgetSync',
        error: error,
        stackTrace: stackTrace,
      );
      return false;
    }
  }

  /// Reads the month through the Pocket month read, which first continues
  /// Pockets from an earlier month where persistence applies.
  static Future<_StarterMonth> _readMonth(_StarterMonthScope month) async {
    final response = await supabase.rpc(
      'get_pockets_month_v4',
      params: {
        'p_user_id': month.userId,
        'p_scope': month.scope.name,
        'p_household_id': month.householdId,
        'p_budget_month': month.budgetMonth,
        'p_currency': month.currency,
        'p_include_projected_recurring': false,
        'p_allow_currency_fallback': false,
      },
    );
    final payload = response is Map ? response : const {};
    final revision = payload['server_revision'];
    if (revision is! num || revision < 0 || revision != revision.toInt()) {
      throw const PocketMonthRevisionUnavailable();
    }
    final budget = payload['budget'];
    final budgetId = budget is Map ? budget['id']?.toString() : null;
    final envelopes = payload['envelopes'];
    return _StarterMonth(
      revision: revision.toInt(),
      budgetId: budgetId == null || budgetId.isEmpty ? null : budgetId,
      hasPockets:
          envelopes is List &&
          envelopes.whereType<Map>().any(
            (envelope) =>
                (envelope['currency']?.toString() ?? month.currency)
                    .trim()
                    .toUpperCase() ==
                month.currency,
          ),
    );
  }

  static Future<void> _save(
    _StarterMonthScope month,
    _StarterMonth current,
    StarterPocketPlan plan,
  ) => savePocketMonthSnapshot(
    userId: month.userId,
    scope: month.scope.name,
    householdId: month.householdId,
    periodMonth: month.budgetMonth,
    currency: month.currency,
    expectedRevision: current.revision,
    // One key per scope and read revision: a repeated request for the same
    // revision replays the stored result instead of writing twice.
    mutationId:
        'onboarding-starter:${month.userId}:${month.scope.name}:'
        '${month.householdId ?? 'personal'}:${month.currency}:'
        '${month.budgetMonth}:${current.revision}',
    snapshot: {
      'budgetId': current.budgetId,
      'totalBudgetCents': plan.totalBudgetCents,
      'replaceMissingPockets': false,
      'replaceCategories': true,
      'deletedPocketIds': const <String>[],
      'pockets': plan.pockets,
    },
  );
}

class _StarterMonthScope {
  const _StarterMonthScope({
    required this.userId,
    required this.scope,
    required this.householdId,
    required this.budgetMonth,
    required this.currency,
  });

  final String userId;
  final PocketsScopeType scope;
  final String? householdId;
  final String budgetMonth;
  final String currency;
}

class _StarterMonth {
  const _StarterMonth({
    required this.revision,
    required this.budgetId,
    required this.hasPockets,
  });

  final int revision;
  final String? budgetId;
  final bool hasPockets;
}

String? _hexColor(PocketTemplate template) {
  final color = template.color;
  if (color == null) return null;
  String channel(double value) =>
      (value * 255).round().toRadixString(16).padLeft(2, '0');
  return '#${channel(color.r)}${channel(color.g)}${channel(color.b)}';
}

String _iconKeyForPocketIcon(String? iconName) {
  return switch ((iconName ?? '').trim()) {
    'house' => 'apartment',
    'bolt' => 'bolt',
    'credit_card' => 'card',
    'savings' => 'savings',
    'groups' => 'people',
    'child_care' => 'child',
    'local_grocery_store' => 'grocery',
    'restaurant' => 'restaurant',
    'directions_car' => 'car',
    'subscriptions' => 'tv',
    'pets' => 'pet',
    'flight' => 'plane',
    'calendar_today' => 'bill',
    'coffee' => 'coffee',
    'celebration' => 'party',
    'account_balance_wallet' => 'bank',
    _ => 'tag',
  };
}

String _formatDate(DateTime date) {
  final y = date.year.toString().padLeft(4, '0');
  final m = date.month.toString().padLeft(2, '0');
  final d = date.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}
