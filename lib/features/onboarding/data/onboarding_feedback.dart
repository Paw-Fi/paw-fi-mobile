import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'package:moneko/core/resources/lib/supabase.dart';
import 'package:moneko/features/onboarding/data/onboarding_preauth_draft_store.dart';

const _kSubmissionPrefix = 'onboarding_feedback_submission:';

/// The id of this account's answer. It is stored, so a retry after a lost
/// reply or a restart lands on the same record.
String onboardingFeedbackSubmissionId(SharedPreferences prefs, String uid) {
  final key = '$_kSubmissionPrefix$uid';
  final stored = prefs.getString(key);
  if (stored != null) return stored;
  final created = const Uuid().v4();
  prefs.setString(key, created);
  return created;
}

/// What can hold a rating back, by the stable id that is stored. Desktop uses
/// the same ids; renaming one splits the results.
abstract final class OnboardingFeedbackReason {
  static const budgetFit = 'budget_fit';
  static const addExpense = 'add_expense';
  static const importing = 'import';
  static const sharedSpace = 'shared_space';
  static const unclear = 'unclear';
  static const tooLong = 'too_long';
  static const notWorking = 'not_working';
  static const signUp = 'sign_up';
  static const missingFeature = 'missing_feature';
  static const dataTrust = 'data_trust';
}

/// The reasons to offer: first the step this user went through, then what can
/// go wrong on every path.
List<String> onboardingFeedbackReasons(OnboardingPreauthDraft draft) => [
  switch (draft.intent) {
    OnboardingIntent.trackSpending =>
      draft.firstAction == OnboardingFirstAction.importTransactions
          ? OnboardingFeedbackReason.importing
          : OnboardingFeedbackReason.addExpense,
    OnboardingIntent.splitExpenses ||
    OnboardingIntent.joinSpace => OnboardingFeedbackReason.sharedSpace,
    _ => OnboardingFeedbackReason.budgetFit,
  },
  OnboardingFeedbackReason.tooLong,
  OnboardingFeedbackReason.notWorking,
  OnboardingFeedbackReason.unclear,
  OnboardingFeedbackReason.signUp,
  OnboardingFeedbackReason.missingFeature,
  OnboardingFeedbackReason.dataTrust,
];

/// The one JSON object that is saved. Five stars carries no reasons.
Map<String, Object?> buildOnboardingFeedback({
  required int rating,
  required Set<String> reasons,
  required String reason,
  required OnboardingPreauthDraft draft,
}) {
  final trimmed = reason.trim();
  return {
    'rating': rating,
    'reasons': [
      if (rating < 5)
        for (final id in onboardingFeedbackReasons(draft))
          if (reasons.contains(id)) id,
    ],
    'reason': rating == 5 || trimmed.isEmpty ? null : trimmed,
    'answers': draft.finalAnswers,
  };
}

typedef OnboardingFeedbackSubmitAction =
    Future<void> Function({
      required String submissionId,
      required Map<String, Object?> feedback,
    });

final onboardingFeedbackSubmitProvider =
    Provider<OnboardingFeedbackSubmitAction>(
      (ref) => ({required submissionId, required feedback}) async {
        await supabase
            .rpc(
              'submit_onboarding_feedback_v1',
              params: {'p_submission_id': submissionId, 'p_feedback': feedback},
            )
            .timeout(const Duration(seconds: 15));
      },
    );
