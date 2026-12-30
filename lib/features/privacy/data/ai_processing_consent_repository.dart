import 'dart:convert';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// What the consent dialog explains. A new version asks everybody again.
const aiProcessingDisclosureVersion = '2026-12-30.v1';

/// How the server refuses while the account has AI turned off.
const aiProcessingOffCode = 'AI_PROCESSING_OFF';

final aiProcessingConsentRepositoryProvider =
    Provider<AiProcessingConsentRepository>(
      (ref) => AiProcessingConsentRepository(
        () => Supabase.instance.client,
        () => ref.read(sharedPreferencesProvider),
      ),
    );

/// Whether an account lets Moneko send its data to AI. The account decides for
/// all its devices and for everything the server does for it. This device keeps
/// a copy, which works at once and without a connection.
class AiProcessingConsentRepository {
  const AiProcessingConsentRepository(this._client, this._preferences);

  static const _timeout = Duration(seconds: 10);

  final SupabaseClient Function() _client;
  final SharedPreferences Function() _preferences;

  static String storageKey(String userId) => 'ai_processing_consent_v1_$userId';

  /// The copy on this device, null when there is none.
  AiProcessingConsent? stored(String userId) {
    final text = _preferences().getString(storageKey(userId));
    if (text == null) return null;
    try {
      return AiProcessingConsent.fromJson(jsonDecode(text));
    } on FormatException {
      // Up to version 6.0.5 every device decided for itself.
      return null;
    }
  }

  Future<void> store(String userId, AiProcessingConsent? consent) async {
    final key = storageKey(userId);
    if (consent == null) {
      await _preferences().remove(key);
    } else {
      await _preferences().setString(key, jsonEncode(consent.toJson()));
    }
  }

  /// What the account has decided, null when it has never been asked.
  Future<AiProcessingConsent?> read(String userId) async {
    final row = await _client()
        .from('ai_processing_choices')
        .select()
        .eq('user_id', userId)
        .maybeSingle()
        .timeout(_timeout);
    return row == null ? null : AiProcessingConsent.fromJson(row);
  }

  /// Decides for the signed-in account.
  Future<AiProcessingConsent> save(bool isAllowed) async {
    final row = await _client()
        .rpc(
          'set_ai_processing_choice_v1',
          params: {
            'p_is_allowed': isAllowed,
            'p_disclosure_version': aiProcessingDisclosureVersion,
          },
        )
        .timeout(_timeout);
    return AiProcessingConsent.fromJson(row);
  }
}

class AiProcessingConsent {
  const AiProcessingConsent({
    required this.isAllowed,
    this.disclosureVersion = aiProcessingDisclosureVersion,
  });

  factory AiProcessingConsent.fromJson(Object? json) => switch (json) {
    {
      'is_allowed': final bool isAllowed,
      'disclosure_version': final String disclosureVersion,
    } =>
      AiProcessingConsent(
        isAllowed: isAllowed,
        disclosureVersion: disclosureVersion,
      ),
    _ => throw const FormatException('Invalid AI choice'),
  };

  final bool isAllowed;
  final String disclosureVersion;

  /// A yes to what the dialog explains today.
  bool get isCurrent =>
      isAllowed && disclosureVersion == aiProcessingDisclosureVersion;

  Map<String, Object> toJson() => {
    'is_allowed': isAllowed,
    'disclosure_version': disclosureVersion,
  };
}
