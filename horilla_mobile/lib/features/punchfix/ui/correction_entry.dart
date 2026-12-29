import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../attendance/data/attendance_models.dart';
import '../../attendance/ui/correction_screen.dart';
import '../data/punch_fix_api.dart';
import 'punch_fix_editor_screen.dart';

/// A day tapped in the activity log opens the fix editor when the server has
/// it, and the older correction form when it does not, so an older server
/// keeps working with this app.
class CorrectionEntry extends ConsumerWidget {
  const CorrectionEntry({super.key, required this.day});

  final AttendanceDay day;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final supported = ref.watch(punchFixSupportedProvider);
    return supported.when(
      loading: () =>
          const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (_, _) => CorrectionScreen(day: day),
      data: (yes) => yes
          ? PunchFixEditorScreen(args: FixEditorArgs(date: day.date))
          : CorrectionScreen(day: day),
    );
  }
}
