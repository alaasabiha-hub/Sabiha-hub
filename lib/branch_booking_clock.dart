/// Civil clock values returned by the server for the selected branch.
/// Date/time parts intentionally remain timezone-naive appointment values.
class BranchBookingClock {
  final String branchId;
  final String timeZone;
  final DateTime localNow;

  const BranchBookingClock({
    required this.branchId,
    required this.timeZone,
    required this.localNow,
  });

  DateTime get localToday =>
      DateTime(localNow.year, localNow.month, localNow.day);

  DateTime get suggestedDate => localToday.add(const Duration(days: 1));

  bool isFuture(DateTime date, int hour, int minute) =>
      DateTime(date.year, date.month, date.day, hour, minute).isAfter(localNow);

  static BranchBookingClock parse(Map value) {
    final branchId = value['branch_id']?.toString() ?? '';
    final zone = value['time_zone']?.toString() ?? '';
    final now = DateTime.tryParse(value['local_now']?.toString() ?? '');
    if (branchId.isEmpty || zone.isEmpty || now == null || now.isUtc) {
      throw const FormatException('Invalid branch booking clock');
    }
    return BranchBookingClock(
      branchId: branchId,
      timeZone: zone,
      localNow: now,
    );
  }
}
