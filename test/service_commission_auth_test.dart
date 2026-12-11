import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sabiha_hub/owner_service_commission.dart';

void main() {
  test('same-user token refresh preserves the owner catalogue session', () {
    expect(
      serviceCommissionSessionIsCurrent(
        capturedUserId: 'owner-1',
        hasCurrentSession: true,
        currentUserId: 'owner-1',
      ),
      isTrue,
    );
    expect(
      serviceCommissionAuthEventChangesIdentity(
        event: AuthChangeEvent.tokenRefreshed,
        capturedUserId: 'owner-1',
        nextUserId: 'owner-1',
      ),
      isFalse,
    );
    expect(
      serviceCommissionAuthEventChangesIdentity(
        event: AuthChangeEvent.userUpdated,
        capturedUserId: 'owner-1',
        nextUserId: 'owner-1',
      ),
      isFalse,
    );
  });

  test('sign out and switching users still invalidate the owner screen', () {
    expect(
      serviceCommissionSessionIsCurrent(
        capturedUserId: 'owner-1',
        hasCurrentSession: false,
        currentUserId: null,
      ),
      isFalse,
    );
    expect(
      serviceCommissionAuthEventChangesIdentity(
        event: AuthChangeEvent.signedOut,
        capturedUserId: 'owner-1',
        nextUserId: null,
      ),
      isTrue,
    );
    expect(
      serviceCommissionAuthEventChangesIdentity(
        event: AuthChangeEvent.signedIn,
        capturedUserId: 'owner-1',
        nextUserId: 'employee-2',
      ),
      isTrue,
    );
  });
}
