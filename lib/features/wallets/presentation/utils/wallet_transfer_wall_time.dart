import 'package:moneko/core/utils/user_timezone.dart';

DateTime walletTransferWallNow({String? preferredTimezone, DateTime? at}) =>
    toEffectiveWallTime(
      utcOrLocalInstant: at ?? DateTime.now(),
      preferredTimezone: preferredTimezone,
    );
