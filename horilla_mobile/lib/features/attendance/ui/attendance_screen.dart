import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../core/api/api_failure.dart';
import '../../../core/theme/tokens.dart';
import '../../../shared/widgets/app_card.dart';
import '../../../shared/widgets/app_primitives.dart';
import '../../../shared/widgets/app_top_bar.dart';
import '../../../shared/widgets/error_state_card.dart';
import '../../../shared/widgets/pressable.dart';
import '../data/attendance_api.dart';
import '../data/attendance_models.dart';
import '../../punchfix/data/punch_fix_api.dart';

class AttendanceScreen extends ConsumerWidget {
  const AttendanceScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final overview = ref.watch(attendanceOverviewProvider);

    return Scaffold(
      backgroundColor: AppColors.bg,
      body: Column(
        children: [
          AppTopBar(
            title: 'My Attendance',
            trailing: _MonthPicker(overview: overview.value),
          ),
          Expanded(
            child: RefreshIndicator(
              color: AppColors.brandStrong,
              onRefresh: () async =>
                  ref.refresh(attendanceOverviewProvider.future),
              child: _body(ref, overview),
            ),
          ),
        ],
      ),
    );
  }

  /// Same branching as Home, and for the same reason: Riverpod 3 reports a
  /// failed first load as AsyncLoading carrying an error, so a `when(loading:)`
  /// branch would show a skeleton that never resolves.
  Widget _body(WidgetRef ref, AsyncValue<AttendanceOverview> overview) {
    final data = overview.value;
    if (data != null) return _AttendanceBody(data: data);

    final error = overview.error;
    if (error != null) {
      return ErrorStateCard(
        failure: error is ApiFailure ? error : const ApiUnknown(),
        onRetry: () => ref.invalidate(attendanceOverviewProvider),
      );
    }
    return const _AttendanceSkeleton();
  }
}

/// A way into the attendance requests, only on a server that has them.
class _RequestsEntry extends ConsumerWidget {
  const _RequestsEntry();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final supported = ref.watch(punchFixSupportedProvider).value ?? false;
    if (!supported) return const SizedBox.shrink();
    return const _EntryCard(
      icon: Icons.edit_calendar_outlined,
      title: 'Attendance Requests',
      subtitle: 'Correct A Day Or Track Your Requests',
      route: '/time/fix-requests',
    );
  }
}

/// One tappable menu card under the charts: an icon tile, a title, a line of
/// help and a chevron.
class _EntryCard extends StatelessWidget {
  const _EntryCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.route,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String route;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: AppSpace.x12),
      child: AppCard(
        padding: EdgeInsets.zero,
        child: Pressable(
          scale: 0.99,
          onTap: () => context.push(route),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpace.x14,
              vertical: AppSpace.x14,
            ),
            child: Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: AppColors.brandTint,
                    borderRadius: BorderRadius.circular(AppRadii.tile - 2),
                    border: Border.all(color: AppColors.brandTintBorder),
                  ),
                  child: Icon(icon, size: 21, color: AppColors.brandStrong),
                ),
                const SizedBox(width: AppSpace.x12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: AppText.cardTitle.copyWith(fontSize: 14),
                      ),
                      const SizedBox(height: 1),
                      Text(subtitle, style: AppText.meta),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpace.x8),
                Container(
                  width: 28,
                  height: 28,
                  decoration: const BoxDecoration(
                    color: AppColors.bg2,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: AppColors.ink3,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AttendanceBody extends StatelessWidget {
  const _AttendanceBody({required this.data});

  final AttendanceOverview data;

  @override
  Widget build(BuildContext context) {
    final days = data.daysInMonth;
    final now = DateTime.now();
    final isCurrentMonth =
        data.month.year == now.year && data.month.month == now.month;

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.screen,
        AppSpace.x6,
        AppSpace.screen,
        AppSpace.scrollBottom,
      ),
      children: [
        _HourAccountCard(data: data),
        if (isCurrentMonth) ...[
          const SizedBox(height: AppSpace.x12),
          _WeekChart(days: data.days.results),
        ],
        if (data.summary != null)
          const _EntryCard(
            icon: Icons.calendar_month_outlined,
            title: 'Day-Wise Summary',
            subtitle: 'Every Day Of The Month At A Glance',
            route: '/time/summary',
          ),
        const _RequestsEntry(),
        const SizedBox(height: AppSpace.x20),
        // No "Request correction" action in the header: a correction needs a
        // day, so it is raised by tapping that day's row rather than from a
        // header that would have to ask which one.
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Activity Log',
                    style: AppText.cardTitle.copyWith(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  if (days.isNotEmpty) ...[
                    const SizedBox(height: 1),
                    Text(
                      'Tap A Day To Request A Correction',
                      style: AppText.meta.copyWith(color: AppColors.ink4),
                    ),
                  ],
                ],
              ),
            ),
            if (days.isNotEmpty)
              _Pill(
                label: days.length == 1 ? '1 Day' : '${days.length} Days',
              ),
          ],
        ),
        const SizedBox(height: AppSpace.x10),
        if (days.isEmpty)
          const _EmptyActivity()
        else
          AppCard(
            padding: const EdgeInsets.symmetric(vertical: AppSpace.x4),
            child: Column(
              children: [
                for (var i = 0; i < days.length; i++) ...[
                  if (i > 0)
                    const Divider(
                      height: 1,
                      indent: AppSpace.x16,
                      endIndent: AppSpace.x16,
                      color: AppColors.line2,
                    ),
                  _ActivityRow(day: days[i]),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

/// A small tinted label, for counts and percentages.
class _Pill extends StatelessWidget {
  const _Pill({
    required this.label,
    this.background = AppColors.bg2,
    this.foreground = AppColors.ink3,
    this.border = AppColors.line2,
  });

  final String label;
  final Color background;
  final Color foreground;
  final Color border;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        border: Border.all(color: border),
      ),
      child: Text(
        label,
        style: AppText.mono.copyWith(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: foreground,
        ),
      ),
    );
  }
}

/// "Dec ▾" in the app bar. Offers only the months the loaded log covers.
class _MonthPicker extends ConsumerWidget {
  const _MonthPicker({required this.overview});

  final AttendanceOverview? overview;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(attendanceMonthProvider);
    final months = overview?.availableMonths ?? [selected];
    final label = DateFormat('MMM yyyy').format(selected);

    return Semantics(
      button: true,
      label: 'Month, ${DateFormat('MMMM yyyy').format(selected)}',
      excludeSemantics: true,
      child: Pressable(
        onTap: months.length < 2
            ? null
            : () async {
                final picked = await showModalBottomSheet<DateTime>(
                  context: context,
                  backgroundColor: AppColors.surface,
                  shape: const RoundedRectangleBorder(
                    borderRadius: BorderRadius.vertical(
                      top: Radius.circular(24),
                    ),
                  ),
                  builder: (context) => SafeArea(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox(height: AppSpace.x12),
                        for (final m in months)
                          ListTile(
                            title: Text(
                              DateFormat('MMMM yyyy').format(m),
                              style: AppText.cardTitle,
                            ),
                            trailing: m == selected
                                ? const Icon(
                                    Icons.check,
                                    color: AppColors.brandStrong,
                                  )
                                : null,
                            onTap: () => Navigator.pop(context, m),
                          ),
                        const SizedBox(height: AppSpace.x12),
                      ],
                    ),
                  ),
                );
                if (picked != null) {
                  ref.read(attendanceMonthProvider.notifier).select(picked);
                }
              },
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: kMinHitTarget),
          child: Center(
            child: Container(
              padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
              decoration: BoxDecoration(
                color: AppColors.brandTint,
                borderRadius: BorderRadius.circular(AppRadii.pill),
                border: Border.all(color: AppColors.brandTintBorder),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.calendar_month_outlined,
                    size: 15,
                    color: AppColors.brandStrong,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: AppText.cardTitle.copyWith(
                      fontSize: 13,
                      color: AppColors.brandStrong,
                    ),
                  ),
                  if (months.length > 1)
                    const Icon(
                      Icons.arrow_drop_down,
                      size: 18,
                      color: AppColors.brandStrong,
                    )
                  else
                    const SizedBox(width: 4),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HourAccountCard extends StatelessWidget {
  const _HourAccountCard({required this.data});

  final AttendanceOverview data;

  @override
  Widget build(BuildContext context) {
    final account = data.hourAccount;
    final progress = account.progress;
    final expected = account.expectedHours;
    final worked = account.workedLabel;
    final left = account.pendingLabel;

    return AppCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(child: EyebrowLabel('Hour Account')),
              if (progress != null)
                _Pill(
                  label: '${(progress * 100).round()}%',
                  background: AppColors.brandTint,
                  foreground: AppColors.brandStrong,
                  border: AppColors.brandTintBorder,
                ),
            ],
          ),
          const SizedBox(height: AppSpace.x8),
          // Wrap rather than Row: at larger text the figure and its captions
          // stop fitting on one line, and the captions drop underneath.
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.end,
              spacing: AppSpace.x8,
              runSpacing: AppSpace.x6,
              children: [
                Text(
                  worked ?? '—',
                  style: AppText.statValue.copyWith(fontSize: 28),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (expected != null)
                      Text('of $expected', style: AppText.meta),
                    if (account.hasOvertime && account.overtimeLabel != null)
                      Text(
                        '+${account.overtimeLabel} OT',
                        style: AppText.meta.copyWith(
                          color: AppColors.success,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          if (worked == null) ...[
            const SizedBox(height: AppSpace.x6),
            Text(
              'The server has no usable hour account for this month yet.',
              style: AppText.meta,
            ),
          ],
          if (progress != null) ...[
            const SizedBox(height: AppSpace.x14),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 10,
                backgroundColor: AppColors.bg2,
                valueColor: const AlwaysStoppedAnimation(AppColors.brandStrong),
              ),
            ),
            const SizedBox(height: AppSpace.x8),
            Row(
              children: [
                Icon(
                  left == null
                      ? Icons.check_circle_outline_rounded
                      : Icons.hourglass_bottom_rounded,
                  size: 13,
                  color: left == null ? AppColors.success : AppColors.ink4,
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    left == null ? 'Target Reached' : '$left Left This Month',
                    style: AppText.meta.copyWith(
                      color: left == null ? AppColors.success : AppColors.ink3,
                      fontWeight: left == null
                          ? FontWeight.w700
                          : FontWeight.w400,
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: AppSpace.x16),
          Row(
            children: [
              _Counter(
                label: 'Present',
                value: data.presentLabel,
                icon: Icons.check_circle_outline_rounded,
                color: AppColors.success,
                tint: AppColors.successBg,
              ),
              const SizedBox(width: AppSpace.x8),
              // Amber for a count, grey for "unknown": a dash in warning
              // colour reads as a flag rather than as missing data.
              _Counter(
                label: 'Late In',
                value: data.lateIns?.toString() ?? '—',
                icon: Icons.schedule_rounded,
                color: data.lateIns == null
                    ? AppColors.ink4
                    : AppColors.warning,
                tint: data.lateIns == null
                    ? AppColors.bg2
                    : AppColors.warningBg,
              ),
              const SizedBox(width: AppSpace.x8),
              _Counter(
                label: 'Early Out',
                value: data.earlyOuts?.toString() ?? '—',
                icon: Icons.logout_rounded,
                color: data.earlyOuts == null
                    ? AppColors.ink4
                    : AppColors.warning,
                tint: data.earlyOuts == null
                    ? AppColors.bg2
                    : AppColors.warningBg,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// One of the hour-account counters.
///
/// Three, not the design's four: "Absent" needs the working calendar,
/// holidays and approved leave all joined together, and the app has none of
/// that. A number it cannot compute is not shown.
class _Counter extends StatelessWidget {
  const _Counter({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
    required this.tint,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color color;
  final Color tint;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Semantics(
        // Its own node: label-only siblings are otherwise merged into one
        // announcement, and each figure should be its own stop.
        container: true,
        label: '$label $value',
        excludeSemantics: true,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 10, 11),
          decoration: BoxDecoration(
            color: AppColors.bg,
            borderRadius: BorderRadius.circular(AppRadii.tile),
            border: Border.all(color: AppColors.line2),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  color: tint,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(icon, size: 15, color: color),
              ),
              const SizedBox(height: AppSpace.x8),
              Text(
                value,
                style: AppText.mono.copyWith(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  color: color == AppColors.ink4 ? AppColors.ink4 : AppColors.ink,
                ),
              ),
              const SizedBox(height: 1),
              Text(label, style: AppText.meta.copyWith(fontSize: 11)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Mon-Sun bars for the current week. Tap a bar to read its day.
class _WeekChart extends StatefulWidget {
  const _WeekChart({required this.days});

  final List<AttendanceDay> days;

  @override
  State<_WeekChart> createState() => _WeekChartState();
}

class _WeekChartState extends State<_WeekChart> {
  late int _selected = DateTime.now().weekday - 1;

  static const _barHeight = 92.0;

  @override
  Widget build(BuildContext context) {
    final today = DateTime.now();
    final todayDate = DateTime(today.year, today.month, today.day);
    final monday = todayDate.subtract(Duration(days: today.weekday - 1));
    final week = [for (var i = 0; i < 7; i++) monday.add(Duration(days: i))];
    int secondsOn(DateTime d) {
      var total = 0;
      for (final day in widget.days) {
        if (day.date.year == d.year &&
            day.date.month == d.month &&
            day.date.day == d.day) {
          // at_work_second when the server sends it; otherwise the
          // formatted figure, which says the same thing to the minute.
          total += day.workedSeconds ?? _secondsOf(day.workedHour) ?? 0;
        }
      }
      return total;
    }

    final values = [for (final d in week) secondsOn(d)];
    // Scale to the week's longest day, but never below 9h, so a short week
    // does not draw a two-hour day as a full bar.
    final ceiling = values.fold<int>(9 * 3600, (a, b) => b > a ? b : a);
    final total = values.fold<int>(0, (a, b) => a + b);
    final picked = week[_selected];
    final pickedSeconds = values[_selected];

    return AppCard(
      child: Column(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'This Week',
                      style: AppText.cardTitle.copyWith(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text('${_hm(total)} In Total', style: AppText.meta),
                  ],
                ),
              ),
              Flexible(
                // Align, or the value sits at the start of its half of the row:
                // an Expanded label and a Flexible value split the width evenly.
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: _Pill(
                    label:
                        '${DateFormat('EEEE').format(picked)} · '
                        '${_hm(pickedSeconds)}',
                    background: AppColors.brandTint,
                    foreground: AppColors.brandStrong,
                    border: AppColors.brandTintBorder,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.x16),
          SizedBox(
            height: _barHeight + 50,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var i = 0; i < 7; i++)
                  Expanded(
                    child: Semantics(
                      button: true,
                      selected: i == _selected,
                      label:
                          '${DateFormat('EEEE').format(week[i])}, '
                          '${_hm(values[i])}',
                      excludeSemantics: true,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => setState(() => _selected = i),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            // A faint track the full height of the chart, so an
                            // empty day still has a place and a short one reads
                            // as short rather than as missing.
                            Container(
                              width: 28,
                              height: _barHeight,
                              alignment: Alignment.bottomCenter,
                              decoration: BoxDecoration(
                                color: AppColors.bg,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: i == _selected
                                      ? AppColors.brandTintBorder
                                      : AppColors.line2,
                                ),
                              ),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 200),
                                width: 28,
                                height: values[i] == 0
                                    ? 0
                                    : 8 +
                                          (_barHeight - 10) *
                                              (values[i] / ceiling),
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: i == _selected
                                        ? const [
                                            AppColors.brand,
                                            AppColors.brandStrong,
                                          ]
                                        : const [
                                            Color(0xFFF4DDD8),
                                            Color(0xFFEFD3CD),
                                          ],
                                  ),
                                  borderRadius: BorderRadius.circular(9),
                                ),
                              ),
                            ),
                            const SizedBox(height: AppSpace.x8),
                            // Capped: the chart body is a fixed height --
                            // graphical, not something that should grow with
                            // text -- and uncapped labels overflowed it at 2x.
                            MediaQuery.withClampedTextScaling(
                              maxScaleFactor: 1.3,
                              child: Column(
                                children: [
                                  Text(
                                    DateFormat('E').format(week[i])[0],
                                    style: AppText.mono.copyWith(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      color: i == _selected
                                          ? AppColors.brandStrong
                                          : AppColors.ink4,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Container(
                                    width: 22,
                                    height: 20,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: week[i] == todayDate
                                          ? AppColors.ink
                                          : Colors.transparent,
                                      borderRadius: BorderRadius.circular(7),
                                    ),
                                    child: Text(
                                      '${week[i].day}',
                                      style: AppText.mono.copyWith(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        color: week[i] == todayDate
                                            ? AppColors.surface
                                            : AppColors.ink3,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static int? _secondsOf(String? hhmm) {
    if (hhmm == null) return null;
    final parts = hhmm.split(':').map(int.tryParse).toList();
    if (parts.length < 2 || parts.any((p) => p == null || p < 0)) return null;
    return parts[0]! * 3600 + parts[1]! * 60;
  }

  static String _hm(int seconds) =>
      '${seconds ~/ 3600}h ${(seconds % 3600 ~/ 60).toString().padLeft(2, '0')}m';
}

class _ActivityRow extends StatelessWidget {
  const _ActivityRow({required this.day});

  final AttendanceDay day;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final isToday =
        day.date.year == now.year &&
        day.date.month == now.month &&
        day.date.day == now.day;
    final open = day.isOpen;
    final range = day.clockIn == null
        ? '—'
        : '${_hhmm(day.clockIn!)} — '
              '${day.clockOut == null ? 'In Progress' : _hhmm(day.clockOut!)}';

    return Semantics(
      button: true,
      label:
          '${DateFormat('EEEE d MMMM').format(day.date)}, $range, '
          'worked ${day.workedHour ?? 'unknown'}. Request a correction.',
      excludeSemantics: true,
      child: Pressable(
        scale: 0.99,
        onTap: () => context.push('/time/correction', extra: day),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpace.x14,
            vertical: AppSpace.x10,
          ),
          child: Row(
            children: [
              // Constrained rather than fixed: "Wed" at 2x needs more than
              // 46pt, and a hard width clips it instead of letting it grow.
              ConstrainedBox(
                constraints: BoxConstraints(
                  minWidth: 46,
                  maxWidth: MediaQuery.textScalerOf(
                    context,
                  ).scale(46).clamp(46, 96),
                ),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  decoration: BoxDecoration(
                    color: isToday ? AppColors.brandTint : AppColors.bg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: isToday
                          ? AppColors.brandTintBorder
                          : AppColors.line2,
                    ),
                  ),
                  child: Column(
                    children: [
                      Text(
                        DateFormat('d').format(day.date),
                        style: AppText.cardTitle.copyWith(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          height: 1.1,
                          color: isToday
                              ? AppColors.brandStrong
                              : AppColors.ink,
                        ),
                      ),
                      Text(
                        DateFormat('EEE').format(day.date).toUpperCase(),
                        style: AppText.eyebrow.copyWith(
                          fontSize: 9.5,
                          letterSpacing: 0.6,
                          color: isToday
                              ? AppColors.brandStrong
                              : AppColors.ink4,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: AppSpace.x12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (open) ...[
                          Container(
                            width: 7,
                            height: 7,
                            decoration: const BoxDecoration(
                              color: AppColors.successDot,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                        ],
                        Flexible(
                          child: Text(
                            range,
                            style: AppText.mono.copyWith(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (day.shiftName != null) ...[
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          const Icon(
                            Icons.schedule_rounded,
                            size: 11,
                            color: AppColors.ink4,
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              day.shiftName!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.meta,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: AppSpace.x8),
              _Pill(
                label: day.workedHour ?? '—',
                background: open || day.workedHour == null
                    ? AppColors.bg2
                    : AppColors.successBg,
                foreground: open || day.workedHour == null
                    ? AppColors.ink3
                    : AppColors.success,
                border: open || day.workedHour == null
                    ? AppColors.line2
                    : AppColors.successBg,
              ),
              const SizedBox(width: 2),
              const Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: AppColors.ink4,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// "09:29:00" -> "09:29". The seconds are noise in a log row.
  static String _hhmm(String value) {
    final parts = value.split(':');
    return parts.length >= 2 ? '${parts[0]}:${parts[1]}' : value;
  }
}

class _EmptyActivity extends StatelessWidget {
  const _EmptyActivity();

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const EyebrowLabel('Nothing yet'),
          const SizedBox(height: AppSpace.x8),
          Text(
            'Your attendance will appear here once you check in.',
            style: AppText.body,
          ),
        ],
      ),
    );
  }
}

class _AttendanceSkeleton extends StatelessWidget {
  const _AttendanceSkeleton();

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.screen,
        AppSpace.x6,
        AppSpace.screen,
        AppSpace.scrollBottom,
      ),
      children: const [
        AppCard.skeleton(height: 170),
        SizedBox(height: AppSpace.x12),
        AppCard.skeleton(height: 190),
        SizedBox(height: AppSpace.x18),
        AppCard.skeleton(height: 220),
      ],
    );
  }
}
