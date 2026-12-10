part of 'category_customization_sheet.dart';

const Duration _rememberedTransition = Duration(milliseconds: 200);

/// "Remembered categories" for the current Space: one list of what Moneko was
/// asked to remember (label → category), each with Edit and Delete, the same
/// pattern as the rules above. Descriptions remembered by an older version
/// appear in the same list and can be deleted.
///
/// The section only appears when it has something to show. Local first: rows
/// come from SQLite, edits appear immediately and reach the server through the
/// outbox; a rejected edit is rolled back and reported by the app.
class RememberedCategoriesSection extends HookConsumerWidget {
  const RememberedCategoriesSection({
    super.key,
    required this.transactionType,
    required this.query,
    required this.targetCategories,
  });

  final String transactionType;
  final String query;
  final List<String> targetCategories;

  bool _matchesQuery(BuildContext context, String label, String category) {
    if (query.isEmpty) return true;
    return label.toLowerCase().contains(query) ||
        category.contains(query) ||
        getCategoryTranslation(context, category).toLowerCase().contains(query);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final householdId = ref.watch(currentCategorySpaceProvider);
    final provider = categoryPreferencesProvider(householdId);
    final state = ref.watch(provider);
    final container = ProviderScope.containerOf(context, listen: false);

    // Cached rows are shown at once and revalidated in the background.
    useEffect(() {
      unawaited(
        Future<void>.microtask(
          () => refreshCategoryPreferences(container, householdId: householdId),
        ),
      );
      return null;
    }, [householdId]);

    final data = state.valueOrNull;
    final preferences = (data?.preferences ?? const <LocalCategoryPreference>[])
        .where(
          (item) =>
              item.transactionType == transactionType &&
              _matchesQuery(context, item.label, item.category),
        )
        .toList(growable: false);
    final descriptions =
        (data?.rememberedDescriptions ?? const <LocalRememberedDescription>[])
            .where(
              (item) =>
                  item.transactionType == transactionType &&
                  _matchesQuery(context, item.matchKey, item.category),
            )
            .toList(growable: false);

    final Widget body;
    if (data == null && state.isLoading && query.isEmpty) {
      // Nothing cached yet: hold the shape of the list until the first read.
      body = const _RememberedSkeleton(
        key: ValueKey<String>('remembered-skeleton'),
      );
    } else if (preferences.isEmpty && descriptions.isEmpty) {
      // Nothing remembered (or not readable right now): no section at all.
      body = const SizedBox(
        key: ValueKey<String>('remembered-none'),
        width: double.infinity,
      );
    } else {
      body = Column(
        key: const ValueKey<String>('remembered-list'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SectionLabel(context.l10n.rememberedCategoriesTitle),
          // Reserved so a background refresh never moves the list.
          SizedBox(
            height: 2,
            child: AnimatedSwitcher(
              duration: _rememberedTransition,
              child: state.isLoading
                  ? LinearProgressIndicator(
                      key: const ValueKey<String>('remembered-refreshing'),
                      minHeight: 2,
                      color: colorScheme.primary,
                      backgroundColor: colorScheme.surface.withValues(alpha: 0),
                    )
                  : const SizedBox.expand(),
            ),
          ),
          _RememberedRows(
            preferences: preferences,
            descriptions: descriptions,
            targetCategories: targetCategories,
            householdId: householdId,
            container: container,
          ),
        ],
      );
    }

    // The section and its rows fade while the height animates, so appearing,
    // disappearing and row changes are never abrupt.
    return AnimatedSize(
      duration: _rememberedTransition,
      curve: Curves.easeInOut,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: _rememberedTransition,
        switchInCurve: Curves.easeOut,
        switchOutCurve: Curves.easeIn,
        layoutBuilder: (current, previous) => Stack(
          alignment: Alignment.topCenter,
          children: [...previous, if (current != null) current],
        ),
        child: body,
      ),
    );
  }
}

class _RememberedRows extends StatelessWidget {
  const _RememberedRows({
    required this.preferences,
    required this.descriptions,
    required this.targetCategories,
    required this.householdId,
    required this.container,
  });

  final List<LocalCategoryPreference> preferences;
  final List<LocalRememberedDescription> descriptions;
  final List<String> targetCategories;
  final String? householdId;
  final ProviderContainer container;

  Future<void> _showPreferenceActions(
    BuildContext context,
    LocalCategoryPreference preference,
  ) async {
    final l10n = context.l10n;
    final action = await MonekoActionSheet.show<String>(
      context: context,
      title: preference.label,
      actions: [
        MonekoActionSheetAction(label: l10n.edit, value: 'edit'),
        MonekoActionSheetAction(
          label: l10n.delete,
          value: 'delete',
          isDestructive: true,
        ),
      ],
      cancelAction: MonekoActionSheetAction(
        label: l10n.cancel,
        value: 'cancel',
      ),
    );
    if (!context.mounted) return;
    if (action == 'delete') {
      await removeRememberedCategory(
        container,
        householdId: householdId,
        preferenceId: preference.id,
      );
    } else if (action == 'edit') {
      final next = await showCategoryPicker(
        context: context,
        currentCategory: preference.category,
        isIncome: preference.transactionType == 'income',
        allCategories: targetCategories,
      );
      if (next == null || next.trim().toLowerCase() == preference.category) {
        return;
      }
      await updateRememberedCategory(
        container,
        householdId: householdId,
        preferenceId: preference.id,
        category: next,
      );
    }
  }

  Future<void> _showDescriptionActions(
    BuildContext context,
    LocalRememberedDescription description,
  ) async {
    final l10n = context.l10n;
    final action = await MonekoActionSheet.show<String>(
      context: context,
      title: description.matchKey,
      actions: [
        MonekoActionSheetAction(
          label: l10n.delete,
          value: 'delete',
          isDestructive: true,
        ),
      ],
      cancelAction: MonekoActionSheetAction(
        label: l10n.cancel,
        value: 'cancel',
      ),
    );
    if (action != 'delete') return;
    await removeRememberedDescription(
      container,
      transactionType: description.transactionType,
      matchKey: description.matchKey,
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[
      for (final preference in preferences)
        _RememberedTile(
          key: ValueKey<String>('remembered-${preference.id}'),
          title: preference.label,
          category: preference.category,
          isPending: preference.isPending,
          // The server has not issued an id yet, so there is nothing to edit
          // or delete until the queued save is confirmed.
          onActions: preference.isAwaitingCreation
              ? null
              : () => _showPreferenceActions(context, preference),
        ),
      for (final description in descriptions)
        _RememberedTile(
          key: ValueKey<String>(
            'remembered-description-${description.matchKey}',
          ),
          title: description.matchKey,
          category: description.category,
          isPending: false,
          onActions: () => _showDescriptionActions(context, description),
        ),
    ];
    return _SectionCard(
      children: [
        for (int i = 0; i < rows.length; i++) ...[
          rows[i],
          if (i < rows.length - 1) _indentedDivider(context),
        ],
      ],
    );
  }
}

class _RememberedTile extends StatelessWidget {
  const _RememberedTile({
    super.key,
    required this.title,
    required this.category,
    required this.isPending,
    required this.onActions,
  });

  final String title;
  final String category;
  final bool isPending;
  final VoidCallback? onActions;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      leading: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: getCategoryColor(category, context),
          borderRadius: BorderRadius.circular(8),
        ),
        child: buildCategoryIcon(category, size: 18),
      ),
      title: Text(
        title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontWeight: FontWeight.w600,
          color: colorScheme.foreground,
          fontSize: 15,
        ),
      ),
      subtitle: Row(
        children: [
          Icon(
            PlatformInfo.isIOS
                ? CupertinoIcons.arrow_turn_down_right
                : Icons.subdirectory_arrow_right_rounded,
            size: 12,
            color: colorScheme.mutedForeground,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              getCategoryTranslation(context, category),
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: colorScheme.mutedForeground,
                fontWeight: FontWeight.w500,
                fontSize: 13,
              ),
            ),
          ),
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedOpacity(
            duration: _rememberedTransition,
            opacity: isPending ? 1 : 0,
            child: Text(
              context.l10n.pending,
              style: TextStyle(
                color: colorScheme.mutedForeground,
                fontSize: 12,
              ),
            ),
          ),
          GestureDetector(
            onTap: onActions,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Icon(
                PlatformInfo.isIOS ? CupertinoIcons.ellipsis : Icons.more_vert,
                color: colorScheme.mutedForeground.withValues(
                  alpha: onActions == null ? 0.3 : 1,
                ),
                size: 18,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The section's shape, shown only on a first open before anything is cached.
class _RememberedSkeleton extends StatelessWidget {
  const _RememberedSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Skeletonizer(
      enabled: true,
      effect: ShimmerEffect(
        baseColor: colorScheme.skeletonBase,
        highlightColor: colorScheme.skeletonHighlight,
      ),
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Same geometry as _SectionLabel.
          Padding(
            padding: EdgeInsets.only(left: 4, top: 24, bottom: 8),
            child: Bone.text(words: 2, fontSize: 12),
          ),
          _SectionCard(
            children: [
              ListTile(
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 6,
                ),
                leading: Bone.square(size: 36),
                title: Bone.text(words: 2, fontSize: 15),
                subtitle: Bone.text(words: 1, fontSize: 13),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
