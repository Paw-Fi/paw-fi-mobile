import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/features/insights/presentation/widgets/tabs/scenario_planning_tab.dart';
import 'package:moneko/l10n/app_localizations_en.dart';

/// ai-scenario-planner is the authority on Plus: its refusal opens the Plus
/// sheet; any other failure stays an analysis error.
void main() {
  test('403 SUBSCRIPTION_REQUIRED is the Plus refusal', () {
    expect(
      scenarioPlannerRequestError(
        403,
        '{"success":false,"code":"SUBSCRIPTION_REQUIRED","error":"Plus"}',
      ),
      isA<ScenarioPlannerPlusRequired>(),
    );
  });

  test('AI that is turned off is explained as in the rest of the app', () {
    expect(
      ErrorHandler.getUserFriendlyMessage(
        scenarioPlannerRequestError(
          403,
          '{"success":false,"code":"AI_PROCESSING_OFF","error":"off"}',
        ),
        context: BackendErrorContext.scenarioPlanner,
      ),
      AppLocalizationsEn().aiProcessingOff,
    );
  });

  test('a failed entitlement lookup or another 403 is not', () {
    for (final (status, body) in [
      (500, '{"code":"SUBSCRIPTION_REQUIRED","error":"lookup failed"}'),
      (403, '{"code":"FORBIDDEN","error":"Not a member"}'),
      (403, 'Forbidden'),
    ]) {
      final error = scenarioPlannerRequestError(status, body);
      expect(error, isNot(isA<ScenarioPlannerPlusRequired>()), reason: body);
    }
    expect(
      scenarioPlannerRequestError(
        403,
        '{"code":"FORBIDDEN","error":"Nope"}',
      ).toString(),
      contains('Nope'),
    );
  });
}
