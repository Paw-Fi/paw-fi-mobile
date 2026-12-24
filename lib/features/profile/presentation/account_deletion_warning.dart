import 'package:moneko/features/subscription/data/models/subscription_details.dart';
import 'package:moneko/l10n/app_localizations.dart';

/// What the delete-account dialog has to say about the account's subscription.
enum AccountDeletionSubscriptionNotice {
  /// Nothing is billed: free, Lifetime, a trial without payment details, an
  /// ended subscription, or Plus shared by a Space owner.
  none,

  /// Billed by Moneko: the server ends it with the account, at once and
  /// without a refund.
  endsWithoutRefund,

  /// Billed by a store, which keeps charging after the deletion until the
  /// user cancels there. Also when the subscription is not known.
  cancelInStore,
}

/// [details] is what `get-subscription` answered; null while that is not
/// known (still loading, or it failed).
AccountDeletionSubscriptionNotice accountDeletionSubscriptionNotice(
  SubscriptionDetails? details,
) {
  // Not known is not free: nobody would cancel a store subscription.
  if (details == null) return AccountDeletionSubscriptionNotice.cancelInStore;
  final subscription = details.subscription;
  if (subscription == null) return AccountDeletionSubscriptionNotice.none;

  final plan = subscription.plan?.trim().toLowerCase() ?? '';
  final status = subscription.status?.trim().toLowerCase() ?? '';
  // Plus shared by a Space owner copies the owner's provider and plan; the
  // owner pays for it.
  final isBorrowed = subscription.boundToUserId?.trim().isNotEmpty ?? false;
  if (isBorrowed || plan.isEmpty || plan == 'free' || plan == 'lifetime') {
    return AccountDeletionSubscriptionNotice.none;
  }
  if (subscription.isIap) {
    return status == 'canceled'
        ? AccountDeletionSubscriptionNotice.none
        : AccountDeletionSubscriptionNotice.cancelInStore;
  }
  // A trial without payment details has no Stripe subscription.
  final isBilled =
      subscription.stripeSubscriptionId?.trim().isNotEmpty ?? false;
  return isBilled && const {'active', 'trialing', 'past_due'}.contains(status)
      ? AccountDeletionSubscriptionNotice.endsWithoutRefund
      : AccountDeletionSubscriptionNotice.none;
}

/// The text of the delete-account dialog: what happens to the subscription
/// first, then what the deletion removes.
String accountDeletionWarning(
  AppLocalizations l10n,
  SubscriptionDetails? details,
) {
  final subscriptionSentence = switch (accountDeletionSubscriptionNotice(
    details,
  )) {
    AccountDeletionSubscriptionNotice.cancelInStore =>
      l10n.deleteAccountStoreSubscriptionWarning,
    AccountDeletionSubscriptionNotice.endsWithoutRefund =>
      l10n.deleteAccountSubscriptionEndsWarning,
    AccountDeletionSubscriptionNotice.none => null,
  };
  return [
    if (subscriptionSentence != null) subscriptionSentence,
    l10n.deleteAccountWarning,
  ].join('\n\n');
}
