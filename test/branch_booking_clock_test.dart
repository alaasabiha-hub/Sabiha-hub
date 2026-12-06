import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/branch_booking_clock.dart';

void main() {
  test('uses the branch civil date and time, not a device timezone', () {
    final clock = BranchBookingClock.parse({
      'branch_id': 'branch-qa',
      'time_zone': 'Asia/Dubai',
      'local_now': '2026-11-23T23:40:00',
      'local_today': '2026-11-23',
    });

    expect(clock.localToday, DateTime(2026, 11, 23));
    expect(clock.suggestedDate, DateTime(2026, 11, 24));
    expect(clock.timeZone, 'Asia/Dubai');
    expect(clock.isFuture(DateTime(2026, 11, 24), 0, 5), isTrue);
    expect(clock.isFuture(DateTime(2026, 11, 23), 23, 39), isFalse);
  });

  test('rejects a missing or offset-bearing branch clock', () {
    expect(
      () => BranchBookingClock.parse({
        'branch_id': 'branch-qa',
        'time_zone': 'Asia/Dubai',
        'local_now': '2026-11-23T23:40:00Z',
      }),
      throwsFormatException,
    );
  });
}
