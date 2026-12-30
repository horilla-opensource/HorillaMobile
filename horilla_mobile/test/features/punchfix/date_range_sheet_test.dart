import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:horilla_mobile/features/punchfix/data/punch_fix_models.dart';
import 'package:horilla_mobile/features/punchfix/ui/date_range_sheet.dart';

final _today = DateTime(2026, 12, 30);

Future<void> _open(WidgetTester tester, ValueChanged<DateTimeRange?> done) async {
  tester.view.physicalSize = const Size(430, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => done(await pickDateRange(context, today: _today)),
          child: const Text('open'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('two taps pick a range and Open Editor returns it', (tester) async {
    DateTimeRange? got;
    await _open(tester, (r) => got = r);
    expect(find.text('Tap The First Day Of The Range'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('day-2026-12-15')));
    await tester.pump();
    expect(find.textContaining('Now Tap The Last Day'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('day-2026-12-21')));
    await tester.pump();
    expect(find.text('7 Days Selected'), findsOneWidget);
    await tester.tap(find.text('Open Editor'));
    await tester.pumpAndSettle();
    expect(got, DateTimeRange(start: DateTime(2026, 12, 15), end: DateTime(2026, 12, 21)));
  });

  testWidgets('a quick range fills both dates', (tester) async {
    DateTimeRange? got;
    await _open(tester, (r) => got = r);
    await tester.tap(find.text('Last 7 Days'));
    await tester.pump();
    expect(find.text('7 Days Selected'), findsOneWidget);
    await tester.tap(find.text('Open Editor'));
    await tester.pumpAndSettle();
    expect(got, DateTimeRange(start: DateTime(2026, 12, 24), end: _today));
  });

  testWidgets('weeks run Sunday to Saturday', (tester) async {
    DateTimeRange? got;
    await _open(tester, (r) => got = r);
    final headers = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
    expect(
      tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).whereType<String>().where(headers.contains).take(7).toList(),
      headers,
    );
    await tester.tap(find.text('This Week'));
    await tester.pump();
    await tester.tap(find.text('Open Editor'));
    await tester.pumpAndSettle();
    expect(got, DateTimeRange(start: DateTime(2026, 12, 27), end: _today));
  });

  testWidgets('the future and Open Editor stay off until a day is picked', (tester) async {
    await _open(tester, (_) {});
    final future = tester.widget<InkResponse>(find.byKey(const ValueKey('day-2026-12-31')));
    expect(future.onTap, isNull);
    await tester.tap(find.text('Open Editor'), warnIfMissed: false);
    await tester.pump();
    expect(find.text('Tap The First Day Of The Range'), findsOneWidget);
  });

  testWidgets('a range longer than a month cannot be picked', (tester) async {
    await _open(tester, (_) {});
    await tester.tap(find.byTooltip('Previous Month'));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('day-2026-11-01')));
    await tester.pump();
    await tester.tap(find.byTooltip('Next Month'));
    await tester.pump();
    InkResponse cell(String d) => tester.widget<InkResponse>(find.byKey(ValueKey('day-$d')));
    expect(cell('2026-12-01').onTap, isNotNull);
    expect(cell('2026-12-02').onTap, isNull);
  });

  test('sentSummary names the days left out', () {
    expect(
      sentSummary((created: ['a', 'b'], skipped: ['20 Dec'], kept: [])),
      '2 Requests Were Sent For Approval. Skipped For Conflicts: 20 Dec',
    );
    expect(
      sentSummary((created: ['a'], skipped: [], kept: [])),
      '1 Request Was Sent For Approval',
    );
  });
}
