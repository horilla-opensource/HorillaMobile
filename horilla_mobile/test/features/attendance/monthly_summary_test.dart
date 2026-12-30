/// The day-wise summary: parsed from the server's figures, drawn as a calendar.
library;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:horilla_mobile/core/theme/app_theme.dart';
import 'package:horilla_mobile/features/attendance/data/attendance_api.dart';
import 'package:horilla_mobile/features/attendance/data/attendance_models.dart';
import 'package:horilla_mobile/features/attendance/data/summary_models.dart';
import 'package:horilla_mobile/features/attendance/ui/monthly_summary_screen.dart';
import 'package:horilla_mobile/features/punchfix/data/punch_fix_api.dart';
import 'package:horilla_mobile/l10n/app_localizations.dart';

final _month = DateTime(DateTime.now().year, DateTime.now().month);

MonthlySummary summary() => MonthlySummary.fromJson({
  'counts': {
    'present': 2.5,
    'absent': 1,
    'paid_leave': 0.5,
    'unpaid_leave': 0,
    'week_off': 4,
    'holiday': 1,
    'conflict': 1,
  },
  'hours': {
    'worked_seconds': 107880,
    'expected_seconds': 118800,
    'pending_seconds': 10920,
    'overtime_seconds': 900,
  },
  'days': [
    {
      'date': DateTime(_month.year, _month.month, 2).toIso8601String(),
      'status': 'present',
      'code': 'P',
      'label': 'Present',
      'detail': '09:02 - 18:10',
      'hours': '8h 30m',
      'seconds': 30600,
    },
    {
      'date': DateTime(_month.year, _month.month, 3).toIso8601String(),
      'status': 'half_absent',
      'code': 'HA',
      'label': 'Half Absent',
      'conflict': true,
      'reason': 'The punches clash with a leave.',
    },
  ],
}, _month)!;

Future<void> pump(
  WidgetTester tester,
  MonthlySummary? value, {
  bool requests = true,
}) async {
  tester.view.physicalSize = const Size(402 * 3, 1500 * 3);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        punchFixSupportedProvider.overrideWith((ref) async => requests),
        attendanceOverviewProvider.overrideWith(
          (ref) async => AttendanceOverview(
            hourAccount: HourAccount.empty,
            days: const Paged<AttendanceDay>(results: [], count: 0),
            month: _month,
            summary: value,
          ),
        ),
      ],
      child: MaterialApp(
        theme: buildAppTheme(),
        localizationsDelegates: const [
          AppL10n.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppL10n.supportedLocales,
        home: const MonthlySummaryScreen(),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

/// A month whose first day, never in the future, has the given status.
MonthlySummary oneDay(String status, String code, String label) =>
    MonthlySummary.fromJson({
      'days': [
        {
          'date': DateTime(_month.year, _month.month, 1).toIso8601String(),
          'status': status,
          'code': code,
          'label': label,
        },
      ],
    }, _month)!;

void main() {
  group('model', () {
    test('half days keep their half in the counts', () {
      final s = summary();
      expect(MonthlySummary.count(s.present), '2.5');
      expect(MonthlySummary.count(s.absent), '1');
    });

    test('the hours are carried as seconds and shaped for the card', () {
      final s = summary();
      expect(s.workedSeconds, 107880);
      expect(MonthlySummary.hhmm(s.workedSeconds), '29:58');
      expect(MonthlySummary.hhmm(s.pendingSeconds), '3:02');
    });

    test('a day is found by its date', () {
      final s = summary();
      expect(s.dayOn(DateTime(_month.year, _month.month, 3))?.code, 'HA');
      expect(s.dayOn(DateTime(_month.year, _month.month, 9)), isNull);
    });

    test('junk is not a summary', () {
      expect(MonthlySummary.fromJson('nope', _month), isNull);
    });
  });

  group('screen', () {
    testWidgets('draws the counts, the codes and the legend', (tester) async {
      await pump(tester, summary());

      expect(find.text('Day-Wise Summary'), findsOneWidget);
      expect(find.text('P'), findsWidgets);
      expect(find.text('HA'), findsWidgets);
      expect(find.text('Present'), findsWidgets);
      expect(find.text('1 Day Needs Attention'), findsOneWidget);
    });

    testWidgets('tapping a day opens its details', (tester) async {
      await pump(tester, summary());

      await tester.tap(find.bySemanticsLabel(RegExp('Half Absent')).first);
      await tester.pumpAndSettle();

      expect(find.text('The punches clash with a leave.'), findsOneWidget);
    });

    testWidgets('a worked day offers an attendance correction', (tester) async {
      await pump(tester, oneDay('present', 'P', 'Present'));

      await tester.tap(find.bySemanticsLabel(RegExp(r'\w, Present$')).first);
      await tester.pumpAndSettle();

      final button = find.bySemanticsLabel(RegExp('Request A Correction'));
      expect(button, findsOneWidget);
      expect(
        tester.getSemantics(button).flagsCollection.isEnabled.toBoolOrNull(),
        isTrue,
      );
    });

    testWidgets('a day of approved leave cannot be asked about', (
      tester,
    ) async {
      await pump(tester, oneDay('paid_leave', 'PL', 'Paid Leave'));

      await tester.tap(find.bySemanticsLabel(RegExp('Paid Leave')).first);
      await tester.pumpAndSettle();

      expect(find.text('This Day Is On Approved Leave'), findsOneWidget);
      final button = find.bySemanticsLabel(RegExp('Request A Correction'));
      expect(
        tester.getSemantics(button).flagsCollection.isEnabled.toBoolOrNull(),
        isFalse,
      );
    });

    testWidgets('a server without requests shows no such button', (
      tester,
    ) async {
      await pump(
        tester,
        oneDay('present', 'P', 'Present'),
        requests: false,
      );

      await tester.tap(find.bySemanticsLabel(RegExp(r'\w, Present$')).first);
      await tester.pumpAndSettle();

      expect(
        find.bySemanticsLabel(RegExp('Request A Correction')),
        findsNothing,
      );
    });

    testWidgets('a server without the summary says so', (tester) async {
      await pump(tester, null);

      expect(find.text('NOT AVAILABLE'), findsOneWidget);
    });
  });
}
