/// The employee's month as the web Monthly Summary works it out: one status
/// per day, the day counts, and the hour figures.
///
/// The server does the arithmetic (credited hours, leave halves, holidays,
/// regularisations); the app only draws it. That is why the hour account is
/// built from this rather than from the older hour-account row: the two
/// disagree whenever a day was regularised or its hours were edited.
library;

/// One day of the day-wise calendar.
class SummaryDay {
  const SummaryDay({
    required this.date,
    required this.status,
    required this.code,
    required this.label,
    this.detail = '',
    this.seconds = 0,
    this.hours = '',
    this.conflict = false,
    this.reason = '',
    this.resolved = false,
    this.ahead = false,
  });

  final DateTime date;

  /// `present`, `half_present`, `half_absent`, `short`, `absent`,
  /// `paid_leave`, `unpaid_leave`, `holiday`, ... as the server names them.
  final String status;

  /// The summary's short code: P, HD, HA, PH, SH, A, PL, UL, H, OT.
  final String code;
  final String label;

  /// The day's clock times, e.g. `09:02 - 18:10`.
  final String detail;
  final int seconds;

  /// `8h 30m`; empty when the day has no hours.
  final String hours;

  /// The day still needs a decision (the punches clash with a leave, say).
  final bool conflict;
  final String reason;
  final bool resolved;

  /// A day still to come that is already known (leave, a holiday).
  final bool ahead;

  static SummaryDay? fromJson(Object? value) {
    if (value is! Map<String, dynamic>) return null;
    final raw = value['date'];
    final date = raw is String ? DateTime.tryParse(raw) : null;
    if (date == null) return null;
    String text(String key) => value[key] is String ? value[key] as String : '';
    return SummaryDay(
      date: DateTime(date.year, date.month, date.day),
      status: text('status'),
      code: text('code'),
      label: text('label'),
      detail: text('detail'),
      seconds: value['seconds'] is num ? (value['seconds'] as num).toInt() : 0,
      hours: text('hours'),
      conflict: value['conflict'] == true,
      reason: text('reason'),
      resolved: value['resolved'] == true,
      ahead: value['ahead'] == true,
    );
  }
}

class MonthlySummary {
  const MonthlySummary({
    required this.month,
    required this.days,
    this.present = 0,
    this.absent = 0,
    this.paidLeave = 0,
    this.unpaidLeave = 0,
    this.weekOff = 0,
    this.holiday = 0,
    this.upcoming = 0,
    this.conflict = 0,
    this.workedSeconds = 0,
    this.expectedSeconds = 0,
    this.pendingSeconds = 0,
    this.overtimeSeconds = 0,
  });

  final DateTime month;
  final List<SummaryDay> days;

  /// Day counts; half days count as .5.
  final num present;
  final num absent;
  final num paidLeave;
  final num unpaidLeave;
  final num weekOff;
  final num holiday;
  final num upcoming;
  final num conflict;

  final int workedSeconds;
  final int expectedSeconds;
  final int pendingSeconds;
  final int overtimeSeconds;

  /// The day counts the calendar header shows: "6", "2.5".
  static String count(num value) =>
      value % 1 == 0 ? '${value.toInt()}' : value.toStringAsFixed(1);

  SummaryDay? dayOn(DateTime date) {
    for (final d in days) {
      if (d.date.year == date.year &&
          d.date.month == date.month &&
          d.date.day == date.day) {
        return d;
      }
    }
    return null;
  }

  /// `"142:05"`, the shape the hour account card reads.
  static String hhmm(int seconds) {
    final minutes = seconds ~/ 60;
    return '${minutes ~/ 60}:${(minutes % 60).toString().padLeft(2, '0')}';
  }

  static MonthlySummary? fromJson(Object? body, DateTime month) {
    if (body is! Map<String, dynamic>) return null;
    final counts = body['counts'] is Map ? body['counts'] as Map : const {};
    final hours = body['hours'] is Map ? body['hours'] as Map : const {};
    num number(Map source, String key) =>
        source[key] is num ? source[key] as num : 0;
    final days = body['days'];
    return MonthlySummary(
      month: month,
      days: days is List
          ? days.map(SummaryDay.fromJson).whereType<SummaryDay>().toList()
          : const [],
      present: number(counts, 'present'),
      absent: number(counts, 'absent'),
      paidLeave: number(counts, 'paid_leave'),
      unpaidLeave: number(counts, 'unpaid_leave'),
      weekOff: number(counts, 'week_off'),
      holiday: number(counts, 'holiday'),
      upcoming: number(counts, 'upcoming'),
      conflict: number(counts, 'conflict'),
      workedSeconds: number(hours, 'worked_seconds').toInt(),
      expectedSeconds: number(hours, 'expected_seconds').toInt(),
      pendingSeconds: number(hours, 'pending_seconds').toInt(),
      overtimeSeconds: number(hours, 'overtime_seconds').toInt(),
    );
  }
}
