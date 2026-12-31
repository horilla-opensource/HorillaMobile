import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../core/theme/tokens.dart';
import '../../../shared/widgets/app_card.dart';
import '../../../shared/widgets/app_primitives.dart';
import '../../../shared/widgets/app_top_bar.dart';
import '../../../shared/widgets/pressable.dart';
import '../../punchfix/data/punch_fix_api.dart';
import '../../punchfix/ui/punch_fix_editor_screen.dart';
import '../data/attendance_api.dart';
import '../data/summary_models.dart';

/// The month's day-wise summary as a calendar: one status code on every day,
/// worked out by the server exactly as the web Monthly Summary does.
class MonthlySummaryScreen extends ConsumerWidget {
  const MonthlySummaryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final month = ref.watch(attendanceMonthProvider);
    final overview = ref.watch(attendanceOverviewProvider);
    final summary = overview.value?.summary;
    // Loaded before a day is tapped: the sheet offers a request only on a server that has them.
    ref.watch(punchFixSupportedProvider);
    final now = DateTime.now();
    final isCurrent = month.year == now.year && month.month == now.month;

    void go(int by) => ref
        .read(attendanceMonthProvider.notifier)
        .select(DateTime(month.year, month.month + by));

    return Scaffold(
      backgroundColor: AppColors.bg,
      body: Column(
        children: [
          AppTopBar(title: 'Day-Wise Summary', onBack: () => context.pop()),
          Expanded(
            child: RefreshIndicator(
              color: AppColors.brandStrong,
              onRefresh: () async =>
                  ref.refresh(attendanceOverviewProvider.future),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(
                  AppSpace.screen,
                  AppSpace.x6,
                  AppSpace.screen,
                  AppSpace.scrollBottom,
                ),
                children: [
                  _MonthSwitch(
                    month: month,
                    onPrevious: () => go(-1),
                    onNext: isCurrent ? null : () => go(1),
                  ),
                  const SizedBox(height: AppSpace.x12),
                  if (summary == null && overview.isLoading)
                    const AppCard.skeleton(height: 360)
                  else if (summary == null)
                    const _Unavailable()
                  else ...[
                    _Totals(summary: summary),
                    if (summary.conflict > 0) ...[
                      const SizedBox(height: AppSpace.x12),
                      _Attention(count: summary.conflict),
                    ],
                    const SizedBox(height: AppSpace.x12),
                    _CalendarCard(month: month, summary: summary),
                    const SizedBox(height: AppSpace.x12),
                    const _Legend(),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MonthSwitch extends StatelessWidget {
  const _MonthSwitch({
    required this.month,
    required this.onPrevious,
    required this.onNext,
  });

  final DateTime month;
  final VoidCallback onPrevious;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    Widget arrow(IconData icon, VoidCallback? onTap, String label) => Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: Pressable(
        onTap: onTap,
        child: Container(
          width: kMinHitTarget - 6,
          height: kMinHitTarget - 6,
          decoration: BoxDecoration(
            color: AppColors.surface,
            shape: BoxShape.circle,
            border: Border.all(color: AppColors.cardBorder),
          ),
          child: Icon(
            icon,
            size: 22,
            color: onTap == null ? AppColors.line3 : AppColors.ink,
          ),
        ),
      ),
    );

    return Row(
      children: [
        arrow(Icons.chevron_left_rounded, onPrevious, 'Previous Month'),
        Expanded(
          child: Center(
            child: Text(
              DateFormat('MMMM yyyy').format(month),
              style: AppText.cardTitle.copyWith(
                fontSize: 16,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ),
        arrow(Icons.chevron_right_rounded, onNext, 'Next Month'),
      ],
    );
  }
}

/// Day counts and hours of the month, in one card.
class _Totals extends StatelessWidget {
  const _Totals({required this.summary});

  final MonthlySummary summary;

  @override
  Widget build(BuildContext context) {
    final leave = summary.paidLeave + summary.unpaidLeave;
    final off = summary.weekOff + summary.holiday;
    return AppCard(
      padding: const EdgeInsets.all(AppSpace.x16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(child: EyebrowLabel('This Month')),
              Text(
                '${_hm(summary.workedSeconds)} Of ${_hm(summary.expectedSeconds)}',
                style: AppText.mono.copyWith(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.x12),
          Row(
            children: [
              _Count(
                label: 'Present',
                value: MonthlySummary.count(summary.present),
                color: AppColors.success,
                tint: AppColors.successBg,
              ),
              const SizedBox(width: AppSpace.x8),
              _Count(
                label: 'Absent',
                value: MonthlySummary.count(summary.absent),
                color: AppColors.danger,
                tint: AppColors.dangerBg,
              ),
              const SizedBox(width: AppSpace.x8),
              _Count(
                label: 'Leave',
                value: MonthlySummary.count(leave),
                color: AppColors.infoInk,
                tint: AppColors.infoBg,
              ),
              const SizedBox(width: AppSpace.x8),
              _Count(
                label: 'Off Days',
                value: MonthlySummary.count(off),
                color: AppColors.brandStrong,
                tint: AppColors.brandTint,
              ),
            ],
          ),
        ],
      ),
    );
  }

  static String _hm(int seconds) =>
      '${seconds ~/ 3600}h ${(seconds % 3600 ~/ 60).toString().padLeft(2, '0')}m';
}

class _Count extends StatelessWidget {
  const _Count({
    required this.label,
    required this.value,
    required this.color,
    required this.tint,
  });

  final String label;
  final String value;
  final Color color;
  final Color tint;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Semantics(
        container: true,
        label: '$label $value',
        excludeSemantics: true,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: tint,
            borderRadius: BorderRadius.circular(AppRadii.tile - 2),
          ),
          child: Column(
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  value,
                  style: AppText.mono.copyWith(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: color,
                  ),
                ),
              ),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  style: AppText.meta.copyWith(fontSize: 10.5, color: color),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Attention extends StatelessWidget {
  const _Attention({required this.count});

  final num count;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: AppColors.warningBg,
        borderRadius: BorderRadius.circular(AppRadii.tile),
        border: Border.all(color: AppColors.warningBorder),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.error_outline_rounded,
            size: 18,
            color: AppColors.warning,
          ),
          const SizedBox(width: AppSpace.x10),
          Expanded(
            child: Text(
              '${MonthlySummary.count(count)} '
              '${count == 1 ? 'Day Needs' : 'Days Need'} Attention',
              style: AppText.body.copyWith(
                fontWeight: FontWeight.w700,
                color: AppColors.warningInk,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// How a status is drawn: the same solid pastel chips as the web day-wise
/// view, with a split day cut corner to corner into its two halves.
class ChipLook {
  const ChipLook._(this.colors, this.fg, {this.outlined = false});

  /// One colour, or two for a day made of two halves.
  final List<Color> colors;
  final Color fg;

  /// A week off: an empty square, like a day still to come.
  final bool outlined;

  static const _green = Color(0xFF86EFAC);
  static const _red = Color(0xFFFCA5A5);
  static const _blue = Color(0xFF93C5FD);
  static const _orange = Color(0xFFFDBA74);
  static const _ink = Color(0xFF1F2937);

  static Color? _half(String code) => switch (code) {
    'P' => _green,
    'A' || 'SH' => _red,
    'PL' => _blue,
    'UL' => _orange,
    _ => null,
  };

  static ChipLook of(String status, String code) {
    switch (status) {
      case 'present':
        return const ChipLook._([_green], Color(0xFF14532D));
      case 'half_present':
        return const ChipLook._([_green, _blue], _ink);
      case 'half_absent':
        return const ChipLook._([_red, _green], _ink);
      case 'split':
        final halves = code.split('/').map(_half).toList();
        if (halves.length == 2 && !halves.contains(null)) {
          return ChipLook._([halves[0]!, halves[1]!], _ink);
        }
        return const ChipLook._([_blue], _ink);
      case 'partial_hours':
        return const ChipLook._([Color(0xFF67E8F9)], Color(0xFF155E75));
      case 'short':
      case 'absent':
        return const ChipLook._([_red], Color(0xFF7F1D1D));
      case 'paid_leave':
        return const ChipLook._([_blue], Color(0xFF1E3A8A));
      case 'unpaid_leave':
        return const ChipLook._([_orange], Color(0xFF7C2D12));
      case 'holiday':
        return const ChipLook._([Color(0xFF5EEAD4)], Color(0xFF134E4A));
      case 'future':
        return const ChipLook._([Color(0xFFEEF1F5)], Color(0xFF94A3B8));
      case 'week_off':
      case 'weekend':
        return const ChipLook._(
          [Colors.transparent],
          AppColors.ink4,
          outlined: true,
        );
      default:
        return const ChipLook._([Colors.transparent], AppColors.ink4);
    }
  }

  BoxDecoration decoration(double radius) {
    final shape = BorderRadius.circular(radius);
    final border = outlined
        ? Border.all(color: const Color(0xFFE5E7EB))
        : null;
    if (colors.length == 2) {
      return BoxDecoration(
        borderRadius: shape,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [colors[0], colors[0], colors[1], colors[1]],
          stops: const [0, 0.5, 0.5, 1],
        ),
      );
    }
    return BoxDecoration(color: colors.first, borderRadius: shape, border: border);
  }
}

/// A status code on its coloured square.
class _Chip extends StatelessWidget {
  const _Chip({required this.status, required this.code, this.radius = 9});

  final String status;
  final String code;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final look = ChipLook.of(status, code);
    return DecoratedBox(
      decoration: look.decoration(radius),
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Text(
              code,
              maxLines: 1,
              style: AppText.mono.copyWith(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: look.fg,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CalendarCard extends StatelessWidget {
  const _CalendarCard({required this.month, required this.summary});

  final DateTime month;
  final MonthlySummary summary;

  @override
  Widget build(BuildContext context) {
    final days = DateUtils.getDaysInMonth(month.year, month.month);
    final lead = DateTime(month.year, month.month).weekday - 1; // Monday first
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    const heads = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

    return AppCard(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.x10,
        AppSpace.x14,
        AppSpace.x10,
        AppSpace.x12,
      ),
      // The grid is fixed-shape artwork: capped so the cells never outgrow
      // their squares at large text sizes.
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.15,
        child: Column(
          children: [
            Row(
              children: [
                for (final h in heads)
                  Expanded(
                    child: Center(
                      child: Text(
                        h,
                        style: AppText.eyebrow.copyWith(fontSize: 10.5),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: AppSpace.x8),
            GridView.count(
              crossAxisCount: 7,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 4,
              crossAxisSpacing: 2,
              childAspectRatio: 0.72,
              children: [
                for (var i = 0; i < lead; i++) const SizedBox.shrink(),
                for (var d = 1; d <= days; d++)
                  _DayCell(
                    date: DateTime(month.year, month.month, d),
                    day: summary.dayOn(DateTime(month.year, month.month, d)),
                    isToday: DateTime(month.year, month.month, d) == today,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.date,
    required this.day,
    required this.isToday,
  });

  final DateTime date;
  final SummaryDay? day;
  final bool isToday;

  @override
  Widget build(BuildContext context) {
    final label =
        '${DateFormat('EEEE d MMMM').format(date)}, '
        '${day == null || day!.label.isEmpty ? 'No Status' : day!.label}';

    return Semantics(
      button: day != null,
      label: label,
      excludeSemantics: true,
      child: Pressable(
        scale: 0.94,
        onTap: day == null ? null : () => _showDay(context, day!),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              constraints: const BoxConstraints(minWidth: 20),
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              decoration: BoxDecoration(
                color: isToday ? AppColors.ink : Colors.transparent,
                borderRadius: BorderRadius.circular(7),
              ),
              child: Text(
                '${date.day}',
                textAlign: TextAlign.center,
                style: AppText.mono.copyWith(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: isToday ? AppColors.surface : AppColors.ink3,
                ),
              ),
            ),
            const SizedBox(height: 3),
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 38),
                child: AspectRatio(
                  aspectRatio: 1,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned.fill(
                        child: _Chip(
                          status: day?.status ?? '',
                          code: day?.code ?? '',
                        ),
                      ),
                      if ((day?.conflict ?? false) ||
                          (day?.resolved ?? false))
                        Positioned(
                          top: -2,
                          right: -2,
                          child: Container(
                            width: 9,
                            height: 9,
                            decoration: BoxDecoration(
                              color: (day?.conflict ?? false)
                                  ? const Color(0xFFE85D04)
                                  : const Color(0xFF10B981),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: AppColors.surface,
                                width: 1.5,
                              ),
                            ),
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
    );
  }
}

/// Why a day cannot be asked about, or null when it can: a day still to come
/// has nothing to correct, and a day of approved leave is not worked.
String? _blockedReason(SummaryDay day) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  if (day.date.isAfter(today)) return 'This Day Has Not Happened Yet';
  if (day.status == 'paid_leave' || day.status == 'unpaid_leave') {
    return 'This Day Is On Approved Leave';
  }
  return null;
}

void _showDay(BuildContext context, SummaryDay day) {
  final host = context;
  final container = ProviderScope.containerOf(context);
  final offered = container.read(punchFixSupportedProvider).value ?? false;
  final blocked = _blockedReason(day);
  showModalBottomSheet<void>(
    context: context,
    // Over the floating tab bar, or its bar hides the sheet's lower half.
    useRootNavigator: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (context) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpace.x20,
          AppSpace.x20,
          AppSpace.x20,
          AppSpace.x16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    DateFormat('EEEE, d MMMM').format(day.date),
                    style: AppText.cardTitle.copyWith(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                if (day.code.isNotEmpty)
                  SizedBox(
                    width: 52,
                    height: 36,
                    child: _Chip(
                      status: day.status,
                      code: day.code,
                      radius: 10,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: AppSpace.x6),
            Text(
              day.label.isEmpty ? 'No Status' : day.label,
              style: AppText.body.copyWith(
                fontWeight: FontWeight.w700,
                color: AppColors.ink2,
              ),
            ),
            if (day.detail.isNotEmpty || day.hours.isNotEmpty) ...[
              const SizedBox(height: AppSpace.x12),
              Row(
                children: [
                  if (day.detail.isNotEmpty)
                    Expanded(
                      child: _Fact(
                        icon: Icons.schedule_rounded,
                        text: day.detail,
                      ),
                    ),
                  if (day.hours.isNotEmpty)
                    _Fact(icon: Icons.timelapse_rounded, text: day.hours),
                ],
              ),
            ],
            if (offered) ...[
              const SizedBox(height: AppSpace.x16),
              // Disabled, not hidden: the person sees the option exists and
              // why it is closed for this day.
              _ActionRow(
                icon: Icons.edit_calendar_outlined,
                title: 'Request A Correction',
                subtitle: blocked ?? 'Ask For This Day\'s Punches To Be Fixed',
                onTap: blocked != null
                    ? null
                    : () async {
                        Navigator.of(context).pop();
                        await host.push(
                          '/time/fix',
                          extra: FixEditorArgs(date: day.date),
                        );
                        container.invalidate(attendanceOverviewProvider);
                      },
              ),
            ],
            if (day.conflict) ...[
              const SizedBox(height: AppSpace.x12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(AppSpace.x12),
                decoration: BoxDecoration(
                  color: AppColors.warningBg,
                  borderRadius: BorderRadius.circular(AppRadii.tile - 2),
                  border: Border.all(color: AppColors.warningBorder),
                ),
                child: Text(
                  day.reason.isEmpty
                      ? 'This Day Needs A Decision From HR.'
                      : day.reason,
                  style: AppText.meta.copyWith(
                    color: AppColors.warningInk,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

class _Fact extends StatelessWidget {
  const _Fact({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: AppColors.ink4),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            text,
            style: AppText.mono.copyWith(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(width: AppSpace.x12),
      ],
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend();

  /// Short names, so the whole key fits on two lines.
  static const _items = [
    ('P', 'Present', 'present'),
    ('HD', 'Half Day', 'half_present'),
    ('HA', 'Half Absent', 'half_absent'),
    ('PH', 'Partial', 'partial_hours'),
    ('SH', 'Short', 'short'),
    ('A', 'Absent', 'absent'),
    ('PL', 'Paid', 'paid_leave'),
    ('UL', 'Unpaid', 'unpaid_leave'),
    ('H', 'Holiday', 'holiday'),
    ('', 'Week Off', 'week_off'),
  ];

  @override
  Widget build(BuildContext context) {
    final label = AppText.meta.copyWith(fontSize: 10);
    return AppCard(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpace.x10,
        vertical: AppSpace.x10,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: AppSpace.x8,
            runSpacing: AppSpace.x6,
            children: [
              for (final (code, name, status) in _items)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 20,
                      height: 14,
                      child: _Chip(status: status, code: code, radius: 4),
                    ),
                    const SizedBox(width: 3),
                    Text(name, style: label),
                  ],
                ),
            ],
          ),
          const SizedBox(height: AppSpace.x6),
          Text(
            'Two Codes, Like P/SH, Are The Two Halves Of The Day.',
            style: label.copyWith(color: AppColors.ink4, fontSize: 9.5),
          ),
        ],
      ),
    );
  }
}

class _Unavailable extends StatelessWidget {
  const _Unavailable();

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const EyebrowLabel('Not Available'),
          const SizedBox(height: AppSpace.x8),
          Text(
            'This Server Does Not Offer The Day-Wise Summary Yet.',
            style: AppText.body,
          ),
        ],
      ),
    );
  }
}

/// A row in the style of the Requests menu: an icon tile, a title, a line of
/// help and a chevron. Dimmed, and not tappable, when [onTap] is null.
class _ActionRow extends StatelessWidget {
  const _ActionRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: '$title, $subtitle',
      excludeSemantics: true,
      child: Opacity(
        opacity: enabled ? 1 : 0.55,
        child: Pressable(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(AppSpace.x14),
            decoration: BoxDecoration(
              color: AppColors.bg2,
              borderRadius: BorderRadius.circular(AppRadii.card),
            ),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(AppRadii.iconTile),
                  ),
                  child: Icon(
                    icon,
                    size: 20,
                    color: enabled ? AppColors.brandStrong : AppColors.ink4,
                  ),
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
                      const SizedBox(height: 2),
                      Text(subtitle, style: AppText.meta),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right, color: AppColors.ink4),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
