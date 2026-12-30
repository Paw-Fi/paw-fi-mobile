import 'dart:async';

import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/theme/moneko_text_scaling.dart';
import 'package:moneko/core/utils/date_formatter.dart';
import 'package:moneko/features/bank_payments/domain/bank_payment_kind.dart';
import 'package:moneko/features/bank_payments/domain/bank_payment_questions.dart';
import 'package:moneko/features/bank_payments/presentation/bank_payment_l10n.dart';
import 'package:moneko/features/bank_payments/presentation/widgets/bank_payment_kind_sheet.dart';
import 'package:moneko/features/home/presentation/constants/category_constants.dart';
import 'package:moneko/features/utils/currency.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';

/// What a payee's payments are. The usual answers are one tap away.
class BankPaymentQuestionCard extends StatelessWidget {
  const BankPaymentQuestionCard({
    super.key,
    required this.question,
    required this.answer,
    required this.spaceName,
    required this.today,
    required this.onAnswer,
  });

  final BankPaymentQuestion question;

  /// What the user has just said, null while it is open.
  final String? answer;

  /// Null for Personal.
  final String? spaceName;
  final DateTime today;

  /// Null takes the answer back.
  final ValueChanged<String?> onAnswer;

  @override
  Widget build(BuildContext context) {
    final isIncome = question.isIncome;
    final name = question.payee ?? context.l10n.unknown;
    return _BankPaymentCard(
      answered: answer == null
          ? null
          : _AnsweredLine(
              name: name,
              answer: context.l10n.bankPaymentKindLabel(
                BankPaymentKind.forClass(answer) ?? BankPaymentKind.other,
                isIncome: isIncome,
              ),
              onUndo: () => onAnswer(null),
            ),
      open: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          BankPaymentQuestionSummary(
            question: question,
            spaceName: spaceName,
            today: today,
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            children: [
              for (final kind in BankPaymentKind.optionsFor(
                isIncome: isIncome,
              ).take(isIncome ? 3 : 2))
                _AnswerButton(
                  label: context.l10n.bankPaymentKindLabel(
                    kind,
                    isIncome: isIncome,
                  ),
                  subject: name,
                  onPressed: () =>
                      onAnswer(kind.analyticsClass(isIncome: isIncome)),
                ),
              _AnswerButton(
                label: context.l10n.moreOptions,
                subject: name,
                icon: Icons.more_horiz_rounded,
                onPressed: () => unawaited(_choose(context)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _choose(BuildContext context) async {
    final isIncome = question.isIncome;
    final choice = await showBankPaymentKindSheet(context, isIncome: isIncome);
    if (choice?.kind case final kind?) {
      onAnswer(kind.analyticsClass(isIncome: isIncome));
    }
  }
}

/// A payee whose payments count as nothing: the money was only moved, borrowed
/// or paid back.
class BankTransferRow extends StatelessWidget {
  const BankTransferRow({
    super.key,
    required this.transfer,
    required this.answer,
    required this.spaceName,
    required this.today,
    required this.onAnswer,
  });

  final BankPaymentQuestion transfer;
  final String? answer;
  final String? spaceName;
  final DateTime today;
  final ValueChanged<String?> onAnswer;

  BankPaymentKind? get _kind =>
      BankPaymentKind.forClass(transfer.analyticsClass);

  @override
  Widget build(BuildContext context) {
    const padding = EdgeInsets.symmetric(horizontal: 16, vertical: 12);
    return _AnsweredSwitcher(
      answered: answer == null
          ? null
          : Padding(
              padding: const EdgeInsetsDirectional.only(start: 16, end: 8),
              child: _AnsweredLine(
                name: transfer.payee ?? context.l10n.unknown,
                answer: context.l10n.bankPaymentKindLabel(
                  BankPaymentKind.forClass(answer) ?? BankPaymentKind.other,
                  isIncome: transfer.isIncome,
                ),
                onUndo: () => onAnswer(null),
              ),
            ),
      open: InkWell(
        onTap: () => unawaited(_choose(context)),
        child: Padding(
          padding: padding,
          child: BankPaymentQuestionSummary(
            question: transfer,
            kind: _kind,
            spaceName: spaceName,
            today: today,
          ),
        ),
      ),
    );
  }

  Future<void> _choose(BuildContext context) async {
    final choice = await showBankPaymentKindSheet(
      context,
      isIncome: transfer.isIncome,
      selected: _kind,
    );
    if (choice?.kind case final kind?) {
      onAnswer(kind.analyticsClass(isIncome: transfer.isIncome));
    }
  }
}

/// An entry of the user next to a payment of the bank.
class BankPaymentPairCard extends ConsumerWidget {
  const BankPaymentPairCard({
    super.key,
    required this.pair,
    required this.answer,
    required this.spaceName,
    required this.today,
    required this.onAnswer,
  });

  final BankPaymentPair pair;
  final String? answer;
  final String? spaceName;
  final DateTime today;
  final ValueChanged<String?> onAnswer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final name = _nameOf(context, pair.entry);
    final walletNames = {
      for (final wallet in ref.watch(
        transferWalletCatalogProvider(pair.householdId),
      ))
        wallet.id: wallet.name,
    };
    return _BankPaymentCard(
      answered: answer == null
          ? null
          : _AnsweredLine(
              name: name,
              answer: answer == BankPaymentAnswer.same
                  ? l10n.bankPaymentPairSame
                  : l10n.bankPaymentPairDifferent,
              onUndo: () => onAnswer(null),
            ),
      open: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _NameAndAmount(
            name: l10n.bankPaymentPairTitle,
            amount: _amount(context, pair.isIncome, [
              (currency: pair.currency, amountCents: pair.amountCents),
            ]),
            isIncome: pair.isIncome,
          ),
          if (spaceName case final spaceName?)
            Text(spaceName, style: _mutedStyle(context)),
          const SizedBox(height: 10),
          _side(context, l10n.bankPaymentPairEntry, pair.entry, walletNames),
          const SizedBox(height: 6),
          _side(context, l10n.bankPaymentPairBank, pair.payment, walletNames),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            children: [
              _AnswerButton(
                label: l10n.bankPaymentPairSame,
                subject: name,
                onPressed: () => onAnswer(BankPaymentAnswer.same),
              ),
              _AnswerButton(
                label: l10n.bankPaymentPairDifferent,
                subject: name,
                onPressed: () => onAnswer(BankPaymentAnswer.separate),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _side(
    BuildContext context,
    String label,
    BankPaymentPairSide side,
    Map<String, String> walletNames,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: _mutedStyle(context)),
      Text(
        [
          _isolated(_nameOf(context, side)),
          _day(context, side.date, today),
          if (walletNames[side.walletId] case final wallet?) _isolated(wallet),
        ].join(' · '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w500,
          color: Theme.of(context).colorScheme.foreground,
        ),
      ),
    ],
  );

  static String _nameOf(BuildContext context, BankPaymentPairSide side) =>
      side.name ?? getCategoryTranslation(context, side.category);
}

/// Who, how much, how often and when.
class BankPaymentQuestionSummary extends StatelessWidget {
  const BankPaymentQuestionSummary({
    super.key,
    required this.question,
    this.kind,
    required this.spaceName,
    required this.today,
  });

  final BankPaymentQuestion question;

  /// What it is, where that is known.
  final BankPaymentKind? kind;
  final String? spaceName;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final first = _day(context, question.firstDate, today);
    final last = _day(context, question.lastDate, today);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _NameAndAmount(
          name: _isolated(question.payee ?? context.l10n.unknown),
          amount: _amount(context, question.isIncome, question.totals),
          isIncome: question.isIncome,
        ),
        const SizedBox(height: 2),
        if (question.details case final details?)
          Text(
            _isolated(details),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: _mutedStyle(context),
          ),
        Text(
          [
            if (kind case final kind?)
              context.l10n.bankPaymentKindLabel(
                kind,
                isIncome: question.isIncome,
              ),
            if (question.paymentCount > 1)
              context.l10n.importSeriesTransactionCount(question.paymentCount),
            first == last ? last : '$first – $last',
            if (spaceName case final space?) _isolated(space),
          ].join(' · '),
          style: _mutedStyle(context),
        ),
      ],
    );
  }
}

class _NameAndAmount extends StatelessWidget {
  const _NameAndAmount({
    required this.name,
    required this.amount,
    required this.isIncome,
  });

  final String name;
  final String amount;
  final bool isIncome;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    // An amount that does not fit next to the name goes below it.
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      children: [
        Text(
          name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: colorScheme.foreground,
          ),
        ),
        Text(
          amount,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.bold,
            color: isIncome ? colorScheme.success : colorScheme.foreground,
          ),
        ),
      ],
    );
  }
}

class _AnsweredLine extends StatelessWidget {
  const _AnsweredLine({
    required this.name,
    required this.answer,
    required this.onUndo,
  });

  final String name;
  final String answer;
  final VoidCallback onUndo;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Icon(Icons.check_rounded, size: 18, color: colorScheme.success),
        const SizedBox(width: 10),
        Expanded(
          child: Semantics(
            liveRegion: true,
            child: Text(
              '${_isolated(name)} · $answer',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14,
                color: colorScheme.mutedForeground,
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        _AnswerButton(
          label: context.l10n.recurringSuggestionUndo,
          subject: name,
          isPlain: true,
          onPressed: onUndo,
        ),
      ],
    );
  }
}

class _AnswerButton extends StatelessWidget {
  const _AnswerButton({
    required this.label,
    required this.subject,
    required this.onPressed,
    this.icon,
    this.isPlain = false,
  });

  final String label;

  /// What it is about, for screen readers: every card has the same buttons.
  final String subject;
  final VoidCallback onPressed;

  /// Shown instead of the label.
  final IconData? icon;
  final bool isPlain;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final color = icon == null
        ? colorScheme.primary
        : colorScheme.mutedForeground;
    return Semantics(
      button: true,
      label: '$label, $subject',
      excludeSemantics: true,
      onTap: onPressed,
      child: AdaptiveButton.child(
        onPressed: onPressed,
        useNative: false,
        style: AdaptiveButtonStyle.plain,
        borderRadius: BorderRadius.circular(100),
        // The pill is smaller than what can be tapped.
        minSize: const Size(0, 44),
        padding: EdgeInsets.zero,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: ShapeDecoration(
            color: isPlain ? null : color.withValues(alpha: 0.12),
            shape: const StadiumBorder(),
          ),
          child: icon == null
              ? Text(
                  label,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: color,
                  ),
                )
              : Icon(icon, size: 20, color: color),
        ),
      ),
    );
  }
}

class _BankPaymentCard extends StatelessWidget {
  const _BankPaymentCard({required this.open, required this.answered});

  final Widget open;
  final Widget? answered;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return MonekoTextScale(
      mode: MonekoTextScaling.constrained,
      child: Container(
        decoration: BoxDecoration(
          color: colorScheme.homeCardSurface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: colorScheme.homeCardBorder),
        ),
        child: _AnsweredSwitcher(
          open: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
            child: open,
          ),
          answered: answered == null
              ? null
              : Padding(
                  padding: const EdgeInsetsDirectional.only(start: 16, end: 4),
                  child: answered,
                ),
        ),
      ),
    );
  }
}

/// Folds an answered card into its one line, and back.
class _AnsweredSwitcher extends StatelessWidget {
  const _AnsweredSwitcher({required this.open, required this.answered});

  final Widget open;

  /// Null while it is open.
  final Widget? answered;

  @override
  Widget build(BuildContext context) {
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 220);
    return AnimatedSize(
      duration: duration,
      curve: Curves.easeInOut,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: duration,
        // The second tap of a double tap must not take the answer back.
        transitionBuilder: (child, animation) => AnimatedBuilder(
          animation: animation,
          builder: (context, child) =>
              IgnorePointer(ignoring: !animation.isCompleted, child: child),
          child: FadeTransition(opacity: animation, child: child),
        ),
        layoutBuilder: (current, previous) => Stack(
          alignment: Alignment.topCenter,
          clipBehavior: Clip.none,
          children: [
            // Only the one that stays gives the card its height.
            for (final child in previous)
              Positioned(top: 0, left: 0, right: 0, child: child),
            ?current,
          ],
        ),
        child: KeyedSubtree(
          key: ValueKey(answered != null),
          child: SizedBox(width: double.infinity, child: answered ?? open),
        ),
      ),
    );
  }
}

TextStyle _mutedStyle(BuildContext context) => TextStyle(
  fontSize: 13,
  color: Theme.of(context).colorScheme.mutedForeground,
);

/// Keeps a name in its own direction, whatever stands around it. Without that,
/// the day after a name in another script would leave its month.
String _isolated(String name) => '\u2068$name\u2069';

String _day(BuildContext context, DateTime date, DateTime today) =>
    formatLocalizedDate(context, date, includeYear: date.year != today.year);

/// One sum per currency.
String _amount(
  BuildContext context,
  bool isIncome,
  List<BankPaymentTotal> totals,
) => [
  for (final total in totals)
    '${amountSign(isIncome ? '+' : '-', context: context)}'
        '${formatCurrency(total.amountCents / 100, total.currency, context: context)}',
].join(' · ');
