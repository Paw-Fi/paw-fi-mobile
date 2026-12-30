import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/privacy/data/ai_processing_consent_repository.dart';

final aiConsentUserIdProvider = Provider<String>(
  (ref) => ref.watch(authProvider.select((user) => user.uid)),
);

/// Whether the signed-in account lets Moneko send its data to AI. The choice
/// belongs to the current auth lifetime.
final aiProcessingConsentProvider =
    StateNotifierProvider<
      AiProcessingConsentNotifier,
      AiProcessingConsentState
    >((ref) {
      final userId = ref.watch(aiConsentUserIdProvider);
      final notifier = AiProcessingConsentNotifier(
        userId,
        ref.watch(aiProcessingConsentRepositoryProvider),
        () => ref.read(aiConsentUserIdProvider) == userId,
      );
      ref.listen(authProvider.select((user) => user.uid), (_, next) {
        if (next != userId) notifier._accountEnded = true;
      });
      unawaited(notifier.refresh());
      return notifier;
    });

class AiProcessingConsentState {
  const AiProcessingConsentState({
    this.consent,
    this.isKnown = false,
    this.isUnreadable = false,
    this.isSaving = false,
  });

  /// Null until it is known, and while the account has never been asked.
  final AiProcessingConsent? consent;

  /// The account has told its choice, now or earlier on this device.
  final bool isKnown;

  /// The account could not be asked for its choice and it is not [isKnown].
  final bool isUnreadable;
  final bool isSaving;

  bool get mayProcess => consent?.isCurrent == true;

  /// The choice that still counts, null when there is a need to ask.
  bool? get choice => switch (consent) {
    null => null,
    final consent when consent.isAllowed && !consent.isCurrent => null,
    final consent => consent.isAllowed,
  };
}

class AiProcessingConsentNotifier
    extends StateNotifier<AiProcessingConsentState> {
  AiProcessingConsentNotifier(
    this.userId,
    this._repository,
    this._isCurrentActor,
  ) : super(_stored(userId, _repository));

  static AiProcessingConsentState _stored(
    String userId,
    AiProcessingConsentRepository repository,
  ) {
    final consent = userId.isEmpty ? null : repository.stored(userId);
    return AiProcessingConsentState(consent: consent, isKnown: consent != null);
  }

  final String userId;
  final AiProcessingConsentRepository _repository;
  final bool Function() _isCurrentActor;
  Future<void>? _reading;
  Future<bool>? disclosureRequest;
  bool _accountEnded = false;

  /// Counts what the account has told. An answer to an earlier question is out
  /// of date.
  int _revision = 0;

  bool get isCurrentActor =>
      mounted && !_accountEnded && userId.isNotEmpty && _isCurrentActor();

  /// Whether AI may be used now. What is known counts at once, also without a
  /// connection, and the account is read behind it: when it said no on another
  /// device, what is running here stops. The server refuses in any case.
  Future<bool> refresh() async {
    if (!isCurrentActor) return false;
    final reading = _reading ??= _read().whenComplete(() => _reading = null);
    if (!state.isKnown) await reading;
    return isCurrentActor && state.mayProcess;
  }

  Future<void> _read() async {
    final revision = _revision;
    try {
      final consent = await _repository.read(userId);
      if (isCurrentActor && !state.isSaving && revision == _revision) {
        _accept(consent);
      }
    } catch (_) {
      if (isCurrentActor && !state.isKnown) {
        state = const AiProcessingConsentState(isUnreadable: true);
      }
    }
  }

  /// Decides for the account. A yes counts once the server has it. A no stops
  /// this device at once and is taken back when the server did not get it: the
  /// other devices and the chats would go on using AI.
  Future<bool> setAllowed(bool isAllowed) async {
    if (!isCurrentActor || state.isSaving) return false;
    final previous = state;
    state = AiProcessingConsentState(
      consent: isAllowed
          ? previous.consent
          : const AiProcessingConsent(isAllowed: false),
      isKnown: previous.isKnown,
      isSaving: true,
    );
    try {
      final consent = await _repository.save(isAllowed);
      if (!isCurrentActor) return false;
      _accept(consent);
      return true;
    } catch (_) {
      if (isCurrentActor) state = previous;
      return false;
    }
  }

  void _accept(AiProcessingConsent? consent) {
    _revision++;
    state = AiProcessingConsentState(consent: consent, isKnown: true);
    unawaited(_repository.store(userId, consent));
  }
}
