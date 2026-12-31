import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/session.dart';
import '../../../core/api/api_failure.dart';
import 'punch_fix_models.dart';

/// The fix requests of the newer server. An older server has none of these
/// routes (it answers 404), and the app then keeps to the older attendance
/// request, so see [punchFixSupportedProvider].
class PunchFixApi {
  PunchFixApi(this._dio);

  final Dio _dio;

  Never _fail(DioException e) {
    final failure = e.error;
    throw failure is ApiFailure ? failure : const ApiUnknown();
  }

  /// Whether this server has the fix requests: it answers the day route.
  Future<bool> supported() async {
    try {
      await _dio.get<dynamic>('/attendance/punch-fix/day/');
      return true;
    } on DioException catch (e) {
      return e.error is! ApiNotFound;
    }
  }

  Future<FixDay> day(DateTime date, {int? employeeId}) async {
    try {
      final response = await _dio.get<dynamic>(
        '/attendance/punch-fix/day/',
        queryParameters: {
          'date': dayKey(date),
          if (employeeId != null) 'employee_id': employeeId,
        },
      );
      return FixDay.fromJson((response.data as Map).cast<String, dynamic>());
    } on DioException catch (e) {
      _fail(e);
    }
  }

  Future<FixFigures> preview(
    DateTime date,
    List<Map<String, dynamic>> ops, {
    int? employeeId,
  }) async {
    try {
      final response = await _dio.post<dynamic>(
        '/attendance/punch-fix/preview/',
        data: {
          'day': dayKey(date),
          'ops': ops,
          if (employeeId != null) 'employee_id': employeeId,
        },
      );
      return FixFigures.fromJson(
        (response.data as Map).cast<String, dynamic>(),
      );
    } on DioException catch (e) {
      _fail(e);
    }
  }

  Future<({List<FixRequest> rows, int count})> requests({
    String? status,
    String? scope,
    String search = '',
    int page = 1,
  }) async {
    try {
      final response = await _dio.get<dynamic>(
        '/attendance/punch-fix/requests/',
        queryParameters: {
          'page': page,
          'page_size': 50,
          if (status != null) 'status': status,
          if (scope != null) 'scope': scope,
          if (search.trim().isNotEmpty) 'search': search.trim(),
        },
      );
      final body = (response.data as Map).cast<String, dynamic>();
      return (
        rows: [
          for (final r in (body['results'] as List? ?? const []))
            if (r is Map) FixRequest.fromJson(r.cast<String, dynamic>()),
        ],
        count: (body['count'] as num?)?.toInt() ?? 0,
      );
    } on DioException catch (e) {
      _fail(e);
    }
  }

  Future<FixRequest> request(int id) async {
    try {
      final response = await _dio.get<dynamic>(
        '/attendance/punch-fix/requests/$id/',
      );
      return FixRequest.fromJson(
        (response.data as Map).cast<String, dynamic>(),
      );
    } on DioException catch (e) {
      _fail(e);
    }
  }

  /// A request for one day.
  Future<void> submit({
    required DateTime day,
    required List<Map<String, dynamic>> ops,
    required String reason,
    int? employeeId,
  }) async {
    try {
      await _dio.post<dynamic>(
        '/attendance/punch-fix/requests/',
        data: {
          'day': dayKey(day),
          'ops': ops,
          'reason': reason,
          if (employeeId != null) 'employee_id': employeeId,
        },
      );
    } on DioException catch (e) {
      _fail(e);
    }
  }

  /// What each day of a range holds, by date: validated, clean, open, conflict, punches or empty.
  /// An older server has no such route; the days then carry no colour.
  Future<Map<String, String>> days(
    DateTime from,
    DateTime till, {
    int? employeeId,
  }) async {
    try {
      final response = await _dio.get<dynamic>(
        '/attendance/punch-fix/days/',
        queryParameters: {
          'from': dayKey(from),
          'till': dayKey(till),
          if (employeeId != null) 'employee_id': employeeId,
        },
      );
      final body = (response.data as Map).cast<String, dynamic>();
      return {
        for (final d in (body['days'] as List? ?? const []))
          if (d is Map) '${d['date']}': '${d['state']}',
      };
    } on DioException catch (e) {
      _fail(e);
    }
  }

  /// A request for several days; returns the days sent, skipped for a conflict and kept for punches of their own.
  /// [span] lists every day of the range, so a day nobody opened still gets its request.
  Future<SentDays> submitMany({
    required Map<String, DayEdit> days,
    List<String> span = const [],
    required String reason,
    required bool override,
    int? employeeId,
  }) async {
    try {
      final response = await _dio.post<dynamic>(
        '/attendance/punch-fix/requests/',
        data: {
          'days': {for (final e in days.entries) e.key: e.value.toJson()},
          if (span.isNotEmpty) 'span': span,
          'reason': reason,
          'override': override,
          if (employeeId != null) 'employee_id': employeeId,
        },
      );
      final body = (response.data as Map).cast<String, dynamic>();
      List<String> list(String key) => [
        for (final d in (body[key] as List? ?? const [])) '$d',
      ];
      return (
        created: list('created'),
        skipped: list('skipped'),
        kept: list('kept'),
      );
    } on DioException catch (e) {
      _fail(e);
    }
  }

  Future<FixRequest> answer(
    int id,
    String action, {
    String? note,
    String? reason,
    List<Map<String, dynamic>>? ops,
  }) async {
    try {
      final response = await _dio.post<dynamic>(
        '/attendance/punch-fix/requests/$id/',
        data: {
          'action': action,
          if (note != null) 'note': note,
          if (reason != null) 'reason': reason,
          if (ops != null) 'ops': ops,
        },
      );
      return FixRequest.fromJson(
        (response.data as Map).cast<String, dynamic>(),
      );
    } on DioException catch (e) {
      _fail(e);
    }
  }

  Future<({List<int> approved, List<int> left})> approveMany(
    List<int> ids,
  ) async {
    try {
      final response = await _dio.post<dynamic>(
        '/attendance/punch-fix/requests/bulk-approve/',
        data: {'ids': ids},
      );
      final body = (response.data as Map).cast<String, dynamic>();
      return (
        approved: [
          for (final i in (body['approved'] as List? ?? const []))
            (i as num).toInt(),
        ],
        left: [
          for (final i in (body['left'] as List? ?? const []))
            (i as num).toInt(),
        ],
      );
    } on DioException catch (e) {
      _fail(e);
    }
  }
}

final punchFixApiProvider = Provider<PunchFixApi>(
  (ref) => PunchFixApi(ref.watch(apiClientProvider).dio),
);

/// Whether the server this session talks to has the fix requests. False on an
/// older server, where the attendance screen keeps the older request form.
final punchFixSupportedProvider = FutureProvider<bool>(
  (ref) => ref.watch(punchFixApiProvider).supported(),
);
