import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/profile/presentation/account_deletion_warning.dart';
import 'package:moneko/features/subscription/data/models/subscription.dart';
import 'package:moneko/features/subscription/data/models/subscription_details.dart';
import 'package:moneko/l10n/app_localizations.dart';

/// What `get-subscription` answers for an account with this row.
SubscriptionDetails _account({
  String provider = 'stripe',
  String plan = 'plus',
  String status = 'active',
  String? stripeSubscriptionId,
  String? storeProductId,
  String? ownership,
  String? boundToUserId,
}) => SubscriptionDetails(
  subscription: Subscription.fromJson({
    'id': 'row',
    'user_id': 'user_1',
    'provider': provider,
    'plan': plan,
    'status': status,
    'stripe_subscription_id': stripeSubscriptionId,
    'store_product_id': storeProductId,
    'app_store_in_app_ownership_type': ownership,
    'bound_to_user_id': boundToUserId,
    'current_period_end': DateTime.now()
        .add(const Duration(days: 20))
        .toIso8601String(),
    'is_system_granted_trial': false,
  }),
  invoices: const [],
);

void main() {
  const none = AccountDeletionSubscriptionNotice.none;
  const endsNow = AccountDeletionSubscriptionNotice.endsWithoutRefund;
  const store = AccountDeletionSubscriptionNotice.cancelInStore;

  test('a store subscriber is told to cancel in the store', () {
    for (final details in [
      _account(provider: 'app_store', storeProductId: 'plus_monthly'),
      _account(
        provider: 'app_store',
        storeProductId: 'plus_yearly',
        ownership: 'PURCHASED',
      ),
      _account(provider: 'play_store', storeProductId: 'plus_monthly'),
      // Access has run out on the server; the store may still be charging.
      _account(provider: 'app_store', status: 'past_due'),
    ]) {
      expect(accountDeletionSubscriptionNotice(details), store);
    }
  });

  test('a subscriber who pays Moneko is told that it ends without refund', () {
    for (final status in ['active', 'trialing', 'past_due']) {
      expect(
        accountDeletionSubscriptionNotice(
          _account(status: status, stripeSubscriptionId: 'sub_1'),
        ),
        endsNow,
        reason: status,
      );
    }
    expect(
      accountDeletionSubscriptionNotice(
        _account(plan: 'premium', stripeSubscriptionId: 'sub_1'),
      ),
      endsNow,
    );
  });

  test('an account that pays nothing gets no subscription sentence', () {
    final nothingBilled = {
      'no subscription row': SubscriptionDetails(invoices: const []),
      'free': _account(plan: 'free'),
      'trial without payment details': _account(status: 'trialing'),
      'trial that ended unpaid': _account(
        status: 'paused',
        stripeSubscriptionId: 'sub_1',
      ),
      'ended at Stripe': _account(
        status: 'canceled',
        stripeSubscriptionId: 'sub_1',
      ),
      'Lifetime, card': _account(plan: 'lifetime'),
      'Lifetime, App Store': _account(provider: 'app_store', plan: 'lifetime'),
      'ended in the store': _account(provider: 'app_store', status: 'canceled'),
      'store row back on free': _account(provider: 'app_store', plan: 'free'),
      // Plus shared by a Space owner copies the owner's provider and plan.
      'borrowed, owner pays Moneko': _account(boundToUserId: 'owner'),
      'borrowed, owner pays the store': _account(
        provider: 'app_store',
        boundToUserId: 'owner',
      ),
    };
    for (final MapEntry(:key, :value) in nothingBilled.entries) {
      expect(accountDeletionSubscriptionNotice(value), none, reason: key);
    }
  });

  test('a subscription that could not be loaded is not taken for none', () {
    // The store keeps charging whoever was not told.
    expect(accountDeletionSubscriptionNotice(null), store);
  });

  test('the sentence comes before the general warning', () {
    final l10n = lookupAppLocalizations(const Locale('en'));
    expect(
      accountDeletionWarning(l10n, _account(provider: 'app_store')),
      '${l10n.deleteAccountStoreSubscriptionWarning}\n\n'
      '${l10n.deleteAccountWarning}',
    );
    expect(
      accountDeletionWarning(l10n, _account(stripeSubscriptionId: 'sub_1')),
      '${l10n.deleteAccountSubscriptionEndsWarning}\n\n'
      '${l10n.deleteAccountWarning}',
    );
    expect(
      accountDeletionWarning(l10n, _account(plan: 'free')),
      l10n.deleteAccountWarning,
    );
    expect(
      l10n.deleteAccountStoreSubscriptionWarning,
      allOf(contains('App Store'), contains('Google Play')),
    );
    expect(
      l10n.deleteAccountSubscriptionEndsWarning,
      allOf(contains('immediately'), contains('without a refund')),
    );
  });

  test('both sentences are translated into every language', () {
    final translations =
        jsonDecode(File('translations.json').readAsStringSync()) as Map;
    final english = lookupAppLocalizations(const Locale('en'));
    expect(AppLocalizations.supportedLocales, hasLength(15));
    for (final locale in AppLocalizations.supportedLocales) {
      final l10n = lookupAppLocalizations(locale);
      final language = locale.countryCode == null
          ? locale.languageCode
          : '${locale.languageCode}_${locale.countryCode}';
      for (final (key, text, englishText) in [
        (
          'deleteAccountStoreSubscriptionWarning',
          l10n.deleteAccountStoreSubscriptionWarning,
          english.deleteAccountStoreSubscriptionWarning,
        ),
        (
          'deleteAccountSubscriptionEndsWarning',
          l10n.deleteAccountSubscriptionEndsWarning,
          english.deleteAccountSubscriptionEndsWarning,
        ),
      ]) {
        final reason = '$key ($language)';
        expect(text.trim(), isNotEmpty, reason: reason);
        // The catalog translators are given holds the same text.
        expect(text, (translations[key] as Map)[language], reason: reason);
        if (language != 'en') expect(text, isNot(englishText), reason: reason);
      }
      // The stores keep their names in every script.
      expect(
        l10n.deleteAccountStoreSubscriptionWarning,
        allOf(contains('App Store'), contains('Google Play')),
        reason: language,
      );
    }
  });
}
