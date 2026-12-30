import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:horilla_mobile/features/punchfix/data/punch_fix_api.dart';
import 'package:horilla_mobile/shared/widgets/app_button.dart';
import 'package:horilla_mobile/features/punchfix/data/punch_fix_models.dart';
import 'package:horilla_mobile/features/punchfix/ui/punch_fix_editor_screen.dart';
import 'package:horilla_mobile/features/punchfix/ui/punch_fix_timeline.dart';

const _fig = {
  'first_in': '10:29:52', 'last_out': '18:21:43', 'worked': '02:58:12',
  'break': '04:53:39', 'pending': '05:16:48', 'pairs': 5, 'conflicts': 1,
  'open': false, 'shift': 'Regular Shift', 'shift_start': '08:30',
  'shift_end': '17:30', 'minimum_hour': '08:15',
  'spans': [['2026-12-28T10:29:52', '2026-12-28T11:43:08']], 'opens': [],
};

class _Fake extends PunchFixApi {
  _Fake() : super(Dio());
  @override
  Future<FixDay> day(DateTime date, {int? employeeId}) async =>
      FixDay.fromJson({
        'date': '2026-12-28',
        'employee': {'id': 164, 'name': 'MINHAJ T'},
        'locked': false,
        'punches': [
          {'id': 1, 'code': 0, 'time': '2026-12-28T10:29:52', 'source': 'biometric', 'device': 'In', 'pair_status': 'paired'},
        ],
        'figures': _fig,
      });
  @override
  Future<FixFigures> preview(DateTime date, List<Map<String, dynamic>> ops,
          {int? employeeId}) async =>
      FixFigures.fromJson(Map<String, dynamic>.from(_fig));
}

class _Waiting extends _Fake {
  @override
  Future<FixRequest> request(int id) async => FixRequest.fromJson({
    'id': id,
    'employee': {'id': 164, 'name': 'MINHAJ T'},
    'day': '2026-12-28',
    'status': 'requested',
    'reason': 'Forgot',
    'is_owner': true,
    'figures': _fig,
    'changes': [
      {
        'op': 'update', 'id': 1, 'code': 0, 'time': '2026-12-28T10:40:00',
        'old_code': 0, 'old_time': '2026-12-28T10:29:52',
      },
    ],
  });
}

void main() {
  for (final width in [320.0, 360.0]) {
    testWidgets('the bar of a waiting request fits a $width wide screen', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(
        overrides: [punchFixApiProvider.overrideWithValue(_Waiting())],
        child: MaterialApp(
          home: PunchFixEditorScreen(args: const FixEditorArgs(requestId: 7)),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(find.text('Cancel Request'), findsOneWidget);
      expect(find.text('Update'), findsOneWidget);
      expect(find.text('1 Changes'), findsOneWidget);
    });
  }

  testWidgets('editor renders', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [punchFixApiProvider.overrideWithValue(_Fake())],
      child: MaterialApp(
        home: PunchFixEditorScreen(args: FixEditorArgs(date: DateTime(2026, 12, 28))),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    expect(find.text('No Punches On This Day'), findsNothing);
    expect(find.byIcon(Icons.add_circle_outline), findsOneWidget);
  });

  testWidgets('tap on the canvas opens the punch sheet, drag moves', (tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [punchFixApiProvider.overrideWithValue(_Fake())],
      child: MaterialApp(
        home: PunchFixEditorScreen(args: FixEditorArgs(date: DateTime(2026, 12, 28))),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final canvas = find.descendant(
      of: find.byType(PunchFixTimeline),
      matching: find.byType(CustomPaint),
    ).first;
    final box = tester.getRect(canvas);
    final spot = Offset(box.left + box.width * .8, box.top + 80);
    await tester.tapAt(spot);
    await tester.pumpAndSettle();
    await tester.tapAt(Offset(spot.dx, box.top + 20 + 14 + 10));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Add Punch'), findsWidgets);
    await tester.tap(find.widgetWithText(AppButton, 'Add Punch'));
    await tester.pumpAndSettle();
    expect(find.text('New'), findsOneWidget);
  });
}
