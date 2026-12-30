import 'dart:async';

import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/bank_payments/domain/bank_payment_questions.dart';
import 'package:moneko/features/bank_payments/presentation/providers/bank_payment_questions_provider.dart';
import 'package:moneko/features/bank_payments/presentation/providers/stored_transaction_provider.dart';
import 'package:moneko/shared/widgets/moneko_input.dart';

/// In the details of what the user had recorded and the bank reported as well:
/// both count as one, unless the user says otherwise. Takes no space for any
/// other transaction.
class BankPaymentMatchRow extends HookConsumerWidget {
  const BankPaymentMatchRow({
    super.key,
    required this.expenseId,
    required this.isEnabled,
    this.margin = EdgeInsets.zero,
  });

  final String expenseId;

  /// Taking the two apart closes the details, and what is not saved with them.
  final bool isEnabled;
  final EdgeInsets margin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final isBusy = useState(false);
    final stored = ref.watch(storedTransactionProvider(expenseId)).valueOrNull;
    // In a Space it can be the bank of another member.
    final isMatched =
        stored?.hasBankMatch == true &&
        stored?.userId == ref.watch(authProvider).uid;
    final isActive = isEnabled && !isBusy.value;

    Future<void> separate() async {
      final questions = ref.read(bankPaymentQuestionsProvider.notifier);
      final navigator = Navigator.of(context);
      final toastContext = Navigator.of(context, rootNavigator: true).context;
      isBusy.value = true;
      try {
        final key = await questions.separate(expenseId);
        if (!context.mounted || !toastContext.mounted) return;
        navigator.pop();
        if (key == null) return;
        AppToast.action(
          toastContext,
          toastContext.l10n.bankPaymentPairDifferent,
          actionLabel: toastContext.l10n.recurringSuggestionUndo,
          onPressed: () =>
              unawaited(questions.answer(key, BankPaymentAnswer.same)),
        );
      } catch (error) {
        if (!context.mounted) return;
        isBusy.value = false;
        AppToast.error(context, ErrorHandler.getUserFriendlyMessage(error));
      }
    }

    return AnimatedSize(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeInOut,
      alignment: Alignment.topCenter,
      child: !isMatched
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: margin,
              child: MonekoInput(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 8, 4),
                child: Row(
                  children: [
                    Icon(
                      Icons.account_balance_rounded,
                      size: 18,
                      color: colorScheme.mutedForeground,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      // An action that does not fit next to it goes below.
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            context.l10n.bankPaymentMatched,
                            style: TextStyle(
                              fontSize: 14,
                              color: colorScheme.foreground,
                            ),
                          ),
                          AdaptiveButton.child(
                            onPressed: isActive
                                ? () => unawaited(separate())
                                : null,
                            enabled: isActive,
                            useNative: false,
                            style: AdaptiveButtonStyle.plain,
                            minSize: const Size(0, 44),
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            child: Text(
                              context.l10n.bankPaymentNotTheSame,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: isActive
                                    ? colorScheme.primary
                                    : colorScheme.mutedForeground,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}
