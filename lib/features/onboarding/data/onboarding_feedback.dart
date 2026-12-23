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

/// The one JSON object that is saved. Five stars carries no reason.
Map<String, Object?> buildOnboardingFeedback({
  required int rating,
  required String reason,
  required OnboardingPreauthDraft draft,
}) {
  final trimmed = reason.trim();
  return {
    'rating': rating,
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
