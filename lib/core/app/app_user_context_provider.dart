import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/app_initialization_provider_v2.dart';
import 'package:moneko/core/preview/preview_data.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/features/home/presentation/models/user_contact.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';

final appUserContactProvider = Provider<UserContact?>((ref) {
  final preview = ref.watch(previewModeProvider);
  if (preview.isActive) {
    return PreviewMockData.contact;
  }

  final analyticsContact =
      ref.watch(analyticsProvider.select((state) => state.contact));
  if (analyticsContact != null) {
    return analyticsContact;
  }

  return ref
      .watch(appInitializationV2Provider.select((state) => state.data?.user));
});

/// The one zone every screen reads. Null: the profile is not loaded yet, so
/// the device's zone decides. A loaded profile always gives a usable zone, UTC
/// when it has none (as on the server). A user without a profile row counts as
/// not loaded: the row, with the device's zone, is created after sign-in.
///
/// The preview's entries are dated by the device's clock, so its zone decides
/// there too. In another zone they could be dated later than today.
final appPreferredTimezoneProvider = Provider<String?>(
  (ref) => ref.watch(previewModeProvider).isActive
      ? null
      : ref.watch(appUserContactProvider)?.resolvedTimezone,
);

final appPreferredCurrencyProvider = Provider<String?>((ref) {
  final preferredCurrency =
      ref.watch(appUserContactProvider)?.preferredCurrency;
  final normalized = preferredCurrency?.trim().toUpperCase();
  if (normalized == null || normalized.isEmpty) {
    return null;
  }

  return normalized;
});
