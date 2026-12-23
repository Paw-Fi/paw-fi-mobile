import 'dart:convert';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';

const pendingSpaceLinkKey = 'pending_space_link_v1';

/// Where a Space link opens. The router owns the page; see router.dart.
const spaceLinkLocation = '/space-link';

enum PendingSpaceLinkKind {
  /// An invitation token: previewed, then joined only when the user asks.
  invite,

  /// A Space the sender says the user belongs to.
  space,

  /// "I already joined": the Space is looked up after sign-in.
  joined,
}

/// The Space a link, QR code or notification asked for.
///
/// It says where the user wants to go, never what they may see: the signed-in
/// account's current membership decides that. It names no account, so signing
/// in as someone else resolves it again for that account.
class PendingSpaceLink {
  const PendingSpaceLink.invite(String token)
    : kind = PendingSpaceLinkKind.invite,
      value = token;
  const PendingSpaceLink.space(String householdId)
    : kind = PendingSpaceLinkKind.space,
      value = householdId;
  const PendingSpaceLink.joined()
    : kind = PendingSpaceLinkKind.joined,
      value = '';

  final PendingSpaceLinkKind kind;

  /// The invitation token or the Space id; empty for [joined].
  final String value;

  static PendingSpaceLink? decode(String? raw) {
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw);
      if (json is! Map) return null;
      final value = json['value'];
      return switch (json['kind']) {
        'joined' => const PendingSpaceLink.joined(),
        'invite' when value is String && value.isNotEmpty =>
          PendingSpaceLink.invite(value),
        'space' when value is String && value.isNotEmpty =>
          PendingSpaceLink.space(value),
        _ => null,
      };
    } on FormatException {
      return null;
    }
  }

  String encode() => jsonEncode({'kind': kind.name, 'value': value});

  @override
  bool operator ==(Object other) =>
      other is PendingSpaceLink && other.kind == kind && other.value == value;

  @override
  int get hashCode => Object.hash(kind, value);
}

/// Stored on the device the moment a link arrives, so sign-up, email
/// verification, an OAuth round trip, app lock or a restart cannot lose it.
class PendingSpaceLinkNotifier extends Notifier<PendingSpaceLink?> {
  @override
  PendingSpaceLink? build() => PendingSpaceLink.decode(
    ref.watch(sharedPreferencesProvider).getString(pendingSpaceLinkKey),
  );

  Future<void> open(PendingSpaceLink link) async {
    if (state == link) return;
    state = link;
    await ref
        .read(sharedPreferencesProvider)
        .setString(pendingSpaceLinkKey, link.encode());
  }

  /// Ends [link]. A newer link that arrived meanwhile stays.
  Future<void> finish(PendingSpaceLink link) async {
    if (state != link) return;
    state = null;
    await ref.read(sharedPreferencesProvider).remove(pendingSpaceLinkKey);
  }
}

final pendingSpaceLinkProvider =
    NotifierProvider<PendingSpaceLinkNotifier, PendingSpaceLink?>(
      PendingSpaceLinkNotifier.new,
    );
