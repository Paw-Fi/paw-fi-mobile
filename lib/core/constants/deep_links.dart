/// Deep link URL constants for the Moneko app
///
/// These URLs are used for:
/// - OAuth authentication callbacks (Google Sign-In)
/// - Payment redirects (Stripe checkout)
/// - Other deep linking scenarios
class DeepLinks {
  DeepLinks._();

  /// Base app scheme for custom deep links
  static const String appScheme = 'moneko';

  /// Supabase OAuth scheme (following Supabase's recommended pattern)
  static const String supabaseScheme = 'io.supabase.moneko';

  // ==================== OAuth Deep Links ====================

  /// OAuth callback URL for Google Sign-In
  /// Format: io.supabase.moneko://login-callback
  ///
  /// This follows Supabase's recommended pattern for mobile OAuth.
  /// Must be whitelisted in Supabase Dashboard → Authentication → URL Configuration
  static const String oauthCallback = '$supabaseScheme://login-callback';

  // ==================== Payment Deep Links ====================

  /// Payment callback base URL
  /// Format: moneko://payment
  ///
  /// The checkout page will append status query parameters:
  /// - moneko://payment?status=success
  /// - moneko://payment?status=failed&error=...
  /// - moneko://payment?status=canceled
  static const String paymentCallback = '$appScheme://payment';

  static const String plaidCallback = '$appScheme://plaid';

  /// Public Moneko Plus pricing page.
  static const String pricingPage = 'https://moneko.io/pricing';

  // ==================== WhatsApp Verification Deep Links ====================

  /// WhatsApp verification callback URL
  /// Format: moneko://verify-whatsapp?otp=123456
  ///
  /// Users receive this link via WhatsApp when they start verification.
  /// The OTP parameter contains the 6-digit verification code.
  static const String whatsappVerification = '$appScheme://verify-whatsapp';

  /// Telegram verification callback URL
  /// Format: moneko://verify-telegram?otp=123456
  ///
  /// Users receive this link via Telegram when they start verification.
  /// The OTP parameter contains the 6-digit verification code.
  static const String telegramVerification = '$appScheme://verify-telegram';

  static String? emailSenderVerificationToken(Uri uri) {
    if (uri.scheme != appScheme ||
        uri.host != 'verify-email-sender' ||
        uri.path.isNotEmpty ||
        uri.hasQuery ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort ||
        !_reviewTokenPattern.hasMatch(uri.fragment)) {
      return null;
    }
    return uri.fragment;
  }

  static String? emailSenderToAdd(Uri uri) {
    if (uri.scheme != appScheme ||
        uri.host != 'add-email-sender' ||
        uri.path.isNotEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort ||
        uri.hasFragment ||
        uri.queryParametersAll.length != 1 ||
        uri.queryParametersAll['email']?.length != 1) {
      return null;
    }
    final email = uri.queryParameters['email']!;
    if (email.length > 320 ||
        !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
      return null;
    }
    return email.toLowerCase();
  }

  // ==================== Household Invitation Deep Links ====================

  /// Household invitation callback URL
  /// Format: moneko://households/join?token=abc123
  ///
  /// Users receive this link via web after accepting an invitation.
  /// The token parameter is used to complete the invitation process.
  static const String householdInvitation = '$appScheme://households/join';

  /// Payment success callback with status parameter
  static String paymentSuccess({String? sessionId}) {
    final params = <String, String>{'status': 'success'};
    if (sessionId != null) params['session_id'] = sessionId;
    return Uri.parse(paymentCallback)
        .replace(queryParameters: params)
        .toString();
  }

  /// Payment failed callback with status and error parameters
  static String paymentFailed(String error) {
    return Uri.parse(paymentCallback).replace(
        queryParameters: {'status': 'failed', 'error': error}).toString();
  }

  /// Payment canceled callback with status parameter
  static String paymentCanceled() {
    return Uri.parse(paymentCallback)
        .replace(queryParameters: {'status': 'canceled'}).toString();
  }

  // ==================== Helper Methods ====================

  /// Check if a URI is an OAuth callback
  static bool isOAuthCallback(Uri uri) {
    return uri.scheme == supabaseScheme && uri.host == 'login-callback';
  }

  /// Check if a URI is a payment callback
  static bool isPaymentCallback(Uri uri) {
    return uri.scheme == appScheme && uri.host == 'payment';
  }

  /// Check if a URI is a WhatsApp verification callback
  static bool isWhatsAppVerification(Uri uri) {
    return uri.scheme == appScheme && uri.host == 'verify-whatsapp';
  }

  /// Check if a URI is a Telegram verification callback
  static bool isTelegramVerification(Uri uri) {
    return uri.scheme == appScheme && uri.host == 'verify-telegram';
  }

  /// Check if a URI is a household invitation callback
  /// Handles both:
  /// - Deep link: moneko://households/join?token=abc123
  /// - Universal link: https://moneko.io/invites/abc123
  static bool isHouseholdInvitation(Uri uri) {
    // Deep link format: moneko://households/join?token=abc123
    if (uri.scheme == appScheme &&
        uri.host == 'households' &&
        uri.path == '/join') {
      return true;
    }

    // Universal link format: https://moneko.io/invites/{token}
    // Also handles: https://www.moneko.io/invites/{token}
    if ((uri.scheme == 'https' || uri.scheme == 'http') &&
        (uri.host == 'moneko.io' || uri.host == 'www.moneko.io') &&
        uri.pathSegments.isNotEmpty &&
        uri.pathSegments.first == 'invites') {
      return true;
    }

    return false;
  }

  /// Validates HTTPS review links and the web fallback's custom app link.
  static bool isImportReview(Uri uri) {
    final isHttpsReview = uri.scheme == 'https' &&
        (uri.host == 'moneko.io' || uri.host == 'www.moneko.io') &&
        uri.pathSegments.length == 2 &&
        uri.pathSegments.first == 'import-review';
    final isCustomReview = uri.scheme == appScheme &&
        uri.host == 'import-review' &&
        uri.pathSegments.length == 1;
    if (!isHttpsReview && !isCustomReview) {
      return false;
    }
    final reviewId =
        isCustomReview ? uri.pathSegments.first : uri.pathSegments[1];
    return isValidImportReviewId(reviewId) &&
        isValidImportReviewSecret(uri.fragment);
  }

  /// The review a notification links to. Only its signed-in owner may open it,
  /// so the link carries no secret, unlike the one in the email.
  /// Format: moneko://import-review/{review_id}
  static String? ownImportReviewId(Uri uri) {
    if (uri.scheme != appScheme ||
        uri.host != 'import-review' ||
        uri.pathSegments.length != 1 ||
        uri.hasFragment) {
      return null;
    }
    final reviewId = uri.pathSegments.first;
    return isValidImportReviewId(reviewId) ? reviewId : null;
  }

  /// Check if a URI opens the linked banks
  /// Format: moneko://bank-connections?connection_id={connection_id}
  static bool isBankConnectionsLink(Uri uri) {
    return uri.scheme == appScheme && uri.host == 'bank-connections';
  }

  /// Only this public HTTPS page may be opened directly from a notification.
  static bool isPricingPage(Uri uri) {
    return uri.scheme == 'https' &&
        (uri.host == 'moneko.io' || uri.host == 'www.moneko.io') &&
        uri.path == '/pricing' &&
        !uri.hasQuery &&
        !uri.hasFragment &&
        uri.userInfo.isEmpty &&
        (!uri.hasPort || uri.port == 443);
  }

  static bool isValidImportReviewId(String value) =>
      _uuidPattern.hasMatch(value);

  static bool isValidImportReviewSecret(String value) =>
      _reviewTokenPattern.hasMatch(value);

  static String? importReviewId(Uri uri) {
    if (!isImportReview(uri)) return null;
    return uri.scheme == appScheme
        ? uri.pathSegments.first
        : uri.pathSegments[1];
  }

  static String? importReviewSecret(Uri uri) =>
      isImportReview(uri) ? uri.fragment : null;

  static final RegExp _uuidPattern = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
    caseSensitive: false,
  );
  static final RegExp _reviewTokenPattern = RegExp(r'^[A-Za-z0-9_-]{43}$');

  /// Check if a URI is an expense deep link
  /// Format: moneko://expense/{expense_id}
  static bool isExpenseLink(Uri uri) {
    return uri.scheme == appScheme &&
        uri.host == 'expense' &&
        uri.pathSegments.isNotEmpty;
  }

  /// Check if a URI is a household deep link
  /// Format: moneko://household/{household_id}
  static bool isHouseholdLink(Uri uri) {
    return uri.scheme == appScheme &&
        uri.host == 'household' &&
        uri.pathSegments.isNotEmpty;
  }

  /// Check if a URI is a budget deep link
  /// Format: moneko://budget/{budget_id}
  static bool isBudgetLink(Uri uri) {
    return uri.scheme == appScheme &&
        uri.host == 'budget' &&
        uri.pathSegments.isNotEmpty;
  }

  /// Check if a URI is a split deep link
  /// Format: moneko://split/{split_id}
  static bool isSplitLink(Uri uri) {
    return uri.scheme == appScheme &&
        uri.host == 'split' &&
        uri.pathSegments.isNotEmpty;
  }

  /// Check if a URI is a recurring deep link
  /// Format: moneko://recurring/{expense_id}
  static bool isRecurringLink(Uri uri) {
    return uri.scheme == appScheme &&
        uri.host == 'recurring' &&
        uri.pathSegments.isNotEmpty;
  }

  /// Check if a URI opens the recurring page root
  /// Format: moneko://recurring
  static bool isRecurringPageLink(Uri uri) {
    return uri.scheme == appScheme &&
        uri.host == 'recurring' &&
        uri.pathSegments.isEmpty;
  }

  /// Check if a URI is a log-expense deep link
  /// Format: moneko://expenses/log
  static bool isLogExpenseLink(Uri uri) {
    return uri.scheme == appScheme &&
        uri.host == 'expenses' &&
        uri.path == '/log';
  }

  /// Widget quick actions
  /// moneko://text
  static bool isWidgetTextLink(Uri uri) {
    return uri.scheme == appScheme && uri.host == 'text';
  }

  /// moneko://camera
  static bool isWidgetCameraLink(Uri uri) {
    return uri.scheme == appScheme && uri.host == 'camera';
  }

  /// moneko://pockets
  static bool isWidgetPocketsLink(Uri uri) {
    return uri.scheme == appScheme && uri.host == 'pockets';
  }

  /// moneko://configure_widget?widgetId=123
  static bool isWidgetConfigureLink(Uri uri) {
    return uri.scheme == appScheme && uri.host == 'configure_widget';
  }

  /// Check if a URI is a home deep link
  /// Format: moneko://home
  static bool isHomeLink(Uri uri) {
    return uri.scheme == appScheme && uri.host == 'home';
  }

  /// Check if a URI is an insights deep link
  /// Format: moneko://insights
  static bool isInsightsLink(Uri uri) {
    return uri.scheme == appScheme && uri.host == 'insights';
  }

  /// Where a Year in Review link opens in the app, or null.
  /// Handles both:
  /// - Deep link: moneko://year-in-review/2026
  /// - The link of the email: https://dashboard.moneko.io/year-in-review/2026
  static String? yearInReviewLocation(Uri uri) {
    // Without the empty part after a "/" at the end.
    final parts = uri.pathSegments.where((part) => part.isNotEmpty).toList();
    final year = switch ((uri.scheme, uri.host, parts)) {
      (appScheme, 'year-in-review', [final year]) => yearInReview(year),
      ('https', 'dashboard.moneko.io', ['year-in-review', final year]) =>
        yearInReview(year),
      _ => null,
    };
    if (year == null) return null;
    final from = uri.queryParameters['from'] == 'email' ? 'email' : 'link';
    return '/year-in-review/$year?from=$from';
  }

  /// The year of a review, or null. The first one is the review of 2026.
  static int? yearInReview(String? text) {
    final year = int.tryParse(text ?? '');
    return year != null && year >= 2026 && year <= 2200 ? year : null;
  }

  static bool isPlaidCallback(Uri uri) {
    return uri.scheme == appScheme && uri.host == 'plaid';
  }

  /// Legacy OAuth callback (kept for backward compatibility)
  /// Format: moneko://auth/callback
  @Deprecated(
      'Use oauthCallback instead. This is kept for backward compatibility.')
  static const String legacyOAuthCallback = '$appScheme://auth/callback';

  /// Check if a URI is a legacy OAuth callback
  static bool isLegacyOAuthCallback(Uri uri) {
    return uri.scheme == appScheme &&
        uri.host == 'auth' &&
        uri.path == '/callback';
  }
}
