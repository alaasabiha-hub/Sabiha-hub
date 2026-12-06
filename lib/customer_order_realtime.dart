import 'package:flutter/foundation.dart';

/// Returns whether customer-order Realtime listeners must be rebound.
bool customerOrderRealtimeIdentityChanged(String? previous, String? current) =>
    previous != current;

/// Drops delayed loyalty hints from a prior auth session before they can
/// refresh views for the newly signed-in customer.
bool customerLoyaltyHintBelongsToActiveIdentity({
  required bool mounted,
  required String? hintCustomerId,
  required String? activeCustomerId,
}) => mounted && hintCustomerId != null && hintCustomerId == activeCustomerId;

/// A cashier/loyalty hint must refresh both the legacy points and canonical
/// reward wallet views. Keeping the dispatch together prevents one view from
/// remaining stale after the other has refreshed.
void refreshCustomerLoyaltyViews({
  required bool isCurrent,
  required VoidCallback refreshOffers,
  required VoidCallback refreshRewardWallet,
}) {
  if (!isCurrent) return;
  refreshRewardWallet();
  refreshOffers();
}

/// A newly authenticated customer must get a fresh history read after rebinding.
/// Signing out clears state but must not start a read without an identity.
bool shouldReloadCustomerOrdersAfterAuthChange(
  String? previous,
  String? current,
) => current != null && customerOrderRealtimeIdentityChanged(previous, current);
