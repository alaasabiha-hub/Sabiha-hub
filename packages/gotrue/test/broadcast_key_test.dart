import 'package:gotrue/src/broadcast_key.dart';
import 'package:test/test.dart';

void main() {
  test('Auth broadcast channel is isolated per valid tab id', () {
    expect(
      scopedAuthBroadcastChannelName(
        'sb-qa-auth-token',
        'customer-tab-0123456789abcdef',
      ),
      'sb-qa-auth-token-customer-tab-0123456789abcdef',
    );
    expect(
      scopedAuthBroadcastChannelName(
        'sb-qa-auth-token',
        'owner-tab-0123456789abcdef',
      ),
      'sb-qa-auth-token-owner-tab-0123456789abcdef',
    );
  });

  test(
    'missing or malformed tab id fails closed instead of using shared key',
    () {
      expect(scopedAuthBroadcastChannelName('sb-qa-auth-token', null), isNull);
      expect(scopedAuthBroadcastChannelName('sb-qa-auth-token', 'bad'), isNull);
    },
  );
}
