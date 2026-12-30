import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart'
    show supabaseClientProvider;
import 'package:moneko/features/profile/presentation/providers/user_profile_provider.dart';
import 'package:uuid/uuid.dart';

/// What is known of people's pictures, by user id; null when they have none.
/// [round] goes up when everyone has to be asked for again.
typedef KnownAvatars = ({int round, Map<String, String?> urls});

final avatarUrlsProvider = NotifierProvider<AvatarUrls, KnownAvatars>(
  AvatarUrls.new,
);

/// The pictures of the people this session shows, kept in memory: a redraw or
/// another page asks nothing. Everyone drawn together goes into one request,
/// each person once until [askAgain].
///
/// The own picture comes with the own profile, the members of a Space bring
/// theirs along ([remember]). Another account starts with nothing.
class AvatarUrls extends Notifier<KnownAvatars> {
  final _asked = <String>{};
  final _waiting = <String>{};
  Object _session = Object();
  String _viewer = '';

  @override
  KnownAvatars build() {
    _viewer = ref.watch(currentUserIdProvider) ?? '';
    _startOver();
    ref.onDispose(_startOver);
    if (_viewer.isEmpty) return (round: 0, urls: const {});

    final ownProfile = userProfileProvider(_viewer);
    ref.listen(ownProfile, (_, next) {
      if (next case AsyncData(isLoading: false, value: final profile?)) {
        remember({_viewer: profile.avatarUrl});
      }
    });
    ref.listen(networkReachabilityProvider, (before, now) {
      if (before?.valueOrNull == false && now.valueOrNull == true) askAgain();
    });
    final profile = ref.read(ownProfile).valueOrNull;
    return (
      round: 0,
      urls: profile == null ? const {} : {_viewer: profile.avatarUrl},
    );
  }

  /// Answers to requests from before are dropped.
  void _startOver() {
    _session = Object();
    _asked.clear();
    _waiting.clear();
  }

  /// Someone shows [userId]. Asks for them unless that already happened.
  void need(String userId) {
    if (_viewer.isEmpty || userId == _viewer || !_asked.add(userId)) return;
    if (_waiting.isEmpty) scheduleMicrotask(_askForWaiting);
    _waiting.add(userId);
  }

  Future<void> _askForWaiting() async {
    if (_waiting.isEmpty) return;
    final session = _session;
    final userIds = _waiting.toList(growable: false);
    _waiting.clear();
    try {
      final rows = await ref
          .read(supabaseClientProvider)
          .from('users')
          .select('id, avatar_url')
          .inFilter('id', userIds);
      if (!identical(session, _session)) return;
      remember({
        for (final userId in userIds) userId: null,
        for (final row in rows)
          row['id'] as String: row['avatar_url'] as String?,
      });
    } catch (_) {
      // Unknown is not "has none": asked again when they are shown next.
      if (identical(session, _session)) _asked.removeAll(userIds);
    }
  }

  /// Pictures that came along with other data, or were just saved.
  void remember(Map<String, String?> urls) {
    _asked.addAll(urls.keys);
    state = (round: state.round, urls: {...state.urls, ...urls});
  }

  /// The app was opened again, is back online or a page was pulled down:
  /// people may have new pictures. Everyone shown is asked for once more and
  /// keeps the picture they have until the answer.
  void askAgain() {
    if (_viewer.isEmpty) return;
    _startOver();
    state = (round: state.round + 1, urls: state.urls);
    ref.invalidate(userProfileProvider(_viewer));
  }
}

/// Asks for the picture of one person when it is first shown.
final _askedAvatarUrlProvider = Provider.autoDispose.family<String?, String>((
  ref,
  userId,
) {
  ref.watch(currentUserIdProvider);
  ref.watch(avatarUrlsProvider.select((known) => known.round));
  ref.read(avatarUrlsProvider.notifier).need(userId);
  return ref.watch(avatarUrlsProvider.select((known) => known.urls[userId]));
});

/// Whether [userId] can be someone the server knows; the people of the preview
/// are not.
bool isAccountId(String? userId) =>
    userId != null &&
    Uuid.isValidUUID(
      fromString: userId,
      validationMode: ValidationMode.nonStrict,
    );

/// The picture to show for [userId], null when there is none or it is not
/// known yet. [given] is the one that came along with the data on the page:
/// it is shown until something newer is known, and nothing is asked for it
/// before the app is opened again.
String? watchAvatarUrl(WidgetRef ref, String? userId, {String? given}) {
  final givenUrl = _imageUrlOrNull(given);
  if (userId == null || !isAccountId(userId)) return givenUrl;
  final asks =
      givenUrl == null ||
      ref.watch(avatarUrlsProvider.select((known) => known.round > 0));
  final knownUrl = asks
      ? ref.watch(_askedAvatarUrlProvider(userId))
      : ref.watch(avatarUrlsProvider.select((known) => known.urls[userId]));
  return _imageUrlOrNull(knownUrl) ?? givenUrl;
}

/// People who skipped the picture have the word SKIPPED stored.
String? _imageUrlOrNull(String? url) {
  final trimmed = url?.trim() ?? '';
  return trimmed.startsWith('http://') || trimmed.startsWith('https://')
      ? trimmed
      : null;
}
