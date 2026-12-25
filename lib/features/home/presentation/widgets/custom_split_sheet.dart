// Custom split configuration sheet
// Allows users to split expenses by amount, percentage, or shares
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show SchedulerPhase;

import 'package:moneko/features/households/domain/entities/expense_split.dart'
    as stored;
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/presentation/utils/space_default_split.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/utils/currency.dart';
import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:moneko/shared/widgets/moneko_input.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:moneko/shared/widgets/calculator_keypad.dart';

enum SplitType { equal, amount, percentage, shares }

class MemberSplit {
  final HouseholdMember member;
  double? amount;
  double? percentage;
  int? shares;
  bool includedInAmount;
  bool includedInPercentage;

  MemberSplit({
    required this.member,
    this.amount,
    this.percentage,
    this.shares,
    this.includedInAmount = true,
    this.includedInPercentage = true,
  });

  MemberSplit copyWith({
    double? amount,
    double? percentage,
    int? shares,
    bool? includedInAmount,
    bool? includedInPercentage,
  }) {
    return MemberSplit(
      member: member,
      amount: amount ?? this.amount,
      percentage: percentage ?? this.percentage,
      shares: shares ?? this.shares,
      includedInAmount: includedInAmount ?? this.includedInAmount,
      includedInPercentage: includedInPercentage ?? this.includedInPercentage,
    );
  }
}

/// The stored [split] as the editor shows it. Whoever joined the Space after
/// it was made has no part, and old rows can lack percentages or shares.
List<MemberSplit> storedMemberSplits(
  stored.ExpenseSplitGroup split,
  List<HouseholdMember> members,
) {
  final type = split.splitType.toJson();
  final lines = {
    for (final line in split.splitLines ?? const <stored.ExpenseSplitLine>[])
      line.userId: line,
  };
  return members.map((member) {
    final line = lines[member.userId];
    final amountCents = line?.amountCents ?? 0;

    var percentage = line?.percentage;
    if (type == 'percentage' && percentage == null) {
      percentage = split.totalAmountCents > 0
          ? (amountCents * 100.0) / split.totalAmountCents
          : 0.0;
    }

    var shares = line?.shares;
    if ((shares ?? 0) <= 0) shares = null;
    if (type == 'shares' && shares == null && amountCents > 0) shares = 1;

    final included = switch (type) {
      'equal' => line != null,
      'percentage' => (percentage ?? 0) > 0 || amountCents > 0,
      'shares' => (shares ?? 0) > 0 || amountCents > 0,
      _ => amountCents > 0,
    };
    return MemberSplit(
      member: member,
      amount: amountCents / 100.0,
      percentage: percentage,
      shares: shares,
      // Persist inclusion across type switches in the editor.
      includedInAmount: included,
      includedInPercentage: included,
    );
  }).toList();
}

/// The split the server gives an entry of [space] when nobody chose one, in
/// the values the editor shows. Null when the saved default cannot be read.
(SplitType, List<MemberSplit>)? spaceDefaultMemberSplits(
  Household space,
  List<HouseholdMember> members,
  double totalAmount,
) {
  final split = resolveSpaceDefaultSplit(
    memberIds: members.map((member) => member.userId),
    config: space.autoSplitConfig,
    totalCents: (totalAmount * 100).round(),
  );
  if (split == null) return null;
  final lines = {for (final line in split.lines) line.userId: line};
  return (
    switch (split.type) {
      stored.SplitType.percentage => SplitType.percentage,
      stored.SplitType.shares => SplitType.shares,
      // The editor shows equal parts as amounts.
      _ => SplitType.amount,
    },
    [
      for (final member in members)
        MemberSplit(
          member: member,
          amount: lines[member.userId]!.amountCents / 100,
          percentage: lines[member.userId]!.percentage,
          shares: lines[member.userId]!.shares,
          includedInAmount: lines[member.userId]!.amountCents > 0,
          includedInPercentage: (lines[member.userId]!.percentage ?? 0) > 0,
        ),
    ],
  );
}

List<MemberSplit> buildDefaultMemberSplits({
  required List<HouseholdMember> members,
  required double totalAmount,
}) {
  if (members.isEmpty) return <MemberSplit>[];
  final perMember = totalAmount / members.length;
  final percent = 100.0 / members.length;
  return members
      .map((member) => MemberSplit(
            member: member,
            amount: perMember,
            percentage: percent,
            shares: 1,
          ))
      .toList();
}

/// The [splits] in the same proportions for [newTotal]. They can add up to less
/// than [previousTotal]: someone who left the Space is not among them.
List<MemberSplit> rescaleAmountSplits({
  required List<MemberSplit> splits,
  required double previousTotal,
  required double newTotal,
}) {
  if (splits.isEmpty || newTotal <= 0) return splits;
  final included = splits.where((s) => s.includedInAmount).toList();
  if (included.isEmpty) return splits;
  final partsCents = included.fold<int>(
    0,
    (sum, split) => sum + ((split.amount ?? 0) * 100).round(),
  );
  if (previousTotal <= 0 || partsCents <= 0) {
    final amounts = _evenAmounts(
      newTotal,
      included.length,
      everyone: included.length == splits.length,
    ).iterator;
    return splits
        .map(
          (split) => split.copyWith(
            amount: split.includedInAmount && amounts.moveNext()
                ? amounts.current
                : 0,
          ),
        )
        .toList();
  }

  final newTotalCents = (newTotal * 100).round();
  final scaledCents = <int>[];
  for (final split in included) {
    final amountCents = ((split.amount ?? 0) * 100).round();
    final scaled = (amountCents * newTotalCents) / partsCents;
    scaledCents.add(scaled.round());
  }
  final sumScaled = scaledCents.fold<int>(0, (a, b) => a + b);
  final diff = newTotalCents - sumScaled;
  if (diff != 0 && scaledCents.isNotEmpty) {
    scaledCents[scaledCents.length - 1] += diff;
  }

  var includedIndex = 0;
  return splits.map((split) {
    if (!split.includedInAmount) {
      return split.copyWith(amount: 0);
    }
    final cents = scaledCents[includedIndex];
    includedIndex += 1;
    return split.copyWith(amount: cents / 100.0);
  }).toList();
}

/// [total] in equal parts. Shared by [everyone] the parts stay unrounded and
/// are saved as an equal split; otherwise they are whole cents, the first
/// ones taking what is left, so that they add up to the total.
List<double> _evenAmounts(double total, int count, {required bool everyone}) {
  if (everyone) return List.filled(count, total / count);
  final cents = (total * 100).round();
  final each = cents ~/ count;
  return List.generate(
    count,
    (index) => (each + (index < cents - each * count ? 1 : 0)) / 100,
  );
}

/// Whether the values of a split add up, as the server counts them: amounts to
/// the cent, percentages by [percentagesTotalHundred].
bool splitValuesAddUp({
  required SplitType type,
  required List<MemberSplit> splits,
  required double totalAmount,
}) {
  switch (type) {
    case SplitType.amount:
      final amounts = splits.map((split) => split.amount ?? 0).toList();
      final totalCents = (totalAmount * 100).round();
      // Equal amounts are saved as an equal split and may be unrounded.
      if (amounts.every((value) => (value - amounts.first).abs() < 0.000001)) {
        return (amounts.fold<double>(0, (a, b) => a + b) * 100).round() ==
            totalCents;
      }
      return amounts.fold<int>(0, (sum, value) => sum + (value * 100).round()) ==
          totalCents;
    case SplitType.percentage:
      final total = splits.fold<double>(
        0,
        (sum, split) => sum + (split.percentage ?? 0),
      );
      return percentagesTotalHundred(total);
    case SplitType.shares:
    case SplitType.equal:
      return true;
  }
}

/// Shows custom split configuration sheet
void showCustomSplitSheet({
  required BuildContext context,
  required List<HouseholdMember> members,
  required double totalAmount,
  required String currencySymbol,
  required Function(SplitType splitType, List<MemberSplit> splits) onSave,
  SplitType? initialSplitType,
  List<MemberSplit>? initialSplits,
  bool showEqualOption = false,
}) {
  SplitType? latestType;
  List<MemberSplit>? latestSplits;

  MonekoBottomSheet.show(
    context: context,
    title: context.l10n.splitExpense,
    isScrollControlled: true,
    onClose: () {
      if (latestType != null && latestSplits != null) {
        onSave(latestType!, latestSplits!);
      }
      Navigator.pop(context);
    },
    builder: (context) {
      return SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        child: CustomSplitEditor(
          members: members,
          totalAmount: totalAmount,
          currencySymbol: currencySymbol,
          initialSplitType: initialSplitType,
          initialSplits: initialSplits,
          showEqualOption: showEqualOption,
          onChanged: (type, splits) {
            latestType = type;
            latestSplits = splits;
          },
        ),
      );
    },
  );
}

/// Public, embeddable split editor used both inline and inside the bottom sheet
class CustomSplitEditor extends StatefulWidget {
  final List<HouseholdMember> members;
  final double totalAmount;
  final String currencySymbol;
  final void Function(SplitType splitType, List<MemberSplit> splits)? onChanged;

  /// The user changed the split or picked its type. [onChanged] also reports
  /// the equal values the editor starts with, which nobody chose.
  final VoidCallback? onEdited;
  final SplitType? initialSplitType;
  final List<MemberSplit>? initialSplits;
  final bool showEqualOption;
  final List<SplitType>? availableSplitTypes;

  /// The shares of an income are not owed to anyone.
  final bool isIncome;

  const CustomSplitEditor({
    super.key,
    required this.members,
    required this.totalAmount,
    required this.currencySymbol,
    this.onChanged,
    this.onEdited,
    this.initialSplitType,
    this.initialSplits,
    this.showEqualOption = false,
    this.availableSplitTypes,
    this.isIncome = false,
  });

  @override
  State<CustomSplitEditor> createState() => _CustomSplitEditorState();
}

class GroupSplitEditorSection extends StatelessWidget {
  final List<HouseholdMember> members;
  final String? selectedPayerUserId;
  final ValueChanged<String?> onPayerChanged;
  final double totalAmount;
  final String currencySymbol;
  final SplitType? initialSplitType;
  final List<MemberSplit>? initialSplits;
  final bool showEqualOption;
  final void Function(SplitType splitType, List<MemberSplit> splits)
      onSplitChanged;

  /// See [CustomSplitEditor.onEdited].
  final VoidCallback? onSplitEdited;
  final bool showNotYetSplitBanner;
  final String? notYetSplitMessage;
  final Key? splitEditorKey;
  final bool showSplitEditor;
  final VoidCallback? onCreateSplit;
  final bool isIncome;

  /// Shows that nobody is known to have paid, instead of the first member.
  final bool isPayerUnknown;

  const GroupSplitEditorSection({
    super.key,
    required this.members,
    required this.selectedPayerUserId,
    required this.onPayerChanged,
    required this.totalAmount,
    required this.currencySymbol,
    required this.initialSplitType,
    required this.initialSplits,
    this.showEqualOption = false,
    required this.onSplitChanged,
    this.onSplitEdited,
    this.showNotYetSplitBanner = false,
    this.notYetSplitMessage,
    this.splitEditorKey,
    this.showSplitEditor = true,
    this.onCreateSplit,
    this.isIncome = false,
    this.isPayerUnknown = false,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final selectedPayerIsCurrent =
        members.any((member) => member.userId == selectedPayerUserId);
    final hasHistoricalPayer =
        selectedPayerUserId != null && !selectedPayerIsCurrent;
    final effectivePayerId = selectedPayerIsCurrent || hasHistoricalPayer
        ? selectedPayerUserId
        : (members.isNotEmpty && !isPayerUnknown ? members.first.userId : null);

    return MonekoInput(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        children: [
          if (showSplitEditor &&
              showNotYetSplitBanner &&
              (notYetSplitMessage ?? '').isNotEmpty)
            Container(
              margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colorScheme.primary.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.info_outline,
                    color: colorScheme.primary,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      notYetSplitMessage!,
                      style: TextStyle(
                        fontSize: 14,
                        color: colorScheme.primary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            child: showSplitEditor
                ? Column(
                    key: const ValueKey('split_editor'),
                    children: [
                      // "Who Paid" Row
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                isIncome
                                    ? context.l10n.whoReceived
                                    : context.l10n.whoPaid,
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w500,
                                  color: colorScheme.onSurface,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              flex: 2,
                              child: MonekoInput(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 6,
                                ),
                                borderRadius: BorderRadius.circular(8),
                                child: DropdownButtonHideUnderline(
                                  child: DropdownButton<String>(
                                    value: effectivePayerId,
                                    hint: isPayerUnknown
                                        ? Text(context.l10n.unknownMember)
                                        : null,
                                    isDense: true,
                                    isExpanded: true,
                                    icon: Icon(
                                      Icons.keyboard_arrow_down_rounded,
                                      color: colorScheme.onSurface
                                          .withValues(alpha: 0.5),
                                      size: 20,
                                    ),
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w500,
                                      color: colorScheme.onSurface,
                                    ),
                                    items: [
                                      if (hasHistoricalPayer)
                                        DropdownMenuItem<String>(
                                          value: selectedPayerUserId,
                                          child: Text(
                                            context.l10n.unknownMember,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ...members.map(
                                        (m) => DropdownMenuItem<String>(
                                          value: m.userId,
                                          child: Text(
                                            m.userName ??
                                                m.userEmail ??
                                                context.l10n.member,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ),
                                    ],
                                    onChanged: onPayerChanged,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Divider(
                        height: 1,
                        thickness: 0.5,
                        indent: 16,
                        endIndent: 16,
                      ),
                      const SizedBox(height: 16),
                      CustomSplitEditor(
                        key: splitEditorKey,
                        members: members,
                        totalAmount: totalAmount,
                        currencySymbol: currencySymbol,
                        initialSplitType: initialSplitType,
                        initialSplits: initialSplits,
                        showEqualOption: showEqualOption,
                        onChanged: onSplitChanged,
                        onEdited: onSplitEdited,
                        isIncome: isIncome,
                      ),
                    ],
                  )
                : _UnsplitInvitation(
                    key: const ValueKey('create_split_action'),
                    message: notYetSplitMessage,
                    onCreateSplit: onCreateSplit,
                  ),
          ),
        ],
      ),
    );
  }
}

/// Merged "not yet split" banner + create-split action. Reuses the same
/// visual language as the info banner above (primary-tinted surface, info
/// icon, primary text) and folds the create-split call-to-action in so the
/// unsplit state reads as one cohesive invitation instead of a banner plus
/// a floating text button.
class _UnsplitInvitation extends StatelessWidget {
  const _UnsplitInvitation({super.key, this.message, this.onCreateSplit});

  final String? message;
  final VoidCallback? onCreateSplit;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final hasMessage = (message ?? '').isNotEmpty;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: colorScheme.primary.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (hasMessage)
              Row(
                children: [
                  Icon(
                    Icons.info_outline,
                    color: colorScheme.primary,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      message!,
                      style: TextStyle(
                        fontSize: 14,
                        color: colorScheme.primary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            Padding(
              padding: EdgeInsets.only(top: hasMessage ? 10 : 0),
              child: Center(
                child: FilledButton(
                  onPressed: onCreateSplit,
                  style: FilledButton.styleFrom(
                    backgroundColor: colorScheme.primary,
                    foregroundColor: colorScheme.onPrimary,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 10,
                    ),
                    minimumSize: const Size(0, 40),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    textStyle: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  child: Text(l10n.createSplit),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CustomSplitEditorState extends State<CustomSplitEditor> {
  late SplitType _selectedType;
  late List<MemberSplit> _memberSplits;
  late List<TextEditingController> _controllers;
  String? _validationError;
  bool _isUpdatingProgrammatically = false;

  /// Members whose amount or percentage the user typed. Typing another
  /// member's value changes only the members that are not in here.
  final Set<String> _typedAmountUserIds = <String>{};
  final Set<String> _typedPercentageUserIds = <String>{};

  List<SplitType> get _availableSplitTypes {
    final configured = widget.availableSplitTypes;
    if (configured != null && configured.isNotEmpty) {
      return configured;
    }

    return <SplitType>[
      if (widget.showEqualOption) SplitType.equal,
      SplitType.amount,
      SplitType.percentage,
      SplitType.shares,
    ];
  }

  @override
  void initState() {
    super.initState();
    // Initialize with provided values or defaults
    final preferredInitialType = widget.initialSplitType ??
        (widget.showEqualOption ? SplitType.equal : SplitType.amount);
    _selectedType = _availableSplitTypes.contains(preferredInitialType)
        ? preferredInitialType
        : _availableSplitTypes.first;

    if (widget.initialSplits != null && widget.initialSplits!.isNotEmpty) {
      // Use provided initial splits
      _initializeSplitsFromInitial();
    } else {
      // Initialize with default equal splits
      _initializeSplits();
    }

    _initializeControllers();
    // notify parent with initial state after first frame
    WidgetsBinding.instance.addPostFrameCallback((_) => _queueNotify());
  }

  @override
  void didUpdateWidget(covariant CustomSplitEditor oldWidget) {
    super.didUpdateWidget(oldWidget);

    final membersChanged = _membersChanged(oldWidget.members, widget.members);
    final totalChanged = oldWidget.totalAmount != widget.totalAmount;
    final splitTypeChanged = widget.initialSplitType != null &&
        widget.initialSplitType != _selectedType &&
        widget.initialSplitType != oldWidget.initialSplitType;
    final availableTypesChanged =
        widget.availableSplitTypes != oldWidget.availableSplitTypes;
    // When initialSplits become available AFTER the widget was first
    // built (e.g. loaded asynchronously from the backend for recurring
    // expenses), we must re-initialize from those splits instead of
    // keeping the default equal splits.
    final initialSplitsBecameAvailable =
        (oldWidget.initialSplits == null || oldWidget.initialSplits!.isEmpty) &&
            (widget.initialSplits != null && widget.initialSplits!.isNotEmpty);

    if (initialSplitsBecameAvailable) {
      for (final controller in _controllers) {
        controller.dispose();
      }
      _initializeSplitsFromInitial();
      _initializeControllers();
      _typedAmountUserIds.clear();
      _typedPercentageUserIds.clear();
      _validationError = null;
      _validate();
      _queueNotify();
      return;
    }

    if (membersChanged ||
        totalChanged ||
        splitTypeChanged ||
        availableTypesChanged) {
      _reconcileSplits(
        splitTypeChanged: splitTypeChanged,
        previousTotalAmount: oldWidget.totalAmount,
        totalChanged: totalChanged,
        availableTypesChanged: availableTypesChanged,
      );
    }
  }

  @override
  void dispose() {
    for (var controller in _controllers) {
      controller.dispose();
    }
    super.dispose();
  }

  void _initializeSplits() {
    _memberSplits = buildDefaultMemberSplits(
      members: widget.members,
      totalAmount: widget.totalAmount,
    );
  }

  void _initializeControllers() {
    _controllers = List.generate(
      _memberSplits.length,
      (index) => TextEditingController(text: _getFormattedValue(index)),
    );
  }

  bool _membersChanged(
      List<HouseholdMember> previous, List<HouseholdMember> current) {
    if (previous.length != current.length) return true;

    final previousIds = previous.map((m) => m.userId).toList();
    final currentIds = current.map((m) => m.userId).toList();

    return !listEquals(previousIds, currentIds);
  }

  void _reconcileSplits({
    required bool splitTypeChanged,
    required double previousTotalAmount,
    required bool totalChanged,
    required bool availableTypesChanged,
  }) {
    final existingByUserId = {
      for (final split in _memberSplits) split.member.userId: split,
    };
    final defaultsByUserId = {
      for (final split in buildDefaultMemberSplits(
        members: widget.members,
        totalAmount: widget.totalAmount,
      ))
        split.member.userId: split,
    };

    var updatedSplits = widget.members.map((member) {
      final existing = existingByUserId[member.userId];
      if (existing != null) {
        return MemberSplit(
          member: member,
          amount: existing.amount,
          percentage: existing.percentage,
          shares: existing.shares,
          includedInAmount: existing.includedInAmount,
          includedInPercentage: existing.includedInPercentage,
        );
      }

      final fallback = defaultsByUserId[member.userId];
      return MemberSplit(
        member: member,
        amount: fallback?.amount ?? 0,
        percentage: fallback?.percentage ?? 0,
        shares: fallback?.shares ?? 1,
        includedInAmount: fallback?.includedInAmount ?? true,
        includedInPercentage: fallback?.includedInPercentage ?? true,
      );
    }).toList();

    final memberIds = {for (final member in widget.members) member.userId};
    _typedAmountUserIds.retainAll(memberIds);
    _typedPercentageUserIds.retainAll(memberIds);
    if (totalChanged && _selectedType == SplitType.amount) {
      // Without a previous total the amounts are split evenly again.
      if (previousTotalAmount <= 0) _typedAmountUserIds.clear();
      updatedSplits = rescaleAmountSplits(
        splits: updatedSplits,
        previousTotal: previousTotalAmount,
        newTotal: widget.totalAmount,
      );
    }

    for (final controller in _controllers) {
      controller.dispose();
    }

    setState(() {
      if (availableTypesChanged &&
          !_availableSplitTypes.contains(_selectedType)) {
        _selectedType = _availableSplitTypes.first;
      } else if (splitTypeChanged &&
          widget.initialSplitType != null &&
          _availableSplitTypes.contains(widget.initialSplitType!)) {
        _selectedType = widget.initialSplitType!;
      }
      _memberSplits = updatedSplits;
      _initializeControllers();
      _validationError = null;
    });

    _validate();
    _queueNotify();
  }

  void _initializeSplitsFromInitial() {
    if (widget.members.isEmpty) {
      _memberSplits = <MemberSplit>[];
      return;
    }

    final Map<String?, MemberSplit> byUserId = {
      for (final split in widget.initialSplits!) split.member.userId: split,
    };
    final defaultsByUserId = {
      for (final split in buildDefaultMemberSplits(
        members: widget.members,
        totalAmount: widget.totalAmount,
      ))
        split.member.userId: split,
    };

    _memberSplits = widget.members.map((member) {
      final existing = byUserId[member.userId];
      if (existing != null) {
        return MemberSplit(
          member: member,
          amount: existing.amount,
          percentage: existing.percentage,
          shares: existing.shares,
          includedInAmount: existing.includedInAmount,
          includedInPercentage: existing.includedInPercentage,
        );
      }

      // Fallback for new members that have no existing split line
      final fallback = defaultsByUserId[member.userId];
      return MemberSplit(
        member: member,
        amount: fallback?.amount ?? 0,
        percentage: fallback?.percentage ?? 0,
        shares: fallback?.shares ?? 1,
        includedInAmount: fallback?.includedInAmount ?? true,
        includedInPercentage: fallback?.includedInPercentage ?? true,
      );
    }).toList();
  }

  /// With the decimals the server saves: 33.33, but 50.0.
  String _percentageText(double value) {
    final text = value.toStringAsFixed(2);
    return text.endsWith('0') ? text.substring(0, text.length - 1) : text;
  }

  String _getFormattedValue(int index) {
    // Guard against out-of-bounds access
    if (index < 0 || index >= _memberSplits.length) {
      return '0.00';
    }
    final split = _memberSplits[index];
    switch (_selectedType) {
      case SplitType.amount:
        return split.amount?.toStringAsFixed(2) ?? '0.00';
      case SplitType.percentage:
        return _percentageText(split.percentage ?? 0);
      case SplitType.shares:
        // `shares` must be > 0 when present (DB constraint); treat null as excluded (0).
        return split.shares?.toString() ?? '0';
      case SplitType.equal:
        return '';
    }
  }

  void _updateControllerText(int index, String newText) {
    // Guard against out-of-bounds access
    if (index < 0 || index >= _controllers.length) return;
    if (_controllers[index].text != newText) {
      _isUpdatingProgrammatically = true;
      _controllers[index].text = newText;
      _isUpdatingProgrammatically = false;
    }
  }

  void _handleValueChange(int index, String text) {
    if (_isUpdatingProgrammatically) return;
    // Guard against out-of-bounds access
    if (index < 0 || index >= _memberSplits.length) return;
    widget.onEdited?.call();

    double? parsedDouble;
    int? parsedInt;

    switch (_selectedType) {
      case SplitType.amount:
        parsedDouble = double.tryParse(text);
        if (parsedDouble != null && parsedDouble < 0) {
          parsedDouble = 0; // clamp negatives
        }
        _typedAmountUserIds.add(_memberSplits[index].member.userId);
        if (parsedDouble != null && parsedDouble > widget.totalAmount) {
          // Exceeds total - show error, don't auto-adjust
          setState(() {
            _memberSplits[index].amount = parsedDouble;
          });
          _validate();
          _queueNotify();
          return;
        }
        _memberSplits[index].amount = parsedDouble ?? 0;
        _autoAdjustOthers(index, SplitType.amount);
        break;

      case SplitType.percentage:
        parsedDouble = double.tryParse(text);
        if (parsedDouble != null && parsedDouble < 0) {
          parsedDouble = 0; // clamp negatives
        }
        _typedPercentageUserIds.add(_memberSplits[index].member.userId);
        if (parsedDouble != null && parsedDouble > 100) {
          // Exceeds 100% - show error, don't auto-adjust
          setState(() {
            _memberSplits[index].percentage = parsedDouble;
          });
          _validate();
          _queueNotify();
          return;
        }
        _memberSplits[index].percentage = parsedDouble ?? 0;
        _autoAdjustOthers(index, SplitType.percentage);
        break;

      case SplitType.shares:
        parsedInt = int.tryParse(text);
        final normalizedShares =
            parsedInt != null && parsedInt > 0 ? parsedInt : null;
        setState(() {
          _memberSplits[index].shares = normalizedShares;
        });
        _validate();
        _queueNotify();
        break;

      case SplitType.equal:
        break;
    }
  }

  void _autoAdjustOthers(int editedIndex, SplitType type) {
    // Guard: use _memberSplits.length to match internal state, not widget.members.length
    if (_memberSplits.isEmpty ||
        editedIndex < 0 ||
        editedIndex >= _memberSplits.length) {
      _validate();
      _queueNotify();
      return;
    }
    final allIndices = List.generate(_memberSplits.length, (i) => i);

    switch (type) {
      case SplitType.amount:
        if (!_memberSplits[editedIndex].includedInAmount) {
          _validate();
          _queueNotify();
          return;
        }
        final otherIndices = allIndices
            .where((i) => i != editedIndex && _memberSplits[i].includedInAmount)
            .toList();
        if (otherIndices.isEmpty) {
          setState(() {
            _memberSplits[editedIndex].amount = widget.totalAmount;
            _updateControllerText(
                editedIndex, widget.totalAmount.toStringAsFixed(2));
          });
          _validate();
          _queueNotify();
          return;
        }
        // Typed amounts stay as they are: the members nobody typed yet share
        // what is left. When all were typed, the message says what is wrong.
        final untypedIndices = otherIndices
            .where((i) =>
                !_typedAmountUserIds.contains(_memberSplits[i].member.userId))
            .toList();
        if (untypedIndices.isEmpty) break;
        final typedCents = allIndices
            .where((i) =>
                _memberSplits[i].includedInAmount &&
                !untypedIndices.contains(i))
            .fold<int>(
                0,
                (sum, i) =>
                    sum + ((_memberSplits[i].amount ?? 0) * 100).round());
        final restCents = (widget.totalAmount * 100).round() - typedCents;
        final amounts = _evenAmounts(
          restCents > 0 ? restCents / 100 : 0,
          untypedIndices.length,
          everyone: false,
        );
        setState(() {
          for (var k = 0; k < untypedIndices.length; k++) {
            _memberSplits[untypedIndices[k]].amount = amounts[k];
            _updateControllerText(
                untypedIndices[k], amounts[k].toStringAsFixed(2));
          }
        });
        break;

      case SplitType.percentage:
        if (!_memberSplits[editedIndex].includedInPercentage) {
          _validate();
          _queueNotify();
          return;
        }
        final otherIndicesPct = allIndices
            .where((i) =>
                i != editedIndex && _memberSplits[i].includedInPercentage)
            .toList();
        if (otherIndicesPct.isEmpty) {
          setState(() {
            _memberSplits[editedIndex].percentage = 100;
            _updateControllerText(editedIndex, _percentageText(100));
          });
          _validate();
          _queueNotify();
          return;
        }
        final untypedIndicesPct = otherIndicesPct
            .where((i) => !_typedPercentageUserIds
                .contains(_memberSplits[i].member.userId))
            .toList();
        if (untypedIndicesPct.isEmpty) break;
        final typedPercentage = allIndices
            .where((i) =>
                _memberSplits[i].includedInPercentage &&
                !untypedIndicesPct.contains(i))
            .fold<double>(
                0, (sum, i) => sum + (_memberSplits[i].percentage ?? 0));
        final remaining = 100 - typedPercentage;
        final perOther =
            (remaining > 0 ? remaining : 0) / untypedIndicesPct.length;
        setState(() {
          for (var i in untypedIndicesPct) {
            _memberSplits[i].percentage = perOther;
            _updateControllerText(i, _percentageText(perOther));
          }
        });
        break;

      case SplitType.shares:
      case SplitType.equal:
        // No auto-adjustment for shares or equal
        setState(() {});
        break;
    }

    _validate();
    _queueNotify();
  }

  List<int> _includedIndicesForType(SplitType type) {
    // Use _memberSplits.length to match internal state, not widget.members.length
    final length = _memberSplits.length;
    switch (type) {
      case SplitType.amount:
        return List.generate(length, (i) => i)
            .where((i) => _memberSplits[i].includedInAmount)
            .toList();
      case SplitType.percentage:
        return List.generate(length, (i) => i)
            .where((i) => _memberSplits[i].includedInPercentage)
            .toList();
      case SplitType.shares:
        return List.generate(length, (i) => i)
            .where((i) => (_memberSplits[i].shares ?? 0) > 0)
            .toList();
      case SplitType.equal:
        return List.generate(length, (i) => i);
    }
  }

  void _redistributeAmongIncluded(SplitType type) {
    final included = _includedIndicesForType(type);
    // Everyone gets an even part again, so nothing shown was typed.
    if (type == SplitType.amount) _typedAmountUserIds.clear();
    if (type == SplitType.percentage) _typedPercentageUserIds.clear();
    if (type == SplitType.amount) {
      if (included.isEmpty) {
        setState(() {
          for (var i = 0; i < _memberSplits.length; i++) {
            _memberSplits[i].amount = 0;
            _updateControllerText(i, 0.toStringAsFixed(2));
          }
        });
        _validate();
        _queueNotify();
        return;
      }
      if (included.length == 1) {
        final only = included.first;
        setState(() {
          for (var i = 0; i < _memberSplits.length; i++) {
            _memberSplits[i].amount = i == only ? widget.totalAmount : 0;
            _updateControllerText(
                i, (_memberSplits[i].amount ?? 0).toStringAsFixed(2));
          }
        });
        _validate();
        _queueNotify();
        return;
      }
      final amounts = _evenAmounts(
        widget.totalAmount,
        included.length,
        everyone: included.length == _memberSplits.length,
      );
      setState(() {
        for (int k = 0; k < included.length; k++) {
          _memberSplits[included[k]].amount = amounts[k];
        }
        for (int i = 0; i < _memberSplits.length; i++) {
          if (!included.contains(i)) {
            _memberSplits[i].amount = 0;
          }
          _updateControllerText(
              i, (_memberSplits[i].amount ?? 0).toStringAsFixed(2));
        }
      });
    } else if (type == SplitType.percentage) {
      if (included.isEmpty) {
        setState(() {
          for (var i = 0; i < _memberSplits.length; i++) {
            _memberSplits[i].percentage = 0;
            _updateControllerText(i, _percentageText(0));
          }
        });
        _validate();
        _queueNotify();
        return;
      }
      if (included.length == 1) {
        final only = included.first;
        setState(() {
          for (var i = 0; i < _memberSplits.length; i++) {
            _memberSplits[i].percentage = i == only ? 100.0 : 0.0;
            _updateControllerText(
                i, _percentageText(_memberSplits[i].percentage ?? 0));
          }
        });
        _validate();
        _queueNotify();
        return;
      }
      final per = 100.0 / included.length;
      double sumOthers = 0;
      setState(() {
        for (int k = 0; k < included.length; k++) {
          final idx = included[k];
          if (k < included.length - 1) {
            _memberSplits[idx].percentage = per;
            sumOthers += per;
          } else {
            _memberSplits[idx].percentage = 100.0 - sumOthers;
          }
        }
        for (int i = 0; i < _memberSplits.length; i++) {
          if (!included.contains(i)) {
            _memberSplits[i].percentage = 0;
          }
          _updateControllerText(
              i, _percentageText(_memberSplits[i].percentage ?? 0));
        }
      });
    }
    _validate();
    _queueNotify();
  }

  bool _isMemberIncludedAt(int index) {
    // Guard against out-of-bounds access
    if (index < 0 || index >= _memberSplits.length) return false;
    switch (_selectedType) {
      case SplitType.amount:
        return _memberSplits[index].includedInAmount;
      case SplitType.percentage:
        return _memberSplits[index].includedInPercentage;
      case SplitType.shares:
        return (_memberSplits[index].shares ?? 0) > 0;
      case SplitType.equal:
        return true;
    }
  }

  void _setMemberIncludedAt(int index, bool included) {
    // Guard against out-of-bounds access
    if (index < 0 || index >= _memberSplits.length) return;
    widget.onEdited?.call();
    switch (_selectedType) {
      case SplitType.amount:
        setState(() {
          _memberSplits[index].includedInAmount = included;
          if (!included) {
            _memberSplits[index].amount = 0;
            _updateControllerText(index, 0.toStringAsFixed(2));
          }
        });
        _redistributeAmongIncluded(SplitType.amount);
        break;
      case SplitType.percentage:
        setState(() {
          _memberSplits[index].includedInPercentage = included;
          if (!included) {
            _memberSplits[index].percentage = 0;
            _updateControllerText(index, _percentageText(0));
          }
        });
        _redistributeAmongIncluded(SplitType.percentage);
        break;
      case SplitType.shares:
        setState(() {
          final nextIncluded = included;
          final currentShares = _memberSplits[index].shares;
          _memberSplits[index].shares =
              nextIncluded ? (currentShares ?? 1) : null;
          _updateControllerText(
              index, (_memberSplits[index].shares ?? 0).toString());
        });
        _validate();
        _queueNotify();
        break;
      case SplitType.equal:
        break;
    }
  }

  void _validate() {
    String? error;

    // Validate based on split type
    switch (_selectedType) {
      case SplitType.equal:
        // No validation needed for equal splits
        break;

      case SplitType.amount:
        final includedCountAmt =
            _memberSplits.where((s) => s.includedInAmount).length;
        if (includedCountAmt == 0) {
          error = context.l10n.atLeastOneMember;
          break;
        }
        if (!splitValuesAddUp(
          type: _selectedType,
          splits: _memberSplits,
          totalAmount: widget.totalAmount,
        )) {
          error = context.l10n.splitAmountsMustEqual(
            widget.currencySymbol,
            widget.totalAmount.toStringAsFixed(2),
            widget.currencySymbol,
          );
        }
        break;

      case SplitType.percentage:
        final includedCountPct =
            _memberSplits.where((s) => s.includedInPercentage).length;
        if (includedCountPct == 0) {
          error = context.l10n.atLeastOneMember;
          break;
        }
        if (!splitValuesAddUp(
          type: _selectedType,
          splits: _memberSplits,
          totalAmount: widget.totalAmount,
        )) {
          error = context.l10n.percentagesMustTotal100;
        }
        break;

      case SplitType.shares:
        final totalShares =
            _memberSplits.fold<int>(0, (sum, s) => sum + (s.shares ?? 0));
        if (totalShares <= 0) {
          error = context.l10n.memberMustHaveShare;
        }
        break;
    }
    setState(() => _validationError = error);
  }

  /// The form learns of a change at once: the next tap can save it. A change
  /// that comes with a rebuild of the form is told right after that frame.
  void _queueNotify() {
    void notify() => widget.onChanged
        ?.call(_selectedType, List<MemberSplit>.from(_memberSplits));

    final scheduler = WidgetsBinding.instance;
    if (scheduler.schedulerPhase != SchedulerPhase.persistentCallbacks) {
      notify();
      return;
    }
    scheduler.addPostFrameCallback((_) {
      if (mounted) notify();
    });
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Material(
      color: colorScheme.surface.withValues(alpha: 0.0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Entire split sheet with grey background
          Column(
            children: [
              // Split Type Selector - Modern Segmented Style
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: _availableSplitTypes
                      .map(
                        (type) => Expanded(
                          child: _buildTypeChip(
                            colorScheme,
                            _splitTypeLabel(context, type),
                            type,
                          ),
                        ),
                      )
                      .toList(growable: false),
                ),
              ),

              const SizedBox(height: 24),

              // Member List
              MonekoInput(
                child: ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  padding: EdgeInsets.zero,
                  itemCount: _memberSplits.length,
                  separatorBuilder: (context, index) => Divider(
                      height: 1,
                      thickness: 0.5,
                      indent: 16,
                      color: colorScheme.outline.withValues(alpha: 0.1)),
                  itemBuilder: (context, index) {
                    return _buildMemberRow(colorScheme, index);
                  },
                ),
              ),
            ],
          ),

          // Validation Error
          if (_validationError != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colorScheme.destructive.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                      color: colorScheme.destructive.withValues(alpha: 0.3)),
                ),
                child: Row(
                  children: [
                    Icon(Icons.error_outline,
                        color: colorScheme.destructive, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _validationError!,
                        style: TextStyle(
                          fontSize: 13,
                          color: colorScheme.destructive,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTypeChip(ColorScheme colorScheme, String label, SplitType type) {
    final isSelected = _selectedType == type;
    return GestureDetector(
      onTap: () {
        widget.onEdited?.call();
        setState(() {
          final previousType = _selectedType;
          _selectedType = type;
          _ensureValuesInitializedForType(
              nextType: type, previousType: previousType);
          // Update all controllers with new formatted values when type changes
          for (int i = 0; i < _controllers.length; i++) {
            _updateControllerText(i, _getFormattedValue(i));
          }
        });
        _validate();
        _queueNotify();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: isSelected
              ? colorScheme.primary.withValues(alpha: 0.1)
              : colorScheme.surface.withValues(alpha: 0.0),
          borderRadius: BorderRadius.circular(8),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
            color: isSelected
                ? colorScheme.primary
                : colorScheme.onSurface.withValues(alpha: 0.6),
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }

  String _splitTypeLabel(BuildContext context, SplitType type) {
    return switch (type) {
      SplitType.equal => context.l10n.equal,
      SplitType.amount => context.l10n.amount,
      SplitType.percentage => context.l10n.percent,
      SplitType.shares => context.l10n.splitShare,
    };
  }

  void _ensureValuesInitializedForType({
    required SplitType nextType,
    required SplitType previousType,
  }) {
    if (_memberSplits.isEmpty) return;

    switch (nextType) {
      case SplitType.percentage:
        final hasAnyPercentage =
            _memberSplits.any((s) => (s.percentage ?? 0) > 0);
        if (hasAnyPercentage) return;
        _typedPercentageUserIds.clear();

        final included = () {
          if (previousType == SplitType.amount) {
            return List<int>.generate(_memberSplits.length, (i) => i)
                .where((i) => _memberSplits[i].includedInAmount)
                .toList();
          }
          if (previousType == SplitType.shares) {
            return List<int>.generate(_memberSplits.length, (i) => i)
                .where((i) => (_memberSplits[i].shares ?? 0) > 0)
                .toList();
          }
          return List<int>.generate(_memberSplits.length, (i) => i)
              .where((i) => _memberSplits[i].includedInPercentage)
              .toList();
        }();

        final effectiveIncluded = included.isNotEmpty
            ? included
            : List<int>.generate(_memberSplits.length, (i) => i);

        for (int i = 0; i < _memberSplits.length; i++) {
          _memberSplits[i].includedInPercentage = effectiveIncluded.contains(i);
        }

        // Distribute percentages exactly using basis points (2 decimals).
        const totalBasisPoints = 10000; // 100.00%
        final per = totalBasisPoints ~/ effectiveIncluded.length;
        var remainder = totalBasisPoints - per * effectiveIncluded.length;

        for (int k = 0; k < effectiveIncluded.length; k++) {
          final idx = effectiveIncluded[k];
          final add = remainder > 0 ? 1 : 0;
          if (remainder > 0) remainder--;
          final basisPoints = per + add;
          _memberSplits[idx].percentage = basisPoints / 100.0;
        }

        for (int i = 0; i < _memberSplits.length; i++) {
          if (!effectiveIncluded.contains(i)) {
            _memberSplits[i].percentage = 0;
          }
        }
        break;

      case SplitType.shares:
        final hasAnyShares = _memberSplits.any((s) => (s.shares ?? 0) > 0);
        if (hasAnyShares) return;

        final included = () {
          if (previousType == SplitType.amount) {
            return List<int>.generate(_memberSplits.length, (i) => i)
                .where((i) => _memberSplits[i].includedInAmount)
                .toList();
          }
          if (previousType == SplitType.percentage) {
            return List<int>.generate(_memberSplits.length, (i) => i)
                .where((i) => _memberSplits[i].includedInPercentage)
                .toList();
          }
          return <int>[];
        }();

        final effectiveIncluded = included.isNotEmpty
            ? included
            : List<int>.generate(_memberSplits.length, (i) => i);

        for (int i = 0; i < _memberSplits.length; i++) {
          _memberSplits[i].shares = effectiveIncluded.contains(i) ? 1 : null;
        }
        break;

      case SplitType.amount:
      case SplitType.equal:
        // No-op: amount values are initialized at creation time, and equal has no per-member values.
        break;
    }
  }

  Widget _buildMemberRow(ColorScheme colorScheme, int index) {
    // Guard against out-of-bounds access
    if (index < 0 || index >= _memberSplits.length) {
      return const SizedBox.shrink();
    }
    final memberSplit = _memberSplits[index];
    final member = memberSplit.member;
    final showCheckbox = _selectedType == SplitType.shares ||
        _selectedType == SplitType.amount ||
        _selectedType == SplitType.percentage;
    final isIncluded = _isMemberIncludedAt(index);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
      child: Row(
        children: [
          // More rounded checkbox
          if (showCheckbox)
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: AdaptiveCheckbox(
                value: isIncluded,
                onChanged: (value) {
                  _setMemberIncludedAt(index, value ?? false);
                },
              ),
            ),

          // Member Info (no avatar per mockup)
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  member.userName ?? member.userEmail ?? context.l10n.member,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: colorScheme.foreground,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                if (_selectedType != SplitType.equal)
                  Text(
                    _getOweText(index),
                    style: TextStyle(
                      fontSize: 13,
                      color: colorScheme.mutedForeground,
                    ),
                  ),
              ],
            ),
          ),

          const SizedBox(width: 12),

          // Split Input
          if (_selectedType == SplitType.equal)
            Text(
              '${widget.currencySymbol}${widget.members.isNotEmpty ? formatAmount(widget.totalAmount / widget.members.length) : '0'}',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: colorScheme.foreground,
              ),
            )
          else
            SizedBox(
              width: 100,
              child: _buildSplitInput(colorScheme, index, enabled: isIncluded),
            ),
        ],
      ),
    );
  }

  Widget _buildSplitInput(ColorScheme colorScheme, int index,
      {bool enabled = true}) {
    // Guard against out-of-bounds access
    if (index < 0 || index >= _controllers.length) {
      return const SizedBox.shrink();
    }
    return Builder(
      builder: (context) => GestureDetector(
        onTap: !enabled
            ? null
            : () async {
                final value = await showCalculatorKeypadSheet(
                  context: context,
                  initialValue: _controllers[index].text,
                );
                if (value != null) {
                  _controllers[index].text = value;
                  _handleValueChange(index, value);
                }
              },
        child: AbsorbPointer(
          child: TextField(
            controller: _controllers[index],
            textInputAction: TextInputAction.done,
            textAlign: TextAlign.right,
            enabled: enabled,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: enabled
                  ? colorScheme.foreground
                  : colorScheme.mutedForeground.withValues(alpha: 0.4),
            ),
            decoration: InputDecoration(
              isDense: true,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              filled: true,
              fillColor: enabled
                  ? colorScheme.surfaceContainerHighest.withValues(alpha: 0.5)
                  : colorScheme.surfaceContainerHighest.withValues(alpha: 0.2),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide.none,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide.none,
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: colorScheme.primary, width: 1),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// What each row is saved with, in cents: the server allocates in the order
  /// of the user IDs and saves the same value for everyone as equal parts.
  List<int> _savedCents() {
    final values = [
      for (final split in _memberSplits)
        switch (_selectedType) {
          SplitType.equal => 1.0,
          SplitType.amount => split.amount ?? 0,
          SplitType.percentage => split.percentage ?? 0,
          SplitType.shares => (split.shares ?? 0).toDouble(),
        },
    ];
    final totalCents = (widget.totalAmount * 100).round();
    final isEqual = values.first > 0 &&
        values.every((value) => (value - values.first).abs() < 0.000001);
    final addsUp = splitValuesAddUp(
      type: _selectedType,
      splits: _memberSplits,
      totalAmount: widget.totalAmount,
    );
    if (!addsUp || (_selectedType == SplitType.amount && !isEqual)) {
      return [
        for (final value in values)
          _selectedType == SplitType.amount
              ? (value * 100).round()
              : (totalCents * value / 100).round(),
      ];
    }
    final order = List.generate(values.length, (index) => index)
      ..sort(
        (a, b) => _memberSplits[a]
            .member
            .userId
            .compareTo(_memberSplits[b].member.userId),
      );
    final cents = isEqual
        ? equalSplitCents(totalCents, values.length)
        : allocateCentsByWeights(
            totalCents,
            [for (final index in order) values[index]],
          );
    final saved = List.filled(values.length, 0);
    for (final (position, index) in order.indexed) {
      saved[index] = cents[position];
    }
    return saved;
  }

  String _getOweText(int index) {
    final label = widget.isIncome ? '' : '${context.l10n.owes} ';
    // Guard against out-of-bounds access
    if (index < 0 || index >= _memberSplits.length) {
      return '$label${widget.currencySymbol}0';
    }
    final amount = _savedCents()[index] / 100;
    return '$label${widget.currencySymbol}${formatAmount(amount)}';
  }
}
