import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/plaid/plaid_countries.dart';

final plaidCountryCodeProvider = StateProvider<String>((ref) =>
    plaidCountryOfTimezone(ref.watch(appPreferredTimezoneProvider)) ?? 'US');
