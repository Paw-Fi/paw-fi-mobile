part of 'category_customization_sheet.dart';

const Duration _rememberedTransition = Duration(milliseconds: 200);

/// "Remembered categories" for the current Space: label → category, with
/// change and remove, plus descriptions remembered by an older version.
///
/// Local first: rows come from SQLite, edits appear immediately and reach the
/// server through the outbox. A rejected edit is rolled back by the outbox and
/// reported through the app-level error notification.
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
    if (query.isNotEmpty && preferences.isEmpty && descriptions.isEmpty) {
      return const SizedBox.shrink();
    }

    final Widget body;
    if (data != null) {
      body = _RememberedRows(
        key: ValueKey<String>(
          preferences
              .map((item) => '${item.id}:${item.category}:${item.isPending}')
              .join('|'),
        ),
        preferences: preferences,
        targetCategories: targetCategories,
        householdId: householdId,
        container: container,
      );
    } else if (state.hasError) {
      body = KeyedSubtree(
        key: const ValueKey<String>('remembered-error'),
        child: _SectionCard(
          children: [
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 14),
              title: Text(
                context.l10n.errorLoadingData,
                style: TextStyle(color: colorScheme.mutedForeground),
              ),
              trailing: Text(
                context.l10n.retry,
                style: TextStyle(
                  color: colorScheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              onTap: () => ref.invalidate(provider),
            ),
          ],
        ),
      );
    } else {
      body = const _RememberedSkeleton(
        key: ValueKey<String>('remembered-skeleton'),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionLabel(context.l10n.rememberedCategoriesTitle),
        // Reserved so a background refresh never moves the list.
        SizedBox(
          height: 2,
          child: AnimatedSwitcher(
            duration: _rememberedTransition,
            child: state.isLoading && data != null
                ? LinearProgressIndicator(
                    key: const ValueKey<String>('remembered-refreshing'),
                    minHeight: 2,
                    color: colorScheme.primary,
                    backgroundColor: colorScheme.surface.withValues(alpha: 0),
                  )
                : const SizedBox.expand(),
          ),
        ),
        _animated(body),
        _animated(
          descriptions.isEmpty
              ? const SizedBox(width: double.infinity)
              : _RememberedDescriptionRows(
                  key: ValueKey<String>(
                    descriptions.map((item) => item.matchKey).join('|'),
                  ),
                  descriptions: descriptions,
                  container: container,
                ),
        ),
      ],
    );
  }

  /// Rows fade while the card height animates, so insert and remove are
  /// never abrupt.
  Widget _animated(Widget child) => AnimatedSize(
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
      child: child,
    ),
  );
}

class _RememberedRows extends StatelessWidget {
  const _RememberedRows({
    super.key,
    required this.preferences,
    required this.targetCategories,
    required this.householdId,
    required this.container,
  });

  final List<LocalCategoryPreference> preferences;
  final List<String> targetCategories;
  final String? householdId;
  final ProviderContainer container;

  Future<void> _showActions(
    BuildContext context,
    LocalCategoryPreference preference,
  ) async {
    final l10n = context.l10n;
    final action = await MonekoActionSheet.show<String>(
      context: context,
      title: preference.label,
      actions: [
        MonekoActionSheetAction(
          label: l10n.rememberedCategoryChange,
          value: 'change',
        ),
        MonekoActionSheetAction(
          label: l10n.remove,
          value: 'remove',
          isDestructive: true,
        ),
      ],
      cancelAction: MonekoActionSheetAction(
        label: l10n.cancel,
        value: 'cancel',
      ),
    );
    if (!context.mounted) return;
    if (action == 'remove') {
      await removeRememberedCategory(
        container,
        householdId: householdId,
        preferenceId: preference.id,
      );
    } else if (action == 'change') {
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

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    if (preferences.isEmpty) {
      return _SectionCard(
        children: [
          Padding(
            padding: const EdgeInsets.all(14),
            child: Text(
              context.l10n.rememberedCategoriesEmpty,
              style: TextStyle(
                color: colorScheme.mutedForeground,
                fontSize: 13,
              ),
            ),
          ),
        ],
      );
    }
    return _SectionCard(
      children: [
        for (int i = 0; i < preferences.length; i++) ...[
          _RememberedTile(
            key: ValueKey<String>('remembered-${preferences[i].id}'),
            title: preferences[i].label,
            category: preferences[i].category,
            isPending: preferences[i].isPending,
            // The server has not issued an id yet, so there is nothing to
            // change or remove until the queued save is confirmed.
            onActions: preferences[i].isAwaitingCreation
                ? null
                : () => _showActions(context, preferences[i]),
          ),
          if (i < preferences.length - 1) _indentedDivider(context),
        ],
      ],
    );
  }
}

class _RememberedDescriptionRows extends StatelessWidget {
  const _RememberedDescriptionRows({
    super.key,
    required this.descriptions,
    required this.container,
  });

  final List<LocalRememberedDescription> descriptions;
  final ProviderContainer container;

  Future<void> _showActions(
    BuildContext context,
    LocalRememberedDescription description,
  ) async {
    final l10n = context.l10n;
    final action = await MonekoActionSheet.show<String>(
      context: context,
      title: description.matchKey,
      actions: [
        MonekoActionSheetAction(
          label: l10n.remove,
          value: 'remove',
          isDestructive: true,
        ),
      ],
      cancelAction: MonekoActionSheetAction(
        label: l10n.cancel,
        value: 'cancel',
      ),
    );
    if (action != 'remove') return;
    await removeRememberedDescription(
      container,
      transactionType: description.transactionType,
      matchKey: description.matchKey,
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, top: 12, bottom: 8),
          child: Text(
            '${context.l10n.rememberedDescriptionsTitle} · '
            '${context.l10n.categoryRulesAllSpaces}',
            style: TextStyle(color: colorScheme.mutedForeground, fontSize: 13),
          ),
        ),
        _SectionCard(
          children: [
            for (int i = 0; i < descriptions.length; i++) ...[
              _RememberedTile(
                key: ValueKey<String>(
                  'remembered-description-${descriptions[i].matchKey}',
                ),
                title: descriptions[i].matchKey,
                category: descriptions[i].category,
                isPending: false,
                onActions: () => _showActions(context, descriptions[i]),
              ),
              if (i < descriptions.length - 1) _indentedDivider(context),
            ],
          ],
        ),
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

/// Two rows shaped like the final list, shown only while nothing is cached.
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
      child: _SectionCard(
        children: [
          for (int i = 0; i < 2; i++) ...[
            const ListTile(
              contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              leading: Bone.square(size: 36),
              title: Bone.text(words: 2, fontSize: 15),
              subtitle: Bone.text(words: 1, fontSize: 13),
            ),
            if (i == 0) _indentedDivider(context),
          ],
        ],
      ),
    );
  }
}
