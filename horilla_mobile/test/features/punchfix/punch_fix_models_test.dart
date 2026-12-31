import 'package:flutter_test/flutter_test.dart';
import 'package:horilla_mobile/features/punchfix/data/punch_fix_models.dart';

PunchEntry punch(int id, int code, String time) => PunchEntry(
  id: id,
  code: code,
  time: DateTime.parse(time),
  originalCode: code,
  originalTime: DateTime.parse(time),
);

void main() {
  group('opsOf', () {
    test('is empty until something is edited', () {
      expect(opsOf([punch(1, checkIn, '2026-12-01T09:00:00')]), isEmpty);
    });

    test('tells an added, a changed and a removed punch apart', () {
      final changed = punch(
        2,
        checkOut,
        '2026-12-01T17:00:00',
      ).copyWith(time: DateTime.parse('2026-12-01T18:00:00'));
      final removed = punch(
        3,
        checkIn,
        '2026-12-01T12:00:00',
      ).copyWith(removed: true);
      final added = PunchEntry(
        code: checkIn,
        time: DateTime.parse('2026-12-01T20:00:00'),
      );
      expect(opsOf([changed, removed, added]), [
        {
          'op': 'update',
          'id': 2,
          'code': checkOut,
          'time': '2026-12-01T18:00:00',
        },
        {'op': 'delete', 'id': 3},
        {'op': 'add', 'code': checkIn, 'time': '2026-12-01T20:00:00'},
      ]);
    });
  });

  test('a request opens with its changes drawn on the punches', () {
    final shown = withChanges(
      [
        punch(1, checkIn, '2026-12-01T09:00:00'),
        punch(2, checkOut, '2026-12-01T17:00:00'),
      ],
      [
        {'op': 'update', 'id': 2, 'code': 1, 'time': '2026-12-01T18:00:00'},
        {'op': 'add', 'code': 0, 'time': '2026-12-01T08:00:00'},
      ],
    );
    expect(shown.map((e) => e.time.hour), [8, 9, 18]);
    expect(shown.last.changed, isTrue);
    expect(shown.first.isNew, isTrue);
  });

  group('copiedOps', () {
    final edits = {
      '2026-12-01': DayEdit(
        ops: [
          {'op': 'add', 'code': 0, 'time': '2026-12-01T09:00:00'},
          {'op': 'add', 'code': 1, 'time': '2026-12-01T17:00:00'},
        ],
        all: true,
        at: 1,
      ),
    };

    test('a day left alone takes the added punches moved to its date', () {
      final ops = copiedOps(
        edits: edits,
        day: DateTime(2026, 12, 3),
        own: const [],
        override: false,
      );
      expect(ops.map((o) => o['time']), [
        '2026-12-03T09:00:00',
        '2026-12-03T17:00:00',
      ]);
    });

    test('a day with punches is left alone unless the copy may override', () {
      final own = [punch(9, checkIn, '2026-12-03T10:00:00')];
      expect(
        copiedOps(
          edits: edits,
          day: DateTime(2026, 12, 3),
          own: own,
          override: false,
        ),
        isEmpty,
      );
      final over = copiedOps(
        edits: edits,
        day: DateTime(2026, 12, 3),
        own: own,
        override: true,
      );
      expect(over.first, {'op': 'delete', 'id': 9});
      expect(over.length, 3);
    });

    test('a moved punch is copied as the day ends with it, not only the added ones', () {
      final moved = {
        '2026-12-01': DayEdit(
          ops: [
            {'op': 'update', 'id': 2, 'code': 1, 'time': '2026-12-01T18:00:00'},
          ],
          all: true,
          at: 1,
          result: [
            {'code': 0, 'time': '2026-12-01T09:00:00'},
            {'code': 1, 'time': '2026-12-01T18:00:00'},
          ],
        ),
      };
      final ops = copiedOps(
        edits: moved,
        day: DateTime(2026, 12, 3),
        own: const [],
        override: false,
      );
      expect(ops.map((o) => o['time']), [
        '2026-12-03T09:00:00',
        '2026-12-03T18:00:00',
      ]);
      expect(moved.values.first.toJson()['final'], isNotNull);
    });
  });

  group('FixFigures', () {
    FixFigures figures(Map<String, dynamic> json) => FixFigures.fromJson(json);

    test('a day meets its minimum hours when the summary calls it a full day', () {
      expect(figures({'cell': 'P'}).met, isTrue);
      expect(figures({'cell': 'HD'}).met, isFalse);
      expect(figures({'cell': 'SH'}).met, isFalse);
    });

    test('an older server sends no cell, so nothing pending decides it', () {
      expect(figures({'worked': '08:00:00', 'pending': '00:00:00'}).met, isTrue);
      expect(figures({'worked': '03:00:00', 'pending': '05:00:00'}).met, isFalse);
      expect(figures({}).cell, isEmpty);
    });
  });
}
