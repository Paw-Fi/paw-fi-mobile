import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:http/http.dart' as http;
import 'package:moneko/core/core.dart';
import 'package:moneko/core/network/ai_analysis_wake.dart';
import 'package:moneko/core/network/ended_sign_in.dart';
import 'package:moneko/core/network/function_region.dart';
import 'package:moneko/core/network/network_request_evidence.dart';
import 'package:moneko/core/network/queued_request_limit.dart';
import 'package:moneko/core/services/siri_shortcut_auth_service.dart';
import 'package:moneko/core/services/notification_capture_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _androidNotificationCaptureChannel =
    MethodChannel('moneko/notification_capture');
const _iosSiriShortcutChannel = MethodChannel('moneko/siri_shortcut_auth');

initApp() async {
  const env = String.fromEnvironment('ENV');
  const fileName = (env == 'prod' || env == 'production')
      ? 'dotenv-prod'
      : (env == 'dev' || env == 'development')
          ? 'dotenv-dev'
          : (kReleaseMode ? 'dotenv-prod' : 'dotenv-dev');

  await dotenv.load(fileName: fileName);

  await _migrateToSingleOwnerAuthSession();

  // Real request outcomes decide "offline" (network_reachability_provider).
  // Requests of queued changes get their time limit. Function calls run
  // next to the database.
  final httpClient = EndedSignInClient(
    QueuedRequestLimitClient(
      FunctionRegionClient(NetworkEvidenceHttpClient(http.Client())),
    ),
    auth: () => Supabase.instance.client.auth,
  );
  AiAnalysisWake.instance.client = httpClient;
  final initialization = Supabase.initialize(
    url: Constants.supabaseUrl,
    anonKey: Constants.supabaseAnon,
    httpClient: httpClient,
    authOptions: const FlutterAuthClientOptions(
      authFlowType:
          AuthFlowType.pkce, // Use PKCE flow for proper OAuth handling
    ),
  );
  SiriShortcutAuthService.instance.initializeSessionBridge(authReady: () async {
    await initialization;
    return Supabase.instance.client.auth;
  });
  NotificationCaptureService.instance.initializeSessionBridge(
      authReady: () async {
    await initialization;
    return Supabase.instance.client.auth;
  });
  await initialization;
}

Future<void> _migrateToSingleOwnerAuthSession() async {
  if (kIsWeb) return;

  final preferences = await SharedPreferences.getInstance();
  if (preferences.getBool(Constants.singleOwnerAuthMigrationKey) == true) {
    return;
  }

  try {
    if (Platform.isAndroid) {
      await _androidNotificationCaptureChannel
          .invokeMethod<void>('clearLegacyNativeSession');
    } else if (Platform.isIOS) {
      await _iosSiriShortcutChannel
          .invokeMethod<void>('clearLegacyNativeSession');
    }
  } on MissingPluginException {
    // The fixed native code never reads the legacy token. Continue so a
    // platform-channel failure cannot repeatedly sign out a newly logged-in user.
  } on PlatformException {
    // Best-effort secure-storage cleanup; session ownership is enforced by the
    // fixed native implementations even when old storage cannot be opened.
  }

  final projectRef = Uri.parse(Constants.supabaseUrl).host.split('.').first;
  final sessionKey = 'sb-$projectRef-auth-token';
  final hadPersistedSession = preferences.containsKey(sessionKey);
  await preferences.remove(sessionKey);
  if (hadPersistedSession) {
    await preferences.setBool(
      Constants.singleOwnerReauthenticationRequiredKey,
      true,
    );
  }
  await preferences.setBool(Constants.singleOwnerAuthMigrationKey, true);
}
