import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:moneko/shared/widgets/async_data_skeleton.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/plaid/plaid_countries.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/widgets/currency_dropdown_button.dart';
import 'package:moneko/features/home/presentation/state/state.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/households/presentation/pages/household_settings_page.dart';
import 'package:moneko/features/households/presentation/pages/create_space_page.dart';
import 'package:moneko/features/profile/presentation/pages/settings_page.dart';
import 'package:moneko/features/profile/presentation/providers/user_profile_provider.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/theme/moneko_text_scaling.dart';
import 'package:moneko/features/households/presentation/widgets/former_space_balances_section.dart';

/// Zoom drawer content focused on budgeting context:
/// - Currency selector
/// - Household selection (when in household mode)
/// - User profile row with settings gear
final plaidCountryCodeProvider = StateProvider<String>((ref) =>
    plaidCountryOfTimezone(ref.watch(appPreferredTimezoneProvider)) ?? 'US');

/// Latest Plaid sync time for the current user (null = never synced).
final plaidLastSyncProvider = FutureProvider<DateTime?>((ref) async {
  final user = ref.watch(authProvider);
  if (user.uid.isEmpty) return null;

  final client = Supabase.instance.client;
  final response = await client.rpc('get_latest_bank_connection_sync_at');
  if (response == null) return null;
  return DateTime.tryParse(response.toString())?.toLocal();
});

class MainMenuScreen extends ConsumerWidget {
  const MainMenuScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authProvider);
    final viewMode = ref.watch(viewModeProvider);
    final colorScheme = Theme.of(context).colorScheme;

    return SafeArea(
      child: Material(
        color: colorScheme.surface.withValues(alpha: 0.0),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _ProfileHeader(user: user, colorScheme: colorScheme),
              const SizedBox(height: 40),
              _SettingsList(colorScheme: colorScheme),
              if (viewMode.mode == ViewMode.household) ...[
                const SizedBox(height: 40),
                Expanded(child: _HouseholdSection(colorScheme: colorScheme)),
              ] else
                const Spacer(),
              const SizedBox(height: 20),
            ],
          ),
        ),
      ),
    );
  }
}

class _SettingsList extends ConsumerWidget {
  const _SettingsList({required this.colorScheme});

  final ColorScheme colorScheme;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionLabel(label: context.l10n.currency, colorScheme: colorScheme),
        const SizedBox(height: 12),
        CurrencyDropdownButton(
          onAfterSelect: () {
            final user = ref.read(authProvider);
            if (user.uid.isEmpty) return;
            ref.read(analyticsProvider.notifier).refresh(user.uid);

            final viewMode = ref.read(viewModeProvider);
            final selectedHousehold = ref.read(selectedHouseholdProvider);
            final householdId = viewMode.mode == ViewMode.household
                ? selectedHousehold.householdId
                : null;

            ref
                .read(recurringTransactionsProvider(householdId).notifier)
                .refresh(user.uid);
            ref.invalidate(pocketsProvider);
          },
        ),
        //const SizedBox(height: 32),
        // _SectionLabel(
        //   label: context.l10n.autoSync,
        //   colorScheme: colorScheme,
        // ),
        // const SizedBox(height: 12),
        // _PlaidSyncCard(colorScheme: colorScheme),
      ],
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({
    required this.label,
    required this.colorScheme,
  });

  final String label;
  final ColorScheme colorScheme;

  @override
  Widget build(BuildContext context) {
    return Text(
      label,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: colorScheme.mutedForeground,
        letterSpacing: 0.5,
      ),
    );
  }
}

class _HouseholdSection extends ConsumerWidget {
  const _HouseholdSection({required this.colorScheme});

  final ColorScheme colorScheme;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authProvider);
    final householdsAsync = ref.watch(userHouseholdsProvider(user.uid));
    final selectedState = ref.watch(selectedHouseholdProvider);
    final isLargeText = MonekoTextScale.isAtLeast(context, 1.5);

    return householdsAsync.when(
      loading: () => const AsyncDataSkeleton(
        rowCount: 2,
        shrinkWrap: true,
        padding: EdgeInsets.zero,
      ),
      error: (_, __) => const SizedBox.shrink(),
      data: (households) {
        // Without any Space, only balances kept from Spaces the user left.
        if (households.isEmpty) return const FormerSpaceBalancesSection();

        final selectionIsValid = selectedState.householdId != null &&
            households.any((h) => h.id == selectedState.householdId);
        if (!selectedState.isLoading &&
            (!selectedState.hasSelection || !selectionIsValid)) {
          if (user.uid.isNotEmpty) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              ref
                  .read(selectedHouseholdProvider.notifier)
                  .initialize(preloadedHouseholds: households);
            });
          }
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  context.l10n.household,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: colorScheme.mutedForeground,
                    letterSpacing: 0.5,
                  ),
                ),
                InkWell(
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const CreateSpacePage(),
                      ),
                    );
                  },
                  borderRadius: BorderRadius.circular(20),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(
                      Icons.add,
                      size: 26,
                      color: colorScheme.onSurface,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Expanded(
              child: ListView.separated(
                padding: EdgeInsets.zero,
                itemCount: households.length,
                separatorBuilder: (_, __) => const SizedBox(height: 16),
                itemBuilder: (context, index) {
                  final household = households[index];
                  final isSelected = selectedState.householdId == household.id;

                  return Container(
                    decoration: BoxDecoration(
                      color: isSelected
                          ? colorScheme.selectedStateBackground
                          : colorScheme.surface.withValues(alpha: 0.0),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: InkWell(
                      onTap: () async {
                        await ref
                            .read(selectedHouseholdProvider.notifier)
                            .selectHousehold(household.id);
                      },
                      borderRadius: BorderRadius.circular(12),
                      child: Padding(
                        padding: const EdgeInsets.all(8.0),
                        child: Row(
                          children: [
                            Container(
                              width: 44,
                              height: 44,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(12),
                                color: colorScheme.surfaceContainerHighest,
                                image: household.coverImageUrl != null
                                    ? DecorationImage(
                                        image: CachedNetworkImageProvider(
                                          household.coverImageUrl!,
                                        ),
                                        fit: BoxFit.cover,
                                      )
                                    : null,
                              ),
                              child: household.coverImageUrl == null
                                  ? Icon(
                                      Icons.home_rounded,
                                      size: 24,
                                      color: colorScheme.mutedForeground,
                                    )
                                  : null,
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    household.name,
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: isSelected
                                          ? FontWeight.w600
                                          : FontWeight.w500,
                                      color: colorScheme.foreground,
                                    ),
                                    maxLines: isLargeText ? 3 : 1,
                                    overflow: isLargeText
                                        ? TextOverflow.visible
                                        : TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                            if (isSelected)
                              IconButton(
                                tooltip: context.l10n.householdSettings,
                                onPressed: () {
                                  Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) => HouseholdSettingsPage(
                                        householdId: household.id,
                                      ),
                                    ),
                                  );
                                },
                                icon: Icon(
                                  Icons.settings_outlined,
                                  size: 20,
                                  color: colorScheme.mutedForeground,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            // Debts kept with people in Spaces the user left.
            const FormerSpaceBalancesSection(),
          ],
        );
      },
    );
  }
}

class _ProfileHeader extends ConsumerWidget {
  const _ProfileHeader({
    required this.user,
    required this.colorScheme,
  });

  final AppUser user;
  final ColorScheme colorScheme;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profileFullName = user.uid.isEmpty
        ? null
        : ref.watch(userProfileProvider(user.uid)).valueOrNull?.fullName;
    final isLargeText = MonekoTextScale.isAtLeast(context, 1.5);
    return Row(
      children: [
        SizedBox(
          width: 56,
          height: 56,
          child: FutureBuilder<Map<String, dynamic>?>(
            future: Supabase.instance.client
                .from('users')
                .select('avatar_url')
                .eq('id', user.uid)
                .maybeSingle(),
            builder: (context, snapshot) {
              final dbAvatarUrl = snapshot.data?['avatar_url'] as String?;
              final avatarUrl = dbAvatarUrl ?? user.photoUrl;

              return Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: colorScheme.surfaceContainerHighest,
                  image: avatarUrl != null &&
                          avatarUrl.isNotEmpty &&
                          avatarUrl != 'SKIPPED'
                      ? DecorationImage(
                          image: CachedNetworkImageProvider(avatarUrl),
                          fit: BoxFit.cover,
                        )
                      : null,
                ),
                child: avatarUrl == null ||
                        avatarUrl.isEmpty ||
                        avatarUrl == 'SKIPPED'
                    ? Icon(
                        Icons.person_rounded,
                        size: 28,
                        color: colorScheme.mutedForeground,
                      )
                    : null,
              );
            },
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                profileFullName?.trim().isNotEmpty == true
                    ? profileFullName!.trim()
                    : user.displayName?.isNotEmpty == true
                        ? user.displayName!
                        : context.l10n.user,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  color: colorScheme.foreground,
                  letterSpacing: -0.5,
                ),
                maxLines: isLargeText ? 3 : 1,
                overflow:
                    isLargeText ? TextOverflow.visible : TextOverflow.ellipsis,
              ),
              Text(
                user.email,
                style: TextStyle(
                  fontSize: 14,
                  color: colorScheme.mutedForeground,
                ),
                maxLines: isLargeText ? 3 : 1,
                overflow:
                    isLargeText ? TextOverflow.visible : TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: context.l10n.settings,
          onPressed: () {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => const SettingsPage(),
              ),
            );
          },
          icon: Icon(
            Icons.settings_outlined,
            size: 24,
            color: colorScheme.foreground,
          ),
        ),
      ],
    );
  }
}
