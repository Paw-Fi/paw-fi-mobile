import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/bank_payments/presentation/pages/bank_payments_page.dart';
import 'package:moneko/features/bank_payments/presentation/providers/bank_payment_questions_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';

/// Leads to the payments that are worth a look, in Personal and every Space.
/// Takes no space while there are none.
class BankPaymentsToCheckCard extends ConsumerWidget {
  const BankPaymentsToCheckCard({super.key, this.margin = EdgeInsets.zero});

  final EdgeInsets margin;

  @override
  Widget build(BuildContext context, WidgetRef ref) => _ToCheck(
    count: ref.watch(
      bankPaymentQuestionsProvider.select(
        (questions) => questions.valueOrNull?.openCount ?? 0,
      ),
    ),
    margin: margin,
  );
}

/// The same for one Space, or for Personal. It can be put away.
class BankPaymentsBanner extends ConsumerWidget {
  const BankPaymentsBanner({
    super.key,
    required this.householdId,
    this.margin = EdgeInsets.zero,
  });

  final String? householdId;
  final EdgeInsets margin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = bankPaymentsBannerProvider(householdId);
    return _ToCheck(
      count: ref.watch(provider),
      margin: margin,
      onClose: () => ref.read(provider.notifier).close(),
    );
  }
}

/// How many payments of a Space the banner announces, 0 while it is hidden.
/// Once closed, it comes back when there is more to check than there was then.
final bankPaymentsBannerProvider =
    NotifierProvider.family<BankPaymentsBannerNotifier, int, String?>(
      BankPaymentsBannerNotifier.new,
    );

class BankPaymentsBannerNotifier extends FamilyNotifier<int, String?> {
  late String _closedKey;

  @override
  int build(String? arg) {
    final userId = ref.watch(authProvider.select((user) => user.uid));
    _closedKey = 'bank_payments_banner_closed_${userId}_${arg ?? 'personal'}';
    final open = ref.watch(
      // While loading, it is still the list of the account before.
      bankPaymentQuestionsProvider.select(
        (questions) => questions.isLoading
            ? null
            : questions.valueOrNull?.openCountIn(arg),
      ),
    );
    if (open == null) return 0;
    final preferences = ref.watch(sharedPreferencesProvider);
    final closed = preferences.getInt(_closedKey) ?? 0;
    // What has been answered since must not hide as many new ones.
    if (open < closed) unawaited(preferences.setInt(_closedKey, open));
    return open > closed ? open : 0;
  }

  void close() {
    unawaited(ref.read(sharedPreferencesProvider).setInt(_closedKey, state));
    state = 0;
  }
}

class _ToCheck extends StatelessWidget {
  const _ToCheck({required this.count, required this.margin, this.onClose});

  final int count;
  final EdgeInsets margin;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    const duration = Duration(milliseconds: 220);
    return AnimatedSize(
      duration: duration,
      curve: Curves.easeInOut,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: duration,
        child: count == 0
            ? const SizedBox(width: double.infinity)
            : Padding(
                padding: margin,
                child: Material(
                  color: colorScheme.homeCardSurface,
                  clipBehavior: Clip.antiAlias,
                  shape: RoundedRectangleBorder(
                    side: BorderSide(color: colorScheme.homeCardBorder),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: InkWell(
                    onTap: () => unawaited(BankPaymentsPage.open(context)),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: Row(
                        children: [
                          const SizedBox(width: 14),
                          Icon(
                            Icons.fact_check_outlined,
                            size: 20,
                            color: colorScheme.primary,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Text(
                                context.l10n.bankPaymentsToCheckCount(count),
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: colorScheme.foreground,
                                ),
                              ),
                            ),
                          ),
                          if (onClose case final onClose?)
                            IconButton(
                              tooltip: MaterialLocalizations.of(
                                context,
                              ).closeButtonTooltip,
                              onPressed: onClose,
                              icon: Icon(
                                Icons.close_rounded,
                                size: 18,
                                color: colorScheme.mutedForeground,
                              ),
                            )
                          else
                            Padding(
                              padding: const EdgeInsetsDirectional.only(
                                end: 12,
                              ),
                              child: Icon(
                                Icons.chevron_right_rounded,
                                size: 20,
                                color: colorScheme.mutedForeground,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}
