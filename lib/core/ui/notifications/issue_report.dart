import 'dart:async';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/services/support_ticket_service.dart';
import 'package:moneko/core/utils/text_sanitizer.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Only machine context belongs here, never a request body or a record snapshot.
Map<String, dynamic> safeIssueContext(Map<String, dynamic> context) {
  const keys = {
    'feature',
    'operation',
    'functionName',
    'code',
    'errorCode',
    'requestId',
    'request_id',
    'clientMutationId',
    'entityType',
    'status',
    'attemptCount',
    'scopeType',
    'householdId',
    'displayCurrency',
    'selectedCurrencies',
    'currency',
    'periodStart',
    'periodEnd',
    'financialMonthStartDay',
    'timezone',
  };
  return Map.unmodifiable({
    for (final entry in context.entries)
      if (keys.contains(entry.key) &&
          (entry.value is String || entry.value is num || entry.value is bool))
        entry.key: entry.value is String
            ? redactIssueText(entry.value as String)
            : entry.value,
    // Android Keystore (KeyMint) numeric error code; numbers only.
    if (context['keyStoreErrorCode'] is num)
      'keyStoreErrorCode': context['keyStoreErrorCode'],
    if (context['selectedCurrencies'] is List)
      'selectedCurrencies': List.unmodifiable(
        (context['selectedCurrencies'] as List)
            .whereType<String>()
            .take(20)
            .map(redactIssueText),
      ),
  });
}

/// Fail closed for structured dumps and credential-bearing text. Keep the
/// pre-normalization error, but not secrets embedded in it.
String redactIssueText(String input) {
  var text = sanitizeUtf16(input);
  final lower = text.toLowerCase();
  for (final marker in const [
    'authorization',
    'bearer ',
    'access_token',
    'refresh_token',
    'apikey',
    'api_key',
    'api key',
    'password',
    'secret',
    'cookie',
    'session=',
    'token=',
    'token:',
    'accesstoken',
    'refreshtoken',
    'session(',
    'jwt',
  ]) {
    final index = lower.indexOf(marker);
    if (index >= 0 && index < text.length) {
      text = '${text.substring(0, index)}[sensitive details omitted]';
    }
  }
  final brace = text.indexOf('{');
  final bracket = text.indexOf('[');
  final cut = [
    brace,
    bracket,
  ].where((i) => i >= 0).fold<int>(text.length, (a, b) => a < b ? a : b);
  if (cut < text.length) {
    text = '${text.substring(0, cut)}[structured details omitted]';
  }
  final words = text
      .split(' ')
      .map((word) {
        if (word.contains('@') || word.startsWith('eyJ')) return '[redacted]';
        if (word.contains('://')) return '[URL omitted]';
        return word;
      })
      .join(' ');
  final bounded = words.length > 8000 ? words.substring(0, 8000) : words;
  return sanitizeUtf16(
    bounded.isEmpty ? '[sensitive details omitted]' : bounded,
  );
}

Map<String, dynamic> issueErrorDetails(Object error) {
  Map<String, dynamic> details = {};
  String original;
  if (error is FunctionException) {
    final body = error.details;
    if (body is Map) {
      details = safeIssueContext({
        for (final entry in body.entries)
          if (entry.key is String) entry.key as String: entry.value,
      });
      final message = body['message'] ?? body['error'];
      original = message is String
          ? message
          : (error.reasonPhrase ?? 'Edge Function failed');
    } else {
      original = body is String
          ? body
          : (error.reasonPhrase ?? 'Edge Function failed');
    }
    details = {...details, 'status': error.status};
  } else if (error is PostgrestException) {
    original = error.message;
    details = {'code': error.code};
  } else if (error is AuthException) {
    original = error.message;
    details = {'code': error.code, 'status': error.statusCode};
  } else if (error is StorageException) {
    original = error.message;
    details = {'status': error.statusCode};
  } else if (error is PlatformException) {
    original = error.message ?? error.code;
    details = {'code': error.code};
  } else if (error is FormatException) {
    original = error.message;
  } else if (error is ArgumentError) {
    original = error.message is String
        ? error.message as String
        : 'Invalid argument';
  } else if (error is Map<String, dynamic>) {
    details = safeIssueContext(error);
    final message = error['message'] ?? error['error'];
    original = message is String ? message : 'Backend error';
  } else {
    original = error.toString();
  }
  return Map.unmodifiable({
    'type': error.runtimeType.toString(),
    'original': redactIssueText(original),
    ...safeIssueContext(details),
  });
}

String safeIssueRoute(String route) {
  const segments = {
    'dashboard',
    'home',
    'wallets',
    'pockets',
    'accounts',
    'recurring',
    'settings',
    'profile',
    'support',
    'login',
    'signup',
    'register',
    'auth',
    'callback',
    'email-import-settings',
    'transactions',
    'details',
    'households',
    'invites',
    'join',
    'create',
    'edit',
    'plus-locked',
    'plan-selection',
    'onboarding',
    'browse',
    'insights',
    'calendar',
    'reports',
    'categories',
    'app-lock',
    'error',
    'import',
    'bank-connections',
    'currency-rates',
    'ai-scenarios',
    'account',
    'terms',
    'privacy',
  };
  return route
      .split('?')
      .first
      .split('#')
      .first
      .split('/')
      .map((part) => part.isEmpty || segments.contains(part) ? part : '<id>')
      .join('/');
}

final issueReportDeviceProvider =
    Provider<Future<Map<String, dynamic>> Function()>(
      (ref) => collectIssueDevice,
    );

Future<Map<String, dynamic>> collectIssueDevice() async {
  final result = <String, dynamic>{'platform': defaultTargetPlatform.name};
  try {
    final info = await PackageInfo.fromPlatform().timeout(
      const Duration(seconds: 3),
    );
    result['appVersion'] = '${info.version}+${info.buildNumber}';
  } catch (_) {
    result['appVersion'] = 'unavailable';
  }
  try {
    final plugin = DeviceInfoPlugin();
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      final info = await plugin.androidInfo.timeout(const Duration(seconds: 3));
      result.addAll({
        'model': info.model,
        'osVersion': info.version.release,
        'sdk': info.version.sdkInt,
        'isPhysicalDevice': info.isPhysicalDevice,
      });
    } else if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      final info = await plugin.iosInfo.timeout(const Duration(seconds: 3));
      result.addAll({
        'model': info.utsname.machine,
        'osVersion': info.systemVersion,
        'isPhysicalDevice': info.isPhysicalDevice,
      });
    }
  } catch (_) {
    result['deviceInfo'] = 'unavailable';
  }
  return Map.unmodifiable(result);
}

enum IssueReportState { ready, sending, sent, failed }

dynamic _freezeIssueValue(dynamic value) {
  if (value is Map<String, dynamic>) {
    return Map<String, dynamic>.unmodifiable(
      value.map((key, value) => MapEntry(key, _freezeIssueValue(value))),
    );
  }
  if (value is List) {
    return List<dynamic>.unmodifiable(value.map(_freezeIssueValue));
  }
  return value;
}

/// Owns one toast's immutable evidence and submission, independently of routes.
class IssueReport extends ValueNotifier<IssueReportState> {
  IssueReport({
    required this.actorId,
    required Map<String, dynamic> snapshot,
    required this.device,
    required this.currentActor,
    required this.submit,
    this.timeout = const Duration(seconds: 20),
  }) : snapshot = _freezeIssueValue(snapshot) as Map<String, dynamic>,
       super(IssueReportState.ready);

  final String? actorId;
  final Map<String, dynamic> snapshot;
  final Future<Map<String, dynamic>> device;
  final String? Function() currentActor;
  final Future<void> Function(Map<String, dynamic>, String) submit;
  final Duration timeout;
  Future<void>? _inFlight;
  int _attempt = 0;

  static IssueReport capture(
    BuildContext context,
    String message, {
    Object? originalError,
    String? originalActorId,
    StackTrace? stackTrace,
    String? displayedMessage,
    Map<String, dynamic> diagnostics = const {},
  }) {
    SupabaseClient? client;
    ProviderContainer? container;
    try {
      client = Supabase.instance.client;
    } catch (_) {}
    try {
      container = ProviderScope.containerOf(context, listen: false);
    } catch (_) {}
    final activeActor = client?.auth.currentUser?.id;
    final actor = originalActorId ?? activeActor;
    final now = DateTime.now();
    var route = ModalRoute.of(context)?.settings.name;
    try {
      route = GoRouterState.of(context).matchedLocation;
    } catch (_) {}
    final originStack =
        stackTrace ??
        (originalError is Error ? originalError.stackTrace : null);
    final snapshot = <String, dynamic>{
      'schemaVersion': 1,
      'actorId': actor,
      'occurredAt': now.toUtc().toIso8601String(),
      'timezone': now.timeZoneName,
      'utcOffsetMinutes': now.timeZoneOffset.inMinutes,
      'locale': Localizations.maybeLocaleOf(context)?.toLanguageTag(),
      'route': actor != activeActor
          ? 'unavailable_actor_changed'
          : route == null
          ? 'unavailable'
          : safeIssueRoute(route),
      'error': issueErrorDetails(originalError ?? message),
      'displayedMessage': redactIssueText(displayedMessage ?? message),
      'stack': redactIssueText((originStack ?? StackTrace.current).toString()),
      'stackSource': originStack == null
          ? 'toast_capture_not_exception'
          : 'origin_or_catch',
      'context': safeIssueContext(diagnostics),
      'scopeType': 'unavailable',
      'displayCurrency': 'unavailable',
    };
    try {
      if (actor != null && actor == activeActor && container != null) {
        if (container.exists(householdScopeProvider)) {
          final scope = container.read(householdScopeProvider);
          snapshot.addAll({
            'scopeType': scope.activeAccountType.name,
            'householdId': scope.activeAccountHouseholdId,
          });
        }
        if (container.exists(homeFilterProvider)) {
          final filter = container.read(homeFilterProvider);
          snapshot.addAll({
            'displayCurrency': filter.selectedCurrency,
            'selectedCurrencies': filter.normalizedSelectedCurrencies,
          });
        }
      }
    } catch (_) {
      /* Diagnostics must never prevent an error being shown. */
    }
    final capturedClient = client;
    final service = container != null && capturedClient != null
        ? container.read(supportTicketServiceProvider)
        : capturedClient == null
        ? null
        : SupportTicketService(capturedClient);
    final collector =
        container?.read(issueReportDeviceProvider) ?? collectIssueDevice;
    final device = Future.sync(collector)
        .timeout(const Duration(seconds: 8))
        .then<Map<String, dynamic>>(
          (value) => Map.unmodifiable({
            for (final key in const [
              'platform',
              'appVersion',
              'model',
              'osVersion',
              'sdk',
              'isPhysicalDevice',
              'deviceInfo',
            ])
              if (value[key] is String ||
                  value[key] is num ||
                  value[key] is bool)
                key: value[key] is String
                    ? redactIssueText(value[key] as String)
                    : value[key],
          }),
          onError: (Object _, StackTrace __) => <String, dynamic>{
            'platform': defaultTargetPlatform.name,
            'deviceInfo': 'unavailable',
          },
        );
    return IssueReport(
      actorId: actor,
      snapshot: snapshot,
      device: device,
      currentActor: () => capturedClient?.auth.currentUser?.id,
      submit: (diagnostics, actor) async {
        if (service == null) throw StateError('Support unavailable');
        await service.submitTicket(
          type: SupportTicketType.bug,
          message: 'Mobile error report: ${diagnostics['error']['original']}',
          diagnostics: diagnostics,
          expectedActorId: actor,
          metadata: {'diagnosticSchemaVersion': 1},
          appVersion: diagnostics['device']['appVersion'] as String?,
          platform: diagnostics['device']['platform'] as String?,
          source: 'mobile_error_toast',
        );
      },
    );
  }

  Future<void> send() async {
    if (_inFlight != null || value == IssueReportState.sent) return;
    if (actorId == null || actorId!.isEmpty) {
      value = IssueReportState.failed;
      return;
    }
    if (currentActor() != actorId) {
      value = IssueReportState.failed;
      return;
    }
    value = IssueReportState.sending;
    final attempt = ++_attempt;
    final operation = () async {
      final info = await device;
      if (currentActor() != actorId) {
        if (attempt == _attempt) value = IssueReportState.failed;
        return;
      }
      await submit({...snapshot, 'device': info}, actorId!);
      if (attempt == _attempt) {
        value = currentActor() == actorId
            ? IssueReportState.sent
            : IssueReportState.failed;
      }
    }();
    _inFlight = operation;
    try {
      await operation.timeout(timeout);
    } catch (_) {
      value = IssueReportState.failed;
    } finally {
      _inFlight = null;
      notifyListeners();
    }
  }

  bool get canSend => _inFlight == null && value != IssueReportState.sent;
}
