/// The attendance fix requests: a day's punches edited on a timeline and sent
/// to a manager as a request. The server adds up the figures, so the app shows
/// the same numbers as the web editor and never works them out itself.
library;

import 'package:flutter/foundation.dart';

/// `2026-12-21T09:00:00`, the form the server reads and writes punch times in.
String stamp(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-'
    '${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}T'
    '${value.hour.toString().padLeft(2, '0')}:'
    '${value.minute.toString().padLeft(2, '0')}:'
    '${value.second.toString().padLeft(2, '0')}';

String dayKey(DateTime value) => stamp(value).substring(0, 10);

/// What a request for several days made: the days sent, the days skipped for a
/// conflict and the days kept as they are because they hold punches of their own.
typedef SentDays = ({
  List<String> created,
  List<String> skipped,
  List<String> kept,
});

/// The message shown once a request for several days is sent.
String sentSummary(SentDays sent) {
  final count = sent.created.length;
  final parts = [
    '$count ${count == 1 ? 'Request Was' : 'Requests Were'} Sent For Approval',
    if (sent.skipped.isNotEmpty)
      'Skipped For Conflicts: ${sent.skipped.join(', ')}',
    if (sent.kept.isNotEmpty)
      'Kept As They Are: ${sent.kept.join(', ')}',
  ];
  return parts.join('. ');
}

DateTime? parseStamp(Object? value) =>
    value is String ? DateTime.tryParse(value) : null;

/// 0 is a check in, 1 a check out.
const checkIn = 0;
const checkOut = 1;

/// One punch on the timeline: either a punch the day already has ([id] set) or
/// one the person is adding, with what it was so a change can be told apart.
@immutable
class PunchEntry {
  const PunchEntry({
    required this.code,
    required this.time,
    this.id,
    this.source = '',
    this.device = '',
    this.originalCode,
    this.originalTime,
    this.removed = false,
  });

  final int? id;
  final int code;
  final DateTime time;
  final String source;
  final String device;
  final int? originalCode;
  final DateTime? originalTime;
  final bool removed;

  bool get isNew => id == null;
  bool get changed =>
      !isNew && (code != originalCode || time != originalTime) && !removed;

  PunchEntry copyWith({int? code, DateTime? time, bool? removed}) => PunchEntry(
    id: id,
    code: code ?? this.code,
    time: time ?? this.time,
    source: source,
    device: device,
    originalCode: originalCode,
    originalTime: originalTime,
    removed: removed ?? this.removed,
  );

  factory PunchEntry.fromJson(Map<String, dynamic> json) {
    final time = parseStamp(json['time']) ?? DateTime.now();
    final code = (json['code'] as num?)?.toInt() ?? checkIn;
    return PunchEntry(
      id: (json['id'] as num?)?.toInt(),
      code: code,
      time: time,
      source: (json['source'] as String?) ?? '',
      device: (json['device'] as String?) ?? '',
      originalCode: code,
      originalTime: time,
    );
  }
}

/// The edits staged on a day, as the server takes them.
List<Map<String, dynamic>> opsOf(List<PunchEntry> entries) {
  final ops = <Map<String, dynamic>>[];
  for (final e in entries) {
    if (e.isNew) {
      if (!e.removed) {
        ops.add({'op': 'add', 'code': e.code, 'time': stamp(e.time)});
      }
    } else if (e.removed) {
      ops.add({'op': 'delete', 'id': e.id});
    } else if (e.changed) {
      ops.add({
        'op': 'update',
        'id': e.id,
        'code': e.code,
        'time': stamp(e.time),
      });
    }
  }
  return ops;
}

/// The punches of a day with a request's changes drawn on them, the way the
/// web editor opens a request. Moves to another day are not drawn; they are
/// kept and sent back as they were.
List<PunchEntry> withChanges(
  List<PunchEntry> punches,
  List<Map<String, dynamic>> changes,
) {
  final list = [...punches];
  for (final c in changes) {
    final id = (c['id'] as num?)?.toInt();
    final at = list.indexWhere((e) => e.id != null && e.id == id);
    switch (c['op']) {
      case 'add':
        list.add(
          PunchEntry(
            code: (c['code'] as num).toInt(),
            time: parseStamp(c['time']) ?? DateTime.now(),
          ),
        );
      case 'update' when at >= 0:
        list[at] = list[at].copyWith(
          code: (c['code'] as num).toInt(),
          time: parseStamp(c['time']),
        );
      case 'delete' when at >= 0:
        list[at] = list[at].copyWith(removed: true);
    }
  }
  list.sort((a, b) => a.time.compareTo(b.time));
  return list;
}

/// What a day adds up to, worked out by the server.
@immutable
class FixFigures {
  const FixFigures({
    this.firstIn,
    this.lastOut,
    this.worked = '00:00:00',
    this.breakTime = '00:00:00',
    this.pending = '-',
    this.overtime = '-',
    this.pairs = 0,
    this.conflicts = 0,
    this.open = false,
    this.cell = '',
    this.shift = '',
    this.shiftStart,
    this.shiftEnd,
    this.minimumHour,
    this.spans = const [],
    this.opens = const [],
    this.stray = const [],
  });

  final String? firstIn;
  final String? lastOut;
  final String worked;
  final String breakTime;
  final String pending;
  final String overtime;

  /// True when nothing is pending and some overtime was worked.
  bool get showsOvertime =>
      overtime != '-' &&
      overtime != '00:00:00' &&
      (pending == '-' || pending == '00:00:00');
  final int pairs;
  final int conflicts;
  final bool open;

  /// The code the day-wise summary shows for the day: P, HD, SH or A; blank from an older server.
  final String cell;
  final String shift;
  final String? shiftStart;
  final String? shiftEnd;
  final String? minimumHour;
  final List<(DateTime, DateTime)> spans;
  final List<DateTime> opens;

  /// The punches that are in conflict: a check in with another after it, or a lone check out.
  final List<DateTime> stray;

  static const empty = FixFigures();

  /// Whether the day reaches its minimum hours: a full day in the summary.
  bool get met => cell.isNotEmpty
      ? cell == 'P'
      : pending == '00:00:00' && worked != '00:00:00';

  /// "Conflict", "Open", "Complete" or "No Punches".
  String get status => conflicts > 0
      ? 'Conflict'
      : open
      ? 'Open'
      : pairs > 0
      ? 'Complete'
      : 'No Punches';

  factory FixFigures.fromJson(Map<String, dynamic> json) {
    final spans = <(DateTime, DateTime)>[];
    for (final s in (json['spans'] as List? ?? const [])) {
      if (s is List && s.length == 2) {
        final a = parseStamp(s[0]), b = parseStamp(s[1]);
        if (a != null && b != null) spans.add((a, b));
      }
    }
    return FixFigures(
      firstIn: json['first_in'] as String?,
      lastOut: json['last_out'] as String?,
      worked: (json['worked'] as String?) ?? '00:00:00',
      breakTime: (json['break'] as String?) ?? '00:00:00',
      pending: (json['pending'] as String?) ?? '-',
      overtime: (json['overtime'] as String?) ?? '-',
      pairs: (json['pairs'] as num?)?.toInt() ?? 0,
      conflicts: (json['conflicts'] as num?)?.toInt() ?? 0,
      open: json['open'] == true,
      cell: (json['cell'] as String?) ?? '',
      shift: (json['shift'] as String?) ?? '',
      shiftStart: json['shift_start'] as String?,
      shiftEnd: json['shift_end'] as String?,
      minimumHour: json['minimum_hour'] as String?,
      spans: spans,
      opens: [
        for (final o in (json['opens'] as List? ?? const []))
          if (parseStamp(o) != null) parseStamp(o)!,
      ],
      stray: [
        for (final o in (json['stray'] as List? ?? const []))
          if (parseStamp(o) != null) parseStamp(o)!,
      ],
    );
  }
}

@immutable
class FixPerson {
  const FixPerson({required this.id, required this.name, this.avatar});

  final int id;
  final String name;
  final String? avatar;

  factory FixPerson.fromJson(Map<String, dynamic> json) => FixPerson(
    id: (json['id'] as num?)?.toInt() ?? 0,
    name: (json['name'] as String?) ?? '',
    avatar: json['avatar'] as String?,
  );
}

@immutable
class FixRequest {
  const FixRequest({
    required this.id,
    required this.employee,
    required this.day,
    required this.status,
    required this.reason,
    required this.figures,
    this.changes = const [],
    this.rows = const [],
    this.punches = const [],
    this.changeCount = 0,
    this.reviewedBy,
    this.reviewNote = '',
    this.canReview = false,
    this.isOwner = false,
  });

  final int id;
  final FixPerson employee;
  final DateTime day;
  final String status;
  final String reason;
  final FixFigures figures;
  final List<Map<String, dynamic>> changes;
  final List<({String kind, String before, String after})> rows;
  final List<PunchEntry> punches;
  final int changeCount;
  final String? reviewedBy;
  final String reviewNote;
  final bool canReview;
  final bool isOwner;

  bool get waiting => status == 'requested';

  factory FixRequest.fromJson(Map<String, dynamic> json) => FixRequest(
    id: (json['id'] as num).toInt(),
    employee: FixPerson.fromJson(
      (json['employee'] as Map?)?.cast<String, dynamic>() ?? const {},
    ),
    day: DateTime.parse(json['day'] as String),
    status: (json['status'] as String?) ?? 'requested',
    reason: (json['reason'] as String?) ?? '',
    figures: FixFigures.fromJson(
      (json['figures'] as Map?)?.cast<String, dynamic>() ?? const {},
    ),
    changes: [
      for (final c in (json['changes'] as List? ?? const []))
        if (c is Map) c.cast<String, dynamic>(),
    ],
    rows: [
      for (final r in (json['rows'] as List? ?? const []))
        if (r is Map)
          (
            kind: '${r['kind']}',
            before: '${r['before']}',
            after: '${r['after']}',
          ),
    ],
    punches: [
      for (final p in (json['punches'] as List? ?? const []))
        if (p is Map) PunchEntry.fromJson(p.cast<String, dynamic>()),
    ],
    changeCount: (json['change_count'] as num?)?.toInt() ?? 0,
    reviewedBy: json['reviewed_by'] as String?,
    reviewNote: (json['review_note'] as String?) ?? '',
    canReview: json['can_review'] == true,
    isOwner: json['is_owner'] == true,
  );
}

/// The mark on a validated, approved or bulk resolved day.
@immutable
class DaySeal {
  const DaySeal({
    required this.title,
    required this.text,
    required this.locked,
    this.by = '',
    this.at = '',
  });

  final String title;
  final String text;
  final bool locked;
  final String by;
  final String at;

  factory DaySeal.fromJson(Map<String, dynamic> json) => DaySeal(
    title: json['title']?.toString() ?? '',
    text: json['text']?.toString() ?? '',
    locked: json['locked'] == true,
    by: json['by']?.toString() ?? '',
    at: json['at']?.toString() ?? '',
  );
}

/// One day as the editor opens it.
@immutable
class FixDay {
  const FixDay({
    required this.date,
    required this.person,
    required this.punches,
    required this.figures,
    this.locked = false,
    this.seal,
    this.waiting,
  });

  final DateTime date;
  final FixPerson person;
  final List<PunchEntry> punches;
  final FixFigures figures;
  final bool locked;

  /// How a validated or locked day was settled, null for an open one.
  final DaySeal? seal;
  final FixRequest? waiting;

  factory FixDay.fromJson(Map<String, dynamic> json) => FixDay(
    date: DateTime.parse(json['date'] as String),
    person: FixPerson.fromJson(
      (json['employee'] as Map?)?.cast<String, dynamic>() ?? const {},
    ),
    punches: [
      for (final p in (json['punches'] as List? ?? const []))
        if (p is Map) PunchEntry.fromJson(p.cast<String, dynamic>()),
    ],
    figures: FixFigures.fromJson(
      (json['figures'] as Map?)?.cast<String, dynamic>() ?? const {},
    ),
    locked: json['locked'] == true,
    seal: json['seal'] is Map
        ? DaySeal.fromJson((json['seal'] as Map).cast<String, dynamic>())
        : null,
    waiting: json['waiting_request'] is Map
        ? FixRequest.fromJson(
            (json['waiting_request'] as Map).cast<String, dynamic>(),
          )
        : null,
  );
}

/// What was edited on one day of a request that spans several, and whether it
/// was meant for every day. A day edited for itself keeps its own edits; a day
/// left alone takes the punches added on the day last edited for all.
@immutable
class DayEdit {
  const DayEdit({
    required this.ops,
    required this.all,
    required this.at,
    this.result,
    this.conflicts = 0,
    this.met = false,
  });

  final List<Map<String, dynamic>> ops;
  final bool all;
  final int at;

  /// The punches the day ends with ({code, time}); a day meant for all hands these to the others.
  final List<Map<String, dynamic>>? result;

  /// How many punches still conflict on the day; a request is not sent while any does.
  final int conflicts;

  /// Whether the day reached its minimum hours with these edits.
  final bool met;

  Map<String, dynamic> toJson() => {
    'ops': ops,
    'all': all,
    'at': at,
    if (result != null) 'final': result,
  };

  /// The punches this edit hands to the other days: what the day ends with, else what it added.
  List<Map<String, dynamic>> get handed => result != null
      ? result!
      : [
          for (final o in ops)
            if (o['op'] == 'add') {'code': o['code'], 'time': o['time']},
        ];
}

/// The punches a day left alone takes from the day edited for all: the ones
/// that day ends with moved to this date, and with [override] the day's own removed.
List<Map<String, dynamic>> copiedOps({
  required Map<String, DayEdit> edits,
  required DateTime day,
  required List<PunchEntry> own,
  required bool override,
}) {
  String? source;
  for (final entry in edits.entries) {
    if (entry.key != dayKey(day) &&
        entry.value.all &&
        entry.value.handed.isNotEmpty &&
        (source == null || entry.value.at > edits[source]!.at)) {
      source = entry.key;
    }
  }
  if (source == null) return const [];
  if (own.isNotEmpty && !override) return const [];
  final gap = DateTime.parse(dayKey(day)).difference(DateTime.parse(source));
  return [
    for (final e in own)
      if (e.id != null) {'op': 'delete', 'id': e.id},
    for (final o in edits[source]!.handed)
      {
        'op': 'add',
        'code': o['code'],
        'time': stamp(DateTime.parse(o['time'] as String).add(gap)),
      },
  ];
}
