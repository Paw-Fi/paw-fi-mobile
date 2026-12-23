import 'package:moneko/features/home/presentation/models/models.dart';

/// The user's profile (contact, budgets) plus the Personal Space rows this
/// device wrote that SQLite or the server has not confirmed yet.
///
/// The transaction history is not kept here. Read it from SQLite.
class AnalyticsData {
  final UserContact? contact;

  /// Personal rows added, replaced or edited on this device this session and
  /// not yet retired. Never the history: expect a handful of rows.
  final List<ExpenseEntry> pendingExpenses;
  final List<DailyBudgetEntry> budgets;
  final List<DailyBudgetEntry> allBudgets;
  final bool isLoading;
  final String? error;
  final String? preferredCurrency;
  final bool?
      hasLoadedOnce; // Track if we've successfully loaded data at least once (nullable for hot reload compatibility)

  AnalyticsData({
    this.contact,
    this.pendingExpenses = const [],
    this.budgets = const [],
    this.allBudgets = const [],
    this.isLoading = false, // Changed default to false
    this.error,
    this.preferredCurrency,
    this.hasLoadedOnce,
  });

  AnalyticsData copyWith({
    UserContact? contact,
    List<ExpenseEntry>? pendingExpenses,
    List<DailyBudgetEntry>? budgets,
    List<DailyBudgetEntry>? allBudgets,
    bool? isLoading,
    String? error,
    String? preferredCurrency,
    bool? hasLoadedOnce,
    bool clearError = false,
    bool clearPreferredCurrency = false,
  }) {
    return AnalyticsData(
      contact: contact ?? this.contact,
      pendingExpenses: pendingExpenses ?? this.pendingExpenses,
      budgets: budgets ?? this.budgets,
      allBudgets: allBudgets ?? this.allBudgets,
      isLoading: isLoading ?? this.isLoading,
      error: clearError ? null : (error ?? this.error),
      preferredCurrency: clearPreferredCurrency
          ? null
          : (preferredCurrency ?? this.preferredCurrency),
      hasLoadedOnce: hasLoadedOnce ?? this.hasLoadedOnce,
    );
  }
}
