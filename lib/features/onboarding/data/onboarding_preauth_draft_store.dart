import 'dart:convert';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';

const kOnboardingPreauthFlowVersion = 8;

/// What the user came to do. Stored, routed on and sent with feedback.
abstract final class OnboardingIntent {
  static const makeBudget = 'make_budget';
  static const trackSpending = 'track_spending';
  static const splitExpenses = 'split_expenses';
  static const joinSpace = 'join_space';
}

abstract final class OnboardingFirstAction {
  static const addExpense = 'add_expense';
  static const importTransactions = 'import_transactions';
}

/// What the user decided about the plan they built.
abstract final class OnboardingPlanChoice {
  /// Confirmed; saving it is still to come.
  static const save = 'save';

  /// Set aside. The draft stays and Home offers to finish it.
  static const later = 'later';

  /// Written to the account, or left out because it already had Pockets.
  static const saved = 'saved';
}

/// The answers every plan is made from, in the order they are asked.
const budgetQuestionIds = [
  'housing',
  'bill_split',
  'subscriptions',
  'eating_out',
  'lifestyle',
  'goal',
  'savings',
];

const _kPreauthDraftKey = 'onboarding_preauth_draft_v2';
const _kPreauthCompletedKey = 'onboarding_preauth_completed';
const _kPreauthBoundPrefix = 'onboarding_preauth_bound:';
const _kPreauthSyncedPrefix = 'onboarding_preauth_synced:';

class OnboardingPreauthDraft {
  const OnboardingPreauthDraft({
    required this.currentStep,
    required this.flowVersion,
    required this.selectedCurrency,
    required this.monthlyBudget,
    required this.wantsSharedSpace,
    required this.householdProfile,
    required this.primaryGoal,
    required this.lifestyleFocus,
    required this.recommendedTemplateId,
    required this.spaceName,
    required this.spaceImageUrl,
    required this.spaceImagePath,
    required this.inviteEmail,
    required this.inviteMessage,
    required this.inviteExpiresInDays,
    required this.wantsStarterPockets,
    required this.onboardingFocus,
    required this.billSplitFrequency,
    required this.livingSituation,
    required this.eatingOutFrequency,
    required this.subscriptionsLevel,
    required this.hasPets,
    required this.petSpendLevel,
    required this.transportMode,
    required this.hasDependents,
    required this.dependentsTopCost,
    required this.dependentsCostAmount,
    required this.housingType,
    required this.housingPayment,
    required this.utilitiesKnown,
    required this.utilitiesAmount,
    required this.debtMinimumPayments,
    required this.savingsMode,
    required this.savingsAmount,
    required this.savingsPercent,
    required this.planAheadSelections,
    required this.bufferPreference,
    required this.updatedAtIso,
    this.intent = '',
    this.firstAction = '',
    this.starterCategory = '',
    this.starterCategoryAmount = 0,
    this.answers = const {},
    this.planChoice = '',
  });

  final int currentStep;
  final int flowVersion;
  final String selectedCurrency;
  final double monthlyBudget;
  final bool wantsSharedSpace;
  final String householdProfile;
  final String primaryGoal;
  final String lifestyleFocus;
  final String recommendedTemplateId;
  final String spaceName;
  final String spaceImageUrl;
  final String spaceImagePath;
  final String inviteEmail;
  final String inviteMessage;
  final int inviteExpiresInDays;
  final bool wantsStarterPockets;
  final String onboardingFocus;
  final String billSplitFrequency;
  final String livingSituation;
  final String eatingOutFrequency;
  final String subscriptionsLevel;
  final bool hasPets;
  final String petSpendLevel;
  final String transportMode;
  final bool hasDependents;
  final String dependentsTopCost;
  final double dependentsCostAmount;
  final String housingType;
  final double housingPayment;
  final bool utilitiesKnown;
  final double utilitiesAmount;
  final double debtMinimumPayments;
  final String savingsMode;
  final double savingsAmount;
  final double savingsPercent;
  final List<String> planAheadSelections;
  final String bufferPreference;
  final String updatedAtIso;

  /// One of [OnboardingIntent]; empty until the user chooses.
  final String intent;

  /// One of [OnboardingFirstAction]; empty until the user chooses.
  final String firstAction;

  /// A single category to start with instead of a full plan; empty for a plan.
  final String starterCategory;

  /// The amount typed for [starterCategory]; 0 while it is an estimate.
  final double starterCategoryAmount;

  /// Only what the user selected or typed, by stable answer id. Everything
  /// else in this draft can be a default or an estimate.
  final Map<String, Object> answers;

  /// One of [OnboardingPlanChoice]; empty until the user decides.
  final String planChoice;

  /// These paths set a budget first, before their own first action.
  bool get isBudgetPartOfPath =>
      intent == OnboardingIntent.trackSpending ||
      intent == OnboardingIntent.splitExpenses;

  /// This draft holds a budget, and it was not left out.
  bool get hasPlan =>
      wantsStarterPockets &&
      (intent == OnboardingIntent.makeBudget || isBudgetPartOfPath);

  /// The budget questions are where this draft continues until it is finished.
  bool get isMakingBudget =>
      intent == OnboardingIntent.makeBudget || hasPlan;

  /// The plan is for the user alone. One made to split expenses is for the
  /// Shared Space and must never be saved as a personal budget.
  bool get hasPersonalPlan =>
      hasPlan && intent != OnboardingIntent.splitExpenses;

  /// The user confirmed the plan, and it is not saved yet.
  bool get isPlanToBeSaved =>
      hasPersonalPlan && planChoice == OnboardingPlanChoice.save;

  /// The first of [budgetQuestionIds] without an answer, or null.
  String? get openQuestion => budgetQuestionIds
      .where((question) => !answers.containsKey(question))
      .firstOrNull;

  /// The plan still needs answers before it can be confirmed. One from an
  /// earlier version, which did not ask every question, can be like this.
  bool get isPlanOpen =>
      hasPlan &&
      openQuestion != null &&
      planChoice != OnboardingPlanChoice.save &&
      planChoice != OnboardingPlanChoice.saved;

  bool get hasTypedBudget => answers.containsKey('monthly_spending_limit');

  /// The amount of the plan as it stands is the user's own, not an estimate.
  bool get hasTypedPlanAmount => starterCategory.isEmpty
      ? hasTypedBudget
      : answers.containsKey('starter_category_limit');

  /// The answers that led to the path the user finished, for feedback. What
  /// was entered for a plan they left behind is not one of them.
  Map<String, Object> get finalAnswers {
    final isBudget = isMakingBudget;
    return {
      if (intent.isNotEmpty) 'intent': intent,
      for (final MapEntry(:key, :value) in answers.entries)
        if (switch (key) {
          'intent' => false,
          'currency' => isBudget || intent != OnboardingIntent.splitExpenses,
          'first_action' => intent == OnboardingIntent.trackSpending,
          'monthly_spending_limit' => isBudget && starterCategory.isEmpty,
          'starter_category_limit' => isBudget && starterCategory.isNotEmpty,
          _ => isBudget,
        })
          key: value,
    };
  }

  /// Records an explicit choice, or forgets it when [value] is null.
  OnboardingPreauthDraft withAnswer(String id, Object? value) => copyWith(
        answers: {
          for (final entry in answers.entries)
            if (entry.key != id) entry.key: entry.value,
          if (value != null) id: value,
        },
      );

  /// Picks the currency. An amount means nothing in another one, so amounts
  /// typed for the previous currency are forgotten.
  OnboardingPreauthDraft withCurrency(String currency) {
    final base = currency == selectedCurrency
        ? this
        : withAnswer('monthly_spending_limit', null)
            .withAnswer('starter_category_limit', null)
            .copyWith(monthlyBudget: 0, starterCategoryAmount: 0);
    return base
        .withAnswer('currency', currency)
        .copyWith(selectedCurrency: currency);
  }

  static OnboardingPreauthDraft initial() {
    return OnboardingPreauthDraft(
      currentStep: 0,
      flowVersion: kOnboardingPreauthFlowVersion,
      selectedCurrency: '',
      monthlyBudget: 0,
      wantsSharedSpace: false,
      householdProfile: 'personal',
      primaryGoal: 'balanced',
      lifestyleFocus: 'general',
      recommendedTemplateId: 'personal_freelancer',
      spaceName: '',
      spaceImageUrl: '',
      spaceImagePath: '',
      inviteEmail: '',
      inviteMessage: '',
      inviteExpiresInDays: 7,
      wantsStarterPockets: true,
      onboardingFocus: 'track_spending',
      billSplitFrequency: 'none',
      livingSituation: 'renting',
      eatingOutFrequency: 'sometimes',
      subscriptionsLevel: 'few',
      hasPets: false,
      petSpendLevel: 'medium',
      transportMode: 'mixed',
      hasDependents: false,
      dependentsTopCost: '',
      dependentsCostAmount: 0,
      housingType: 'not_sure',
      housingPayment: 0,
      utilitiesKnown: false,
      utilitiesAmount: 0,
      debtMinimumPayments: 0,
      savingsMode: 'not_sure',
      savingsAmount: 0,
      savingsPercent: 0.1,
      planAheadSelections: const [],
      bufferPreference: 'normal',
      updatedAtIso: DateTime.now().toIso8601String(),
    );
  }

  OnboardingPreauthDraft copyWith({
    int? currentStep,
    int? flowVersion,
    String? selectedCurrency,
    double? monthlyBudget,
    bool? wantsSharedSpace,
    String? householdProfile,
    String? primaryGoal,
    String? lifestyleFocus,
    String? recommendedTemplateId,
    String? spaceName,
    String? spaceImageUrl,
    String? spaceImagePath,
    String? inviteEmail,
    String? inviteMessage,
    int? inviteExpiresInDays,
    bool? wantsStarterPockets,
    String? onboardingFocus,
    String? billSplitFrequency,
    String? livingSituation,
    String? eatingOutFrequency,
    String? subscriptionsLevel,
    bool? hasPets,
    String? petSpendLevel,
    String? transportMode,
    bool? hasDependents,
    String? dependentsTopCost,
    double? dependentsCostAmount,
    String? housingType,
    double? housingPayment,
    bool? utilitiesKnown,
    double? utilitiesAmount,
    double? debtMinimumPayments,
    String? savingsMode,
    double? savingsAmount,
    double? savingsPercent,
    List<String>? planAheadSelections,
    String? bufferPreference,
    String? updatedAtIso,
    String? intent,
    String? firstAction,
    String? starterCategory,
    double? starterCategoryAmount,
    Map<String, Object>? answers,
    String? planChoice,
  }) {
    return OnboardingPreauthDraft(
      currentStep: currentStep ?? this.currentStep,
      flowVersion: flowVersion ?? this.flowVersion,
      selectedCurrency: selectedCurrency ?? this.selectedCurrency,
      monthlyBudget: monthlyBudget ?? this.monthlyBudget,
      wantsSharedSpace: wantsSharedSpace ?? this.wantsSharedSpace,
      householdProfile: householdProfile ?? this.householdProfile,
      primaryGoal: primaryGoal ?? this.primaryGoal,
      lifestyleFocus: lifestyleFocus ?? this.lifestyleFocus,
      recommendedTemplateId:
          recommendedTemplateId ?? this.recommendedTemplateId,
      spaceName: spaceName ?? this.spaceName,
      spaceImageUrl: spaceImageUrl ?? this.spaceImageUrl,
      spaceImagePath: spaceImagePath ?? this.spaceImagePath,
      inviteEmail: inviteEmail ?? this.inviteEmail,
      inviteMessage: inviteMessage ?? this.inviteMessage,
      inviteExpiresInDays: inviteExpiresInDays ?? this.inviteExpiresInDays,
      wantsStarterPockets: wantsStarterPockets ?? this.wantsStarterPockets,
      onboardingFocus: onboardingFocus ?? this.onboardingFocus,
      billSplitFrequency: billSplitFrequency ?? this.billSplitFrequency,
      livingSituation: livingSituation ?? this.livingSituation,
      eatingOutFrequency: eatingOutFrequency ?? this.eatingOutFrequency,
      subscriptionsLevel: subscriptionsLevel ?? this.subscriptionsLevel,
      hasPets: hasPets ?? this.hasPets,
      petSpendLevel: petSpendLevel ?? this.petSpendLevel,
      transportMode: transportMode ?? this.transportMode,
      hasDependents: hasDependents ?? this.hasDependents,
      dependentsTopCost: dependentsTopCost ?? this.dependentsTopCost,
      dependentsCostAmount: dependentsCostAmount ?? this.dependentsCostAmount,
      housingType: housingType ?? this.housingType,
      housingPayment: housingPayment ?? this.housingPayment,
      utilitiesKnown: utilitiesKnown ?? this.utilitiesKnown,
      utilitiesAmount: utilitiesAmount ?? this.utilitiesAmount,
      debtMinimumPayments: debtMinimumPayments ?? this.debtMinimumPayments,
      savingsMode: savingsMode ?? this.savingsMode,
      savingsAmount: savingsAmount ?? this.savingsAmount,
      savingsPercent: savingsPercent ?? this.savingsPercent,
      planAheadSelections: planAheadSelections ?? this.planAheadSelections,
      bufferPreference: bufferPreference ?? this.bufferPreference,
      updatedAtIso: updatedAtIso ?? this.updatedAtIso,
      intent: intent ?? this.intent,
      firstAction: firstAction ?? this.firstAction,
      starterCategory: starterCategory ?? this.starterCategory,
      starterCategoryAmount:
          starterCategoryAmount ?? this.starterCategoryAmount,
      answers: answers ?? this.answers,
      planChoice: planChoice ?? this.planChoice,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'currentStep': currentStep,
      'flowVersion': flowVersion,
      'selectedCurrency': selectedCurrency,
      'monthlyBudget': monthlyBudget,
      'wantsSharedSpace': wantsSharedSpace,
      'householdProfile': householdProfile,
      'primaryGoal': primaryGoal,
      'lifestyleFocus': lifestyleFocus,
      'recommendedTemplateId': recommendedTemplateId,
      'spaceName': spaceName,
      'spaceImageUrl': spaceImageUrl,
      'spaceImagePath': spaceImagePath,
      'inviteEmail': inviteEmail,
      'inviteMessage': inviteMessage,
      'inviteExpiresInDays': inviteExpiresInDays,
      'wantsStarterPockets': wantsStarterPockets,
      'onboardingFocus': onboardingFocus,
      'billSplitFrequency': billSplitFrequency,
      'livingSituation': livingSituation,
      'eatingOutFrequency': eatingOutFrequency,
      'subscriptionsLevel': subscriptionsLevel,
      'hasPets': hasPets,
      'petSpendLevel': petSpendLevel,
      'transportMode': transportMode,
      'hasDependents': hasDependents,
      'dependentsTopCost': dependentsTopCost,
      'dependentsCostAmount': dependentsCostAmount,
      'housingType': housingType,
      'housingPayment': housingPayment,
      'utilitiesKnown': utilitiesKnown,
      'utilitiesAmount': utilitiesAmount,
      'debtMinimumPayments': debtMinimumPayments,
      'savingsMode': savingsMode,
      'savingsAmount': savingsAmount,
      'savingsPercent': savingsPercent,
      'planAheadSelections': planAheadSelections,
      'bufferPreference': bufferPreference,
      'updatedAtIso': updatedAtIso,
      'intent': intent,
      'firstAction': firstAction,
      'starterCategory': starterCategory,
      'starterCategoryAmount': starterCategoryAmount,
      'answers': answers,
      'planChoice': planChoice,
    };
  }

  static OnboardingPreauthDraft fromJson(Map<String, dynamic> json) {
    return OnboardingPreauthDraft(
      currentStep: (json['currentStep'] as num?)?.toInt() ?? 0,
      flowVersion: (json['flowVersion'] as num?)?.toInt() ?? 1,
      selectedCurrency:
          (json['selectedCurrency'] as String? ?? '').toUpperCase(),
      monthlyBudget: (json['monthlyBudget'] as num?)?.toDouble() ?? 0,
      wantsSharedSpace: json['wantsSharedSpace'] as bool? ?? false,
      householdProfile: json['householdProfile'] as String? ?? 'personal',
      primaryGoal: json['primaryGoal'] as String? ?? 'balanced',
      lifestyleFocus: json['lifestyleFocus'] as String? ?? 'general',
      recommendedTemplateId:
          json['recommendedTemplateId'] as String? ?? 'personal_freelancer',
      spaceName: json['spaceName'] as String? ?? '',
      spaceImageUrl: json['spaceImageUrl'] as String? ?? '',
      spaceImagePath: json['spaceImagePath'] as String? ?? '',
      inviteEmail: json['inviteEmail'] as String? ?? '',
      inviteMessage: json['inviteMessage'] as String? ?? '',
      inviteExpiresInDays: (json['inviteExpiresInDays'] as num?)?.toInt() ?? 7,
      wantsStarterPockets: json['wantsStarterPockets'] as bool? ?? true,
      onboardingFocus: json['onboardingFocus'] as String? ?? 'track_spending',
      billSplitFrequency: json['billSplitFrequency'] as String? ?? 'none',
      livingSituation: json['livingSituation'] as String? ?? 'renting',
      eatingOutFrequency: json['eatingOutFrequency'] as String? ?? 'sometimes',
      subscriptionsLevel: json['subscriptionsLevel'] as String? ?? 'few',
      hasPets: json['hasPets'] as bool? ?? false,
      petSpendLevel: json['petSpendLevel'] as String? ?? 'medium',
      transportMode: json['transportMode'] as String? ?? 'mixed',
      hasDependents: json['hasDependents'] as bool? ?? false,
      dependentsTopCost: json['dependentsTopCost'] as String? ?? '',
      dependentsCostAmount:
          (json['dependentsCostAmount'] as num?)?.toDouble() ?? 0,
      housingType: json['housingType'] as String? ?? 'not_sure',
      housingPayment: (json['housingPayment'] as num?)?.toDouble() ?? 0,
      utilitiesKnown: json['utilitiesKnown'] as bool? ?? false,
      utilitiesAmount: (json['utilitiesAmount'] as num?)?.toDouble() ?? 0,
      debtMinimumPayments:
          (json['debtMinimumPayments'] as num?)?.toDouble() ?? 0,
      savingsMode: json['savingsMode'] as String? ?? 'not_sure',
      savingsAmount: (json['savingsAmount'] as num?)?.toDouble() ?? 0,
      savingsPercent: (json['savingsPercent'] as num?)?.toDouble() ?? 0.1,
      planAheadSelections: (json['planAheadSelections'] as List<dynamic>?)
              ?.map((item) => item.toString())
              .toList(growable: false) ??
          const [],
      bufferPreference: json['bufferPreference'] as String? ?? 'normal',
      updatedAtIso:
          json['updatedAtIso'] as String? ?? DateTime.now().toIso8601String(),
      intent: json['intent'] as String? ?? '',
      firstAction: json['firstAction'] as String? ?? '',
      starterCategory: json['starterCategory'] as String? ?? '',
      starterCategoryAmount:
          (json['starterCategoryAmount'] as num?)?.toDouble() ?? 0,
      answers: {
        for (final entry in (json['answers'] as Map? ?? const {}).entries)
          if (entry.value != null) entry.key.toString(): entry.value as Object,
      },
      planChoice: json['planChoice'] as String? ?? '',
    );
  }
}

/// The setup answers. A guest's draft belongs to the device until someone signs
/// in; [adopt] then moves it to that account, and no other account sees it.
class OnboardingPreauthDraftStore {
  const OnboardingPreauthDraftStore(this._prefs, {this.uid = ''});

  final SharedPreferences _prefs;

  /// The signed-in account, or empty for a guest.
  final String uid;

  String get _draftKey =>
      uid.isEmpty ? _kPreauthDraftKey : '$_kPreauthDraftKey:$uid';

  String get _completedKey =>
      uid.isEmpty ? _kPreauthCompletedKey : '$_kPreauthCompletedKey:$uid';

  bool get hasDraft => _prefs.containsKey(_draftKey);

  OnboardingPreauthDraft load() {
    final raw = _prefs.getString(_draftKey);
    if (raw == null || raw.isEmpty) return OnboardingPreauthDraft.initial();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return OnboardingPreauthDraft.initial();
      }
      final draft = OnboardingPreauthDraft.fromJson(decoded);
      // Before version 7 the budget questions were the only path.
      return draft.intent.isEmpty && draft.flowVersion < 7
          ? draft.copyWith(intent: OnboardingIntent.makeBudget)
          : draft;
    } catch (_) {
      return OnboardingPreauthDraft.initial();
    }
  }

  Future<void> save(OnboardingPreauthDraft draft) async {
    final updated =
        draft.copyWith(updatedAtIso: DateTime.now().toIso8601String());
    await _prefs.setString(_draftKey, jsonEncode(updated.toJson()));
  }

  /// Moves a guest's draft to the account that just signed in. An account that
  /// already has its own draft keeps it, unless the guest finished a newer one.
  ///
  /// Everything is readable for the account as soon as this is called; the
  /// future completes once it is on the device.
  Future<void> adopt() async {
    final guestDraft = _prefs.getString(_kPreauthDraftKey);
    final isFinished = _prefs.getBool(_kPreauthCompletedKey) ?? false;
    if (uid.isEmpty || (guestDraft == null && !isFinished)) return;
    final isTaken = !_wasAppliedToAnotherAccount() &&
        (isFinished || !_prefs.containsKey(_draftKey));
    await Future.wait([
      if (isTaken && guestDraft != null)
        _prefs.setString(_draftKey, guestDraft),
      if (isTaken && isFinished) _prefs.setBool(_completedKey, true),
      _prefs.remove(_kPreauthDraftKey),
      _prefs.remove(_kPreauthCompletedKey),
    ]);
  }

  /// Before 6.0.5 a draft kept its place on the device after it was applied to
  /// an account, so it must not count as a new guest's.
  bool _wasAppliedToAnotherAccount() {
    final stamp = OnboardingPreauthDraftStore(_prefs).load().updatedAtIso;
    return _prefs.getKeys().any(
          (key) =>
              key.startsWith(_kPreauthBoundPrefix) &&
              key != '$_kPreauthBoundPrefix$uid' &&
              _boundStamp(key) == stamp,
        );
  }

  Object? _boundStamp(String key) {
    try {
      final decoded = jsonDecode(_prefs.getString(key) ?? '');
      return decoded is Map ? decoded['updatedAtIso'] : null;
    } on FormatException {
      return null;
    }
  }

  bool isPreauthCompleted() => _prefs.getBool(_completedKey) ?? false;

  /// Where a finished choice continues once someone is signed in.
  bool get isReadyToPrepare => isPreauthCompleted() && !load().isPlanOpen;

  Future<void> markPreauthCompleted() => _prefs.setBool(_completedKey, true);

  /// Starts making the budget of [draft], whatever was finished before.
  Future<void> startBudget(OnboardingPreauthDraft draft) async {
    await _prefs.remove(_completedKey);
    await save(draft.copyWith(wantsStarterPockets: true, planChoice: ''));
  }

  bool isSyncedForUser(String uid) =>
      _prefs.getBool('$_kPreauthSyncedPrefix$uid') ?? false;

  /// Forgets the answers given for [uid], so they are not applied to the next
  /// account. Every save stamps the draft: another stamp means newer answers.
  Future<void> clearForUser(String uid) async {
    await _prefs.remove('$_kPreauthDraftKey:$uid');
    await _prefs.remove('$_kPreauthCompletedKey:$uid');
    final bound = _prefs.getString('$_kPreauthBoundPrefix$uid');
    final guestDraft = _prefs.getString(_kPreauthDraftKey);
    if (bound == null || guestDraft == null) return;
    final decoded = jsonDecode(bound);
    if (decoded is! Map ||
        decoded['updatedAtIso'] !=
            OnboardingPreauthDraftStore(_prefs).load().updatedAtIso) {
      return;
    }
    await _prefs.remove(_kPreauthDraftKey);
    await _prefs.remove(_kPreauthCompletedKey);
  }

  Future<void> markSyncedForUser(
      String uid, OnboardingPreauthDraft draft) async {
    await _prefs.setString(
        '$_kPreauthBoundPrefix$uid', jsonEncode(draft.toJson()));
    await _prefs.setBool('$_kPreauthSyncedPrefix$uid', true);
  }
}

final onboardingPreauthDraftStoreProvider =
    Provider<OnboardingPreauthDraftStore>(
  (ref) => OnboardingPreauthDraftStore(
    ref.watch(sharedPreferencesProvider),
    uid: ref.watch(authProvider.select((user) => user.uid)),
  ),
);
