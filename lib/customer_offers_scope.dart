/// A customer-owned offers response is usable only for the identity and load
/// that requested it. Older responses must not overwrite a newer account view.
bool customerOffersResponseIsCurrent({
  required String? requestedCustomerId,
  required String? activeCustomerId,
  required int requestedIdentityRevision,
  required int activeIdentityRevision,
  required int requestRevision,
  required int activeRequestRevision,
}) =>
    requestedCustomerId == activeCustomerId &&
    requestedIdentityRevision == activeIdentityRevision &&
    requestRevision == activeRequestRevision;
