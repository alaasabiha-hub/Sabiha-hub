import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/customer_offers_scope.dart';

void main() {
  test(
    'customer offers accept only the active identity and latest request',
    () {
      bool current({
        String? requested = 'customer-a',
        String? active = 'customer-a',
        int requestedIdentity = 3,
        int activeIdentity = 3,
        int request = 8,
        int activeRequest = 8,
      }) => customerOffersResponseIsCurrent(
        requestedCustomerId: requested,
        activeCustomerId: active,
        requestedIdentityRevision: requestedIdentity,
        activeIdentityRevision: activeIdentity,
        requestRevision: request,
        activeRequestRevision: activeRequest,
      );

      expect(current(), isTrue);
      expect(current(active: 'customer-b'), isFalse);
      expect(current(requestedIdentity: 2), isFalse);
      expect(current(request: 7), isFalse);
      expect(current(requested: null, active: null), isTrue);
    },
  );
}
