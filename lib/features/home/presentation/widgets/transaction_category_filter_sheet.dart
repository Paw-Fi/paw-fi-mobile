import 'package:flutter/material.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/home/presentation/constants/category_constants.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';
import 'package:moneko/shared/widgets/sheet_scrollable_body.dart';

/// Body of the Transactions category filter sheet. The category chips scroll
/// inside the height-bounded sheet; the title and Reset/Apply stay pinned so
/// they remain reachable with any number of categories.
class TransactionCategoryFilterSheet extends StatelessWidget {
  const TransactionCategoryFilterSheet({
    super.key,
    required this.categories,
    required this.selectedCategory,
    required this.onSelected,
    required this.onReset,
    required this.onApply,
    required this.onClose,
  });

  final List<String> categories;
  final String selectedCategory;
  final ValueChanged<String> onSelected;
  final VoidCallback onReset;
  final VoidCallback onApply;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.all(16.0),
      child: SheetScrollableBody(
        scrollKey: const ValueKey('transaction-category-filter-list'),
        crossAxisAlignment: CrossAxisAlignment.start,
        header: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(
                  context.l10n.filterTransactions,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: colorScheme.foreground,
                  ),
                ),
              ),
              IconButton(
                tooltip: context.l10n.close,
                icon: Icon(Icons.close, color: colorScheme.foreground),
                onPressed: onClose,
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            context.l10n.category,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: colorScheme.foreground,
            ),
          ),
          const SizedBox(height: 12),
        ],
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: categories.map((category) {
              final isSelected = selectedCategory == category;
              return GestureDetector(
                onTap: () => onSelected(category),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: isSelected ? colorScheme.primary : colorScheme.muted,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: isSelected
                          ? colorScheme.primary
                          : colorScheme.border,
                    ),
                  ),
                  child: Text(
                    category.toLowerCase() == 'all'
                        ? context.l10n.allCategories
                        : getCategoryTranslation(context, category),
                    style: TextStyle(
                      color: isSelected
                          ? colorScheme.primaryForeground
                          : colorScheme.foreground,
                      fontWeight: isSelected
                          ? FontWeight.w600
                          : FontWeight.normal,
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ],
        footer: [
          const SizedBox(height: 24),
          Row(
            children: [
              Expanded(
                child: PrimaryAdaptiveButton(
                  onPressed: onReset,
                  child: Text(context.l10n.reset),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: PrimaryAdaptiveButton(
                  onPressed: onApply,
                  child: Text(context.l10n.apply),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
