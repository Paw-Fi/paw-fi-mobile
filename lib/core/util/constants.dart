import 'package:flutter_dotenv/flutter_dotenv.dart';

abstract class Constants {
  // Load values at access time so they reflect dotenv.load() that happens during app init.
  static String get supabaseUrl => dotenv.env['SUPABASE_URL'] ?? '';
  static String get supabaseAnon => dotenv.env['SUPABASE_ANON_KEY'] ?? '';
  static String get logoDevPublishableKey =>
      dotenv.env['LOGO_DEV_PUBLISHABLE_KEY'] ?? '';
  static const singleOwnerAuthMigrationKey = 'auth_single_owner_migration_v1';
  static const singleOwnerReauthenticationRequiredKey =
      'auth_single_owner_reauthentication_required_v1';

  // Environment type
  static const String environment =
      String.fromEnvironment('ENV', defaultValue: 'production');
  static bool get isDevelopment => environment == 'development';
  static bool get isProduction => environment == 'production';

  // Subscription & Referral
  static const int discordVoucherMonths = 12;

  // Subscription pricing (USD)
  static const double subscriptionMonthlyPrice = 10.99;
  static const double subscriptionMonthlyOriginalPrice = 17.99;
  static const double subscriptionYearlyPrice = 79.99;
  static const double subscriptionYearlyOriginalPrice = 131.88;
  static const double subscriptionPremiumMonthlyPrice = 7.99;
  static const double subscriptionPremiumMonthlyOriginalPrice = 9.99;
  static const double subscriptionPremiumYearlyPrice = 59.99;
  static const double subscriptionPremiumYearlyOriginalPrice = 95.88;
  static const double subscriptionLifetimePrice = 149.99;

  // Checkout URLs
  static String get checkoutBaseUrl =>
      dotenv.env['PAYMENT_CHECKOUT_URL'] ?? 'moneko.io';

  /// Moneko in the browser. The app shows its Year in Review in a web view.
  static String get dashboardUrl =>
      dotenv.env['DASHBOARD_URL'] ?? 'https://dashboard.moneko.io';
}
