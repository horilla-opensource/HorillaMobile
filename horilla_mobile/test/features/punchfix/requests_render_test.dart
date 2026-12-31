import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:horilla_mobile/features/punchfix/data/punch_fix_api.dart';
import 'package:horilla_mobile/features/punchfix/data/punch_fix_models.dart';
import 'package:horilla_mobile/features/punchfix/ui/punch_fix_requests_screen.dart';

class _Fake extends PunchFixApi {
  _Fake({this.review = true}) : super(Dio());

  /// Whether the request is one the person may answer (a manager's list) or only their own.
  final bool review;
  final searches = <String>[];

  @override
  Future<({List<FixRequest> rows, int count})> requests({
    String? status,
    String? scope,
    String search = '',
    int page = 1,
  }) async {
    searches.add(search);
    final row = FixRequest.fromJson({
      'id': 1,
      'employee': {'id': 1, 'name': 'MINHAJ T'},
      'day': '2026-12-23',
      'status': 'requested',
      'reason': 'Forgot to punch out',
      'can_review': review,
      'is_owner': !review,
      'figures': {'first_in': '08:18:25', 'last_out': '17:42:38', 'worked': '08:36:20', 'pending': '00:00:00'},
    });
    return (rows: [row], count: 1);
  }
}

void main() {
  testWidgets('the request cards render', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [punchFixApiProvider.overrideWithValue(_Fake())],
      child: const MaterialApp(home: PunchFixRequestsScreen()),
    ));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    expect(find.text('MINHAJ T'), findsOneWidget);
    expect(find.text('Approve'), findsOneWidget);
    expect(find.text('08:18'), findsOneWidget);
  });

  testWidgets('the menu opens as an offcanvas with both ways to ask', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [punchFixApiProvider.overrideWithValue(_Fake())],
      child: const MaterialApp(home: PunchFixRequestsScreen()),
    ));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byTooltip('New Attendance Request'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.text('New Attendance Request'), findsOneWidget);
    expect(find.text('Request For A Day'), findsOneWidget);
    expect(find.text('Request For Multiple Dates'), findsOneWidget);
  });

  testWidgets('a reviewer can search the list, someone with only their own requests cannot', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Future<_Fake> open(bool review) async {
      final api = _Fake(review: review);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(ProviderScope(
        overrides: [punchFixApiProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PunchFixRequestsScreen()),
      ));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      return api;
    }

    var api = await open(false);
    expect(find.byType(TextField), findsNothing);
    expect(api.searches, ['']);

    api = await open(true);
    expect(find.byType(TextField), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'minh');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(api.searches.last, 'minh');
  });
}
