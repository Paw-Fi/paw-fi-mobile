import 'package:moneko/features/privacy/data/ai_processing_consent_repository.dart';

/// An account whose choice about AI the test decides, and what this device
/// keeps of it.
class FakeAiConsent implements AiProcessingConsentRepository {
  FakeAiConsent([bool? isAllowed]) {
    decide(isAllowed);
  }

  /// What the account has decided, null while it has never been asked.
  AiProcessingConsent? account;

  /// The copies on this device by user ID.
  final device = <String, AiProcessingConsent>{};

  /// What the account was told to be, in order.
  final saves = <bool>[];
  int reads = 0;

  /// The answers of the server when it does more than keep the choice.
  Future<AiProcessingConsent?> Function()? onRead;
  Future<AiProcessingConsent> Function(bool isAllowed)? onSave;

  /// Decides on another device.
  void decide(bool? isAllowed) => account = isAllowed == null
      ? null
      : AiProcessingConsent(isAllowed: isAllowed);

  @override
  AiProcessingConsent? stored(String userId) => device[userId];

  @override
  Future<void> store(String userId, AiProcessingConsent? consent) async {
    if (consent == null) {
      device.remove(userId);
    } else {
      device[userId] = consent;
    }
  }

  @override
  Future<AiProcessingConsent?> read(String userId) async {
    reads++;
    return onRead == null ? account : await onRead!();
  }

  @override
  Future<AiProcessingConsent> save(bool isAllowed) async {
    saves.add(isAllowed);
    final consent = onSave == null
        ? AiProcessingConsent(isAllowed: isAllowed)
        : await onSave!(isAllowed);
    return account = consent;
  }
}
