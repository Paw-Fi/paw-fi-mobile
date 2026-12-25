import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:moneko/core/core.dart';
import 'package:moneko/core/monitoring/auth_logout_debug_telemetry.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/auth/presentation/states/auth_session_renewed_provider.dart';
import 'package:flutter/services.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:moneko/core/services/preferred_language_sync_service.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/core/services/siri_shortcut_auth_service.dart';
import 'package:moneko/core/services/notification_capture_service.dart';
import 'package:moneko/core/services/wallet_capture_debug_service.dart';

part 'auth.g.dart';

@Riverpod(keepAlive: true)
class Auth extends _$Auth {
  late final StreamSubscription<AuthState> _authStateSubscription;
  bool _isLoading = false;

  /// HTTP requests have no limit of their own: a connection dropped while
  /// waiting for the reply never ends, and signing out must.
  @visibleForTesting
  Duration deviceTimeout = const Duration(seconds: 15);
  @visibleForTesting
  Duration logoutTimeout = const Duration(seconds: 10);

  /// How long signing out waits for captured payments that are still unsent.
  /// The rest stays on this device until this account signs in again.
  @visibleForTesting
  Duration captureTimeout = const Duration(seconds: 10);

  @override
  AppUser build() {
    initListener();
    final user = AppUser.fromSession(supabase.auth.currentSession);
    unawaited(_syncSiriShortcutAuthContext(supabase.auth.currentSession));
    // Set Crashlytics user identifier for initial state as well
    try {
      final uid = user.uid;
      if (uid.isNotEmpty) {
        FirebaseCrashlytics.instance.setUserIdentifier(uid);
      } else {
        FirebaseCrashlytics.instance.setUserIdentifier('anonymous');
      }
    } catch (_) {}
    return user;
  }

  bool get isLoading => _isLoading;
  bool get isAuthenticated => state.uid.isNotEmpty;

  /// The session could not be renewed: what was asked since has failed and has
  /// to be asked again with the next good one.
  bool _renewalFailed = false;

  /// Supabase reports the session on every start and each time it renews the
  /// token. The same person with the same data is no change: nobody who
  /// depends on the account has anything to ask again. Whoever needs the token
  /// itself reads [authAccessTokenProvider].
  @override
  bool updateShouldNotify(AppUser previous, AppUser next) =>
      _renewalFailed || previous != next;

  initListener() {
    _authStateSubscription =
        supabase.auth.onAuthStateChange.listen((data) async {
      final previousUserId = state.uid;
      state = AppUser.fromSession(data.session);
      if (data.session?.isExpired != true) _renewalFailed = false;

      final event = data.event;
      final session = data.session;

      if (isSameUserSessionRenewal(
        previousUserId: previousUserId,
        event: event,
        sessionUserId: session?.user.id,
      )) {
        ref.read(authSessionRenewedSignalProvider.notifier).state++;
      }

      if (session != null) {
        unawaited(
          ref.read(sharedPreferencesProvider).remove(
                Constants.singleOwnerReauthenticationRequiredKey,
              ),
        );
      }

      unawaited(_logAuthStateEvent(
        previousUserId: previousUserId,
        event: event,
        session: session,
      ));
      unawaited(_syncSiriShortcutAuthContext(session));

      // Set Crashlytics user identifier for better correlation
      try {
        final uid = state.uid;
        if (uid.isNotEmpty) {
          await FirebaseCrashlytics.instance.setUserIdentifier(uid);
        } else {
          await FirebaseCrashlytics.instance.setUserIdentifier('anonymous');
        }
      } catch (_) {}

      // Ensure device is registered for push notifications whenever we have
      // an authenticated session (initial load or explicit sign-in).
      if (session != null &&
          (event == AuthChangeEvent.signedIn ||
              event == AuthChangeEvent.initialSession)) {
        try {
          await ref.read(deviceRegistrationServiceProvider).initialize();
        } catch (e, st) {
          appLog('Device registration init failed: $e',
              name: 'Auth', error: e, stackTrace: st);
        }

        unawaited(
          ref.read(preferredLanguageSyncServiceProvider).syncForUserSafely(
                userId: session.user.id,
              ),
        );
      }

      if (event == AuthChangeEvent.signedOut && previousUserId.isNotEmpty) {
        await ref
            .read(deviceRegistrationServiceProvider)
            .handleSessionEnded(userId: previousUserId);
      }

      // On sign in, migrate guest data and sync Web3 profile (wallet address/name)
      if (event == AuthChangeEvent.signedIn && session != null) {
        try {
          await _syncWeb3Profile(session);
        } catch (e, st) {
          appLog('Web3 profile sync failed: $e',
              name: 'Auth', error: e, stackTrace: st);
        }
      }
    }, onError: (Object error, StackTrace stackTrace) {
      _renewalFailed = true;
      unawaited(_recordAuthStreamError(error, stackTrace));
      appLog('Auth state change error: $error', name: 'Auth', error: error);
      if (_isRefreshTokenNotFound(error)) {
        // GoTrue owns session invalidation. Do not turn a stream error into an
        // application-initiated logout; a real invalidation emits signedOut.
        appLog('Auth refresh token rejected by Supabase', name: 'Auth');
      }
    });
  }

  Future<void> _logAuthStateEvent({
    required String? previousUserId,
    required AuthChangeEvent event,
    required Session? session,
  }) async {
    final payload = AuthLogoutDebugTelemetry.authStatePayload(
      event: event.name,
      previousUserId: previousUserId,
      nextUserId: session?.user.id,
      hasSession: session != null,
      sessionExpiresAt: session?.expiresAt,
      sessionIsExpired: session?.isExpired ?? false,
      lifecycleState: AuthLogoutDebugTelemetry.currentLifecycleState(),
      route: AuthLogoutDebugTelemetry.currentRoute,
      platform: AuthLogoutDebugTelemetry.currentPlatform(),
      appVersion: AuthLogoutDebugTelemetry.appVersion,
    );
    AuthLogoutDebugTelemetry.logAuthStateEvent(payload);

    if (event == AuthChangeEvent.signedOut) {
      await _logSupportSnapshot();
    }
  }

  Future<void> _recordAuthStreamError(
    Object error,
    StackTrace stackTrace,
  ) async {
    final session = supabase.auth.currentSession;
    final notificationCapture = await _readNotificationCaptureSnapshot();
    final payload = AuthLogoutDebugTelemetry.authStreamErrorPayload(
      error: error,
      hasSession: session != null,
      sessionExpiresAt: session?.expiresAt,
      sessionIsExpired: session?.isExpired ?? false,
      lifecycleState: AuthLogoutDebugTelemetry.currentLifecycleState(),
      route: AuthLogoutDebugTelemetry.currentRoute,
      platform: AuthLogoutDebugTelemetry.currentPlatform(),
      appVersion: AuthLogoutDebugTelemetry.appVersion,
      notificationCapture: notificationCapture,
    );

    AuthLogoutDebugTelemetry.recordAuthStreamError(
      error,
      stackTrace,
      payload,
    );
    await _logSupportSnapshot(notificationCapture: notificationCapture);
  }

  Future<void> _logSupportSnapshot({
    AuthDebugNativeCaptureSnapshot? notificationCapture,
  }) async {
    final session = supabase.auth.currentSession;
    final snapshot = AuthLogoutDebugSnapshot(
      platform: AuthLogoutDebugTelemetry.currentPlatform(),
      appVersion: AuthLogoutDebugTelemetry.appVersion,
      lifecycleState: AuthLogoutDebugTelemetry.currentLifecycleState(),
      route: AuthLogoutDebugTelemetry.currentRoute,
      flutterSession: AuthDebugSessionSnapshot.fromSession(session),
      androidNotificationCapture:
          notificationCapture ?? await _readNotificationCaptureSnapshot(),
      iosWalletCapture: await _readIosWalletCaptureSnapshot(),
    );

    AuthLogoutDebugTelemetry.logSupportSnapshot(snapshot);
  }

  Future<AuthDebugNativeCaptureSnapshot>
      _readNotificationCaptureSnapshot() async {
    if (!Platform.isAndroid) {
      return AuthDebugNativeCaptureSnapshot.unavailable;
    }

    try {
      final config = await NotificationCaptureService.instance.getConfig();
      return AuthDebugNativeCaptureSnapshot(
        available: true,
        enabled: config.enabled,
        hasAuthStorage: config.hasAuthStorage,
        hasCredentials: config.hasCredentials,
        isReady: config.isReady,
        hasNotificationAccess: config.hasNotificationAccess,
        enabledPackagesCount: config.enabledPackages.length,
        expiresAt: config.expiresAt,
        isAccessTokenExpired: config.isAccessTokenExpired,
      );
    } catch (error, stackTrace) {
      appLog(
        'Failed to read notification capture debug snapshot: $error',
        name: 'Auth',
        error: error,
        stackTrace: stackTrace,
      );
      return AuthDebugNativeCaptureSnapshot.unavailable;
    }
  }

  Future<AuthDebugNativeCaptureSnapshot> _readIosWalletCaptureSnapshot() async {
    if (!Platform.isIOS) {
      return AuthDebugNativeCaptureSnapshot.unavailable;
    }

    try {
      final report = await WalletCaptureDebugService.instance.getReport();
      final snapshot = report.snapshot;
      return AuthDebugNativeCaptureSnapshot(
        available: true,
        enabled: snapshot.walletCaptureEnabled,
        hasAuthStorage: snapshot.hasSupabaseConfig,
        hasCredentials: snapshot.hasCredentials,
        isReady: snapshot.isReady,
        hasNotificationAccess: false,
        enabledPackagesCount: 0,
        expiresAt: snapshot.expiresAt,
        isAccessTokenExpired: snapshot.isAccessTokenExpired,
      );
    } catch (error, stackTrace) {
      appLog(
        'Failed to read iOS wallet capture debug snapshot: $error',
        name: 'Auth',
        error: error,
        stackTrace: stackTrace,
      );
      return AuthDebugNativeCaptureSnapshot.unavailable;
    }
  }

  Future<void> _syncSiriShortcutAuthContext(Session? session) async {
    try {
      if (Constants.supabaseUrl.isEmpty || Constants.supabaseAnon.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 800));
      }

      if (Constants.supabaseUrl.isEmpty || Constants.supabaseAnon.isEmpty) {
        return;
      }

      bool isCurrentSession() {
        final current = supabase.auth.currentSession;
        return current?.user.id == session?.user.id &&
            current?.accessToken == session?.accessToken;
      }

      // Auth events are handled asynchronously. An older startup/sign-out event
      // must not clear a newer actor's durable queue or overwrite a refreshed token.
      if (!isCurrentSession()) return;
      if (session == null) {
        await SiriShortcutAuthService.instance.clearAuthContext();
        if (!isCurrentSession()) return;
        if (Platform.isAndroid) {
          await NotificationCaptureService.instance.clearAuthContext();
        }
        return;
      }

      // iOS: Siri Shortcuts auth context and any queued wallet captures.
      await SiriShortcutAuthService.instance
          .syncAuthContextAndPendingWalletCaptures(
        supabaseUrl: Constants.supabaseUrl,
        supabaseAnonKey: Constants.supabaseAnon,
        accessToken: session.accessToken,
        userId: session.user.id,
        expiresAt: session.expiresAt,
      );

      // Android: Notification capture auth context
      if (!isCurrentSession()) return;
      if (Platform.isAndroid) {
        await NotificationCaptureService.instance.syncAuthContext(
          supabaseUrl: Constants.supabaseUrl,
          supabaseAnonKey: Constants.supabaseAnon,
          accessToken: session.accessToken,
          userId: session.user.id,
          expiresAt: session.expiresAt ?? 0,
        );
        await NotificationCaptureService.instance.syncPendingCaptures();
      }
    } on MissingPluginException {
      return;
    } catch (error) {
      appLog(
        'Failed to sync Siri shortcut auth context: $error',
        name: 'Auth',
        error: error,
      );
    }
  }

  bool _isRefreshTokenNotFound(Object error) {
    if (error is AuthApiException) {
      final code = error.code?.toLowerCase();
      return code == 'refresh_token_not_found' ||
          code == 'refresh_token_already_used';
    }
    final message = error.toString().toLowerCase();
    return message.contains('refresh_token_not_found') ||
        message.contains('refresh token not found') ||
        message.contains('refresh_token_already_used') ||
        message.contains('invalid refresh token: already used');
  }

  /// Ensure Web3 logins set a reasonable display name and persist
  /// wallet address to public.users. Safe no-op for non-Web3 accounts.
  Future<void> _syncWeb3Profile(Session session) async {
    try {
      final user = session.user;
      String? walletAddress;
      String? chain;

      // Extract from identities when available
      try {
        final identities = (user.identities as List?) ?? const [];
        for (final id in identities) {
          final idDyn = id as dynamic;
          final provider = (idDyn.provider ?? idDyn['provider'])?.toString();
          if (provider == 'web3' ||
              provider == 'ethereum' ||
              provider == 'solana') {
            final data = (idDyn.identityData ?? idDyn['identity_data']) as Map?;
            walletAddress = (data?['wallet_address'] ??
                    data?['address'] ??
                    data?['publicKey'])
                ?.toString();
            chain = (data?['chain'] ?? data?['network'])?.toString();
            if (walletAddress != null && walletAddress.isNotEmpty) break;
          }
        }
      } catch (_) {}

      // Fallback: user metadata (if JS flow saved it)
      walletAddress ??= user.userMetadata?['wallet_address']?.toString();
      chain ??= user.userMetadata?['chain']?.toString();

      if (walletAddress == null || walletAddress.isEmpty) {
        return; // Not a Web3 login
      }

      // If no name set, use wallet address as display name
      final hasName = (user.userMetadata?['full_name']
                  ?.toString()
                  .trim()
                  .isNotEmpty ==
              true) ||
          (user.userMetadata?['name']?.toString().trim().isNotEmpty == true);
      if (!hasName) {
        try {
          await supabase.auth.updateUser(
            UserAttributes(data: {
              'full_name': walletAddress,
              'name': walletAddress,
              'wallet_address': walletAddress,
              if (chain != null) 'chain': chain,
            }),
          );
        } catch (_) {}
      }

      // Upsert users row with wallet address
      try {
        await supabase.from('users').upsert({
          'id': user.id,
          'full_name': walletAddress,
          'wallet_address': walletAddress,
          if (chain != null) 'chain': chain,
        }, onConflict: 'id');
      } catch (_) {}
    } catch (_) {}
  }

  /// Sign in with email and password
  Future<AuthResponse> signIn(String email, String password) async {
    _isLoading = true;

    try {
      final response =
          await NotificationCaptureService.instance.runAuthTransition(
        () => supabase.auth.signInWithPassword(
          email: email,
          password: password,
        ),
      );
      return response;
    } on AuthException catch (error, stackTrace) {
      appLog('Sign in error: ${error.message}',
          name: 'Auth', error: error, stackTrace: stackTrace);
      rethrow;
    } catch (error, stackTrace) {
      appLog('Unexpected sign in error',
          name: 'Auth', error: error, stackTrace: stackTrace);
      rethrow;
    } finally {
      _isLoading = false;
    }
  }

  /// Sign up with email, password, and user metadata
  Future<AuthResponse> signUp({
    required String email,
    required String password,
    required String fullName,
    String? redirectUrl,
  }) async {
    _isLoading = true;

    try {
      final response =
          await NotificationCaptureService.instance.runAuthTransition(
        () => supabase.auth.signUp(
          email: email,
          password: password,
          data: {
            'full_name': fullName,
          },
          emailRedirectTo: redirectUrl,
        ),
      );
      return response;
    } on AuthException catch (error, stackTrace) {
      appLog('Sign up error: ${error.message}',
          name: 'Auth', error: error, stackTrace: stackTrace);
      rethrow;
    } catch (error, stackTrace) {
      appLog('Unexpected sign up error',
          name: 'Auth', error: error, stackTrace: stackTrace);
      rethrow;
    } finally {
      _isLoading = false;
    }
  }

  /// Verify OTP code
  Future<AuthResponse> verifyOtp({
    required String email,
    required String token,
  }) async {
    _isLoading = true;

    try {
      final response =
          await NotificationCaptureService.instance.runAuthTransition(
        () => supabase.auth.verifyOTP(
          email: email,
          token: token,
          type: OtpType.email,
        ),
      );
      return response;
    } on AuthException catch (error, stackTrace) {
      appLog('OTP verification error: ${error.message}',
          name: 'Auth', error: error, stackTrace: stackTrace);
      rethrow;
    } catch (error, stackTrace) {
      appLog('Unexpected OTP verification error',
          name: 'Auth', error: error, stackTrace: stackTrace);
      rethrow;
    } finally {
      _isLoading = false;
    }
  }

  /// Resend verification email
  Future<void> resendVerification(String email) async {
    try {
      await supabase.auth.resend(
        type: OtpType.signup,
        email: email,
      );
    } on AuthException catch (error, stackTrace) {
      appLog('Resend verification error: ${error.message}',
          name: 'Auth', error: error, stackTrace: stackTrace);
      rethrow;
    } catch (error, stackTrace) {
      appLog('Unexpected resend error',
          name: 'Auth', error: error, stackTrace: stackTrace);
      rethrow;
    }
  }

  /// Reset password
  Future<void> resetPassword(String email, {String? redirectUrl}) async {
    try {
      await supabase.auth.resetPasswordForEmail(
        email,
        redirectTo: redirectUrl,
      );
    } on AuthException catch (error, stackTrace) {
      appLog('Reset password error: ${error.message}',
          name: 'Auth', error: error, stackTrace: stackTrace);
      rethrow;
    } catch (error, stackTrace) {
      appLog('Unexpected reset password error',
          name: 'Auth', error: error, stackTrace: stackTrace);
      rethrow;
    }
  }

  /// Sign out
  Future<void> signOut() async {
    final leaving = supabase.auth.currentUser?.id;
    if (leaving != null) {
      try {
        await _sendWaitingCaptures(leaving).timeout(captureTimeout);
      } catch (_) {}
      // Someone else may sign in meanwhile; theirs stays.
      final current = supabase.auth.currentUser?.id;
      if (current != null && current != leaving) return;
    }
    await NotificationCaptureService.instance.runAuthTransition(_signOut);
  }

  /// Captured payments exist only on this device until they are sent.
  Future<void> _sendWaitingCaptures(String userId) async {
    final iPhone = SiriShortcutAuthService.instance;
    final iPhoneStatus = await iPhone.getStatus();
    if ((iPhoneStatus['pendingWalletCaptures'] as num? ?? 0) > 0) {
      await iPhone.syncPendingWalletCapturesWithCurrentSession(
        auth: supabase.auth,
        supabaseUrl: Constants.supabaseUrl,
        supabaseAnonKey: Constants.supabaseAnon,
        userId: userId,
      );
    }
    final android = NotificationCaptureService.instance;
    final androidStatus = await android.getPendingCaptureStatus();
    if ((androidStatus['remaining'] as num? ?? 0) > 0) {
      await android.syncPendingCaptures();
    }
  }

  Future<void> _signOut() async {
    final leaving = supabase.auth.currentUser?.id;
    // Someone else may sign in while a step below waits; theirs stays.
    bool replaced() {
      final current = supabase.auth.currentUser?.id;
      return current != null && current != leaving;
    }

    _isLoading = true;
    state = const AppUser(
      uid: '',
      email: '',
      displayName: null,
      photoUrl: null,
    );

    try {
      // Ensure device is unregistered on backend before auth session is cleared.
      // The enclosing transition already blocks capture-triggered refresh.
      try {
        await ref
            .read(deviceRegistrationServiceProvider)
            .unregisterDevice()
            .timeout(deviceTimeout);
      } catch (_) {}
      if (replaced()) return;

      try {
        // The session is gone from this device before the request is sent.
        await supabase.auth
            .signOut()
            .timeout(logoutTimeout, onTimeout: () {});
      } catch (_) {
        if (!replaced()) rethrow;
      }
      if (replaced()) return;
      await SiriShortcutAuthService.instance.clearAuthContext();
      await NotificationCaptureService.instance.clearAuthContext();
    } on AuthException catch (error, stackTrace) {
      appLog('Sign out error: ${error.message}',
          name: 'Auth', error: error, stackTrace: stackTrace);

      // Handle specific refresh token errors
      if (error.message.contains('Refresh Token Not Found') ||
          error.message.contains('Invalid Refresh Token')) {
        // Token is already invalid, clear local state and proceed with logout
        appLog('Refresh token already invalid, proceeding with logout',
            name: 'Auth');
        await SiriShortcutAuthService.instance.clearAuthContext();
        await NotificationCaptureService.instance.clearAuthContext();
        return; // Don't rethrow, allow logout to complete
      }

      rethrow;
    } on SocketException catch (error, stackTrace) {
      appLog('Network error during sign out: $error',
          name: 'Auth', error: error, stackTrace: stackTrace);
      // For network errors during logout, still try to clear local state
      try {
        await SiriShortcutAuthService.instance.clearAuthContext();
        await NotificationCaptureService.instance.clearAuthContext();
        state = const AppUser(
            uid: '', email: '', displayName: null, photoUrl: null);
      } catch (_) {}
      rethrow;
    } catch (error, stackTrace) {
      appLog('Unexpected sign out error',
          name: 'Auth', error: error, stackTrace: stackTrace);
      // Clear local state even if sign out fails
      try {
        state = const AppUser(
            uid: '', email: '', displayName: null, photoUrl: null);
      } catch (_) {}
      rethrow;
    } finally {
      _isLoading = false;
    }
  }

  dispose() {
    _authStateSubscription.cancel();
  }
}

final authAccessTokenProvider = Provider<String?>((ref) {
  ref.watch(authProvider);
  ref.watch(authSessionRenewedSignalProvider);
  return supabase.auth.currentSession?.accessToken;
});

final currentUserIdProvider = Provider<String?>((ref) {
  final user = ref.watch(authProvider);
  final uid = user.uid.trim();
  return uid.isEmpty ? null : uid;
});

/// Format Supabase auth errors into concise, user-facing messages.
///
/// - For [AuthException], this returns [AuthException.message] directly.
/// - For any other error type, this falls back to a cleaned string without
///   Dart exception class prefixes.
String formatAuthErrorMessage(Object error) {
  if (error is AuthException) {
    return error.message;
  }

  final raw = error.toString();
  return raw
      .replaceAll('Exception: ', '')
      .replaceAll('AuthException: ', '')
      .replaceAll('AuthApiException: ', '');
}

/// What the Google or Apple button shows after a failed sign-in, or null when
/// the user closed the sign-in window themselves.
String? socialSignInErrorText(Object error, AppLocalizations l10n) {
  final canceled = switch (error) {
    GoogleSignInException(:final code) =>
      code == GoogleSignInExceptionCode.canceled,
    SignInWithAppleAuthorizationException(:final code) =>
      code == AuthorizationErrorCode.canceled,
    _ => false,
  };
  appLog('Social sign-in ${canceled ? 'canceled' : 'failed'}: $error',
      name: 'Auth');
  if (canceled) return null;
  // Only the server's own answer is written for people.
  return error is AuthApiException ? error.message : l10n.signInFailedTryAgain;
}
