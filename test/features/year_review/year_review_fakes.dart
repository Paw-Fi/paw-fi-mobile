import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/year_review/year_review_status.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

class TestAuth extends Auth {
  TestAuth(this._initial);

  final String _initial;

  @override
  AppUser build() => AppUser(uid: _initial, email: '$_initial@example.com');

  void switchTo(String uid) =>
      state = AppUser(uid: uid, email: '$uid@example.com');
}

/// The server, with a review for whoever is signed in.
class FakeYearReviewApi implements YearReviewApi {
  FakeYearReviewApi(this.status);

  YearReviewStatus? status;
  bool isOffline = false;
  int asked = 0;
  final List<int> dismissed = [];

  @override
  Future<YearReviewStatus?> loadStatus() async {
    asked++;
    if (isOffline) throw Exception('offline');
    return status;
  }

  @override
  Future<void> markDismissed(int year) async {
    if (isOffline) throw Exception('offline');
    dismissed.add(year);
  }
}

const newReview = YearReviewStatus(year: 2026, isOpened: false, isOnHome: true);

Future<List<Override>> yearReviewOverrides(
  FakeYearReviewApi api, {
  String uid = 'robin',
}) async => [
  authProvider.overrideWith(() => TestAuth(uid)),
  sharedPreferencesProvider.overrideWithValue(
    await SharedPreferences.getInstance(),
  ),
  yearReviewApiProvider.overrideWithValue(api),
  networkReachabilityProvider.overrideWith((ref) => const Stream.empty()),
];
