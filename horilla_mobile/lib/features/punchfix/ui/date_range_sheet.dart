import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/theme/tokens.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/app_filter_chip.dart';

/// The most days one request may cover.
const maxRangeDays = 31;

/// Asks for a range of past days in an offcanvas: two date chips, quick ranges and a
/// month calendar that paints the range. Resolves to null when it is dismissed.
Future<DateTimeRange?> pickDateRange(
  BuildContext context, {
  DateTime? today,
  DateTime? first,
}) {
  final now = today ?? DateTime.now();
  final last = DateTime(now.year, now.month, now.day);
  return showModalBottomSheet<DateTimeRange>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.surface,
    showDragHandle: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadii.hero)),
    ),
    builder: (_) => DateRangeSheet(
      last: last,
      first: first ?? last.subtract(const Duration(days: 366)),
    ),
  );
}

DateTime _day(DateTime value) => DateTime(value.year, value.month, value.day);

class DateRangeSheet extends StatefulWidget {
  const DateRangeSheet({super.key, required this.last, required this.first});

  /// The latest day that may be picked (today).
  final DateTime last;

  /// The earliest day that may be picked.
  final DateTime first;

  @override
  State<DateRangeSheet> createState() => _DateRangeSheetState();
}

class _DateRangeSheetState extends State<DateRangeSheet> {
  DateTime? _start;
  DateTime? _end;
  late DateTime _month = DateTime(widget.last.year, widget.last.month);

  int get _count =>
      _start == null ? 0 : (_end ?? _start!).difference(_start!).inDays + 1;

  bool _enabled(DateTime day) {
    if (day.isAfter(widget.last) || day.isBefore(_day(widget.first))) {
      return false;
    }
    final start = _start;
    if (start != null && _end == null && !day.isBefore(start)) {
      return day.difference(start).inDays < maxRangeDays;
    }
    return true;
  }

  void _tap(DateTime day) {
    setState(() {
      final start = _start;
      if (start == null || _end != null || day.isBefore(start)) {
        _start = day;
        _end = null;
      } else {
        _end = day;
      }
    });
  }

  void _preset(DateTime start, DateTime end) {
    final cappedEnd = end.isAfter(widget.last) ? widget.last : end;
    setState(() {
      _start = start;
      _end = cappedEnd;
      _month = DateTime(start.year, start.month);
    });
  }

  List<(String, DateTime, DateTime)> get _presets {
    final today = widget.last;
    final weekStart = today.subtract(Duration(days: today.weekday % 7));
    final monthStart = DateTime(today.year, today.month);
    final lastMonthStart = DateTime(today.year, today.month - 1);
    return [
      ('Last 7 Days', today.subtract(const Duration(days: 6)), today),
      ('This Week', weekStart, today),
      (
        'Last Week',
        weekStart.subtract(const Duration(days: 7)),
        weekStart.subtract(const Duration(days: 1)),
      ),
      ('This Month', monthStart, today),
      (
        'Last Month',
        lastMonthStart,
        monthStart.subtract(const Duration(days: 1)),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final start = _start;
    final end = _end;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          AppSpace.x20,
          0,
          AppSpace.x20,
          AppSpace.x16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Request For Multiple Dates', style: AppText.cardTitle),
            const SizedBox(height: AppSpace.x4),
            Text(
              'Pick The First And The Last Day, Up To $maxRangeDays Days',
              style: AppText.meta,
            ),
            const SizedBox(height: AppSpace.x14),
            Row(
              children: [
                Expanded(
                  child: _DateChip(
                    label: 'From',
                    value: start,
                    active: start == null || end != null,
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: AppSpace.x8),
                  child: Icon(
                    Icons.arrow_forward_rounded,
                    size: 18,
                    color: AppColors.ink4,
                  ),
                ),
                Expanded(
                  child: _DateChip(
                    label: 'Till',
                    value: end,
                    active: start != null && end == null,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpace.x12),
            SizedBox(
              height: 38,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _presets.length,
                separatorBuilder: (_, _) => const SizedBox(width: AppSpace.x8),
                itemBuilder: (_, i) {
                  final (label, from, till) = _presets[i];
                  return AppFilterChip(
                    label: label,
                    selected:
                        start != null &&
                        end != null &&
                        _day(from) == start &&
                        _day(till.isAfter(widget.last) ? widget.last : till) ==
                            end,
                    onTap: () => _preset(_day(from), _day(till)),
                  );
                },
              ),
            ),
            const SizedBox(height: AppSpace.x12),
            _MonthHeader(
              month: _month,
              canGoBack: !DateTime(
                _month.year,
                _month.month,
              ).isBefore(DateTime(widget.first.year, widget.first.month + 1)),
              canGoForward: DateTime(
                _month.year,
                _month.month + 1,
              ).isBefore(widget.last),
              onBack: () => setState(
                () => _month = DateTime(_month.year, _month.month - 1),
              ),
              onForward: () => setState(
                () => _month = DateTime(_month.year, _month.month + 1),
              ),
            ),
            const SizedBox(height: AppSpace.x6),
            _MonthGrid(
              month: _month,
              start: start,
              end: end,
              today: widget.last,
              enabled: _enabled,
              onTap: _tap,
            ),
            const SizedBox(height: AppSpace.x12),
            _Summary(start: start, end: end, count: _count),
            const SizedBox(height: AppSpace.x14),
            Row(
              children: [
                Expanded(
                  child: AppButton(
                    label: 'Clear',
                    tone: AppButtonTone.quiet,
                    onPressed: start == null
                        ? null
                        : () => setState(() {
                            _start = null;
                            _end = null;
                          }),
                  ),
                ),
                const SizedBox(width: AppSpace.x10),
                Expanded(
                  flex: 2,
                  child: AppButton(
                    label: 'Open Editor',
                    icon: Icons.edit_calendar_outlined,
                    onPressed: start == null
                        ? null
                        : () => Navigator.pop(
                            context,
                            DateTimeRange(start: start, end: end ?? start),
                          ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _DateChip extends StatelessWidget {
  const _DateChip({
    required this.label,
    required this.value,
    required this.active,
  });

  final String label;
  final DateTime? value;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpace.x12,
        vertical: AppSpace.x10,
      ),
      decoration: BoxDecoration(
        color: active ? AppColors.brandTint : AppColors.bg2,
        borderRadius: BorderRadius.circular(AppRadii.tile),
        border: Border.all(
          color: active ? AppColors.brandTintBorder : Colors.transparent,
          width: 1.4,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label.toUpperCase(),
            style: AppText.eyebrow.copyWith(
              color: active ? AppColors.brandTintInk : AppColors.ink4,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value == null ? 'Select' : DateFormat('EEE, d MMM').format(value!),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppText.body.copyWith(
              fontWeight: FontWeight.w700,
              color: value == null ? AppColors.ink4 : AppColors.ink,
            ),
          ),
        ],
      ),
    );
  }
}

class _MonthHeader extends StatelessWidget {
  const _MonthHeader({
    required this.month,
    required this.canGoBack,
    required this.canGoForward,
    required this.onBack,
    required this.onForward,
  });

  final DateTime month;
  final bool canGoBack;
  final bool canGoForward;
  final VoidCallback onBack;
  final VoidCallback onForward;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        IconButton(
          tooltip: 'Previous Month',
          onPressed: canGoBack ? onBack : null,
          icon: const Icon(Icons.chevron_left_rounded),
        ),
        Expanded(
          child: Text(
            DateFormat('MMMM yyyy').format(month),
            textAlign: TextAlign.center,
            style: AppText.cardTitle,
          ),
        ),
        IconButton(
          tooltip: 'Next Month',
          onPressed: canGoForward ? onForward : null,
          icon: const Icon(Icons.chevron_right_rounded),
        ),
      ],
    );
  }
}

class _MonthGrid extends StatelessWidget {
  const _MonthGrid({
    required this.month,
    required this.start,
    required this.end,
    required this.today,
    required this.enabled,
    required this.onTap,
  });

  final DateTime month;
  final DateTime? start;
  final DateTime? end;
  final DateTime today;
  final bool Function(DateTime) enabled;
  final ValueChanged<DateTime> onTap;

  static const _weekdays = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

  @override
  Widget build(BuildContext context) {
    final lead =
        DateTime(month.year, month.month).weekday %
        7; // weeks run Sunday to Saturday
    final days = DateUtils.getDaysInMonth(month.year, month.month);
    final cells = <DateTime?>[
      for (var i = 0; i < lead; i++) null,
      for (var d = 1; d <= days; d++) DateTime(month.year, month.month, d),
    ];
    while (cells.length % 7 != 0) {
      cells.add(null);
    }
    return Column(
      children: [
        Row(
          children: [
            for (final w in _weekdays)
              Expanded(
                child: Center(
                  child: Text(
                    w,
                    style: AppText.eyebrow.copyWith(color: AppColors.ink4),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: AppSpace.x4),
        for (var row = 0; row < cells.length ~/ 7; row++)
          Row(
            children: [
              for (var col = 0; col < 7; col++)
                Expanded(child: _cell(cells[row * 7 + col])),
            ],
          ),
      ],
    );
  }

  Widget _cell(DateTime? day) {
    if (day == null) return const SizedBox(height: 44);
    final from = start;
    final till = end ?? start;
    final isStart = from != null && day == from;
    final isEnd = till != null && day == till;
    final inside =
        from != null &&
        till != null &&
        !day.isBefore(from) &&
        !day.isAfter(till);
    final edge = isStart || isEnd;
    final on = enabled(day);
    final banded = inside && from != till;
    return Semantics(
      button: true,
      enabled: on,
      selected: edge,
      label: DateFormat('EEEE, d MMMM').format(day),
      child: InkResponse(
        key: ValueKey('day-${DateFormat('yyyy-MM-dd').format(day)}'),
        onTap: on ? () => onTap(day) : null,
        radius: 24,
        child: SizedBox(
          height: 44,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (banded)
                Positioned.fill(
                  top: 5,
                  bottom: 5,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: ColoredBox(
                          color: isStart
                              ? Colors.transparent
                              : AppColors.brandTint,
                        ),
                      ),
                      Expanded(
                        child: ColoredBox(
                          color: isEnd
                              ? Colors.transparent
                              : AppColors.brandTint,
                        ),
                      ),
                    ],
                  ),
                ),
              Container(
                width: 38,
                height: 38,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: edge ? AppColors.brandStrong : Colors.transparent,
                  border: !edge && day == today
                      ? Border.all(color: AppColors.brandStrong, width: 1.4)
                      : null,
                ),
                child: Text(
                  '${day.day}',
                  style: AppText.body.copyWith(
                    fontWeight: edge || day == today
                        ? FontWeight.w800
                        : FontWeight.w600,
                    color: edge
                        ? Colors.white
                        : on
                        ? AppColors.ink
                        : AppColors.line3,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary({required this.start, required this.end, required this.count});

  final DateTime? start;
  final DateTime? end;
  final int count;

  @override
  Widget build(BuildContext context) {
    final text = start == null
        ? 'Tap The First Day Of The Range'
        : end == null
        ? 'Now Tap The Last Day, Or Open The Editor For This Day Only'
        : '$count ${count == 1 ? 'Day' : 'Days'} Selected';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpace.x12,
        vertical: AppSpace.x10,
      ),
      decoration: BoxDecoration(
        color: end == null ? AppColors.bg2 : AppColors.infoBg,
        borderRadius: BorderRadius.circular(AppRadii.tile),
      ),
      child: Row(
        children: [
          Icon(
            end == null
                ? Icons.touch_app_outlined
                : Icons.event_available_outlined,
            size: 18,
            color: end == null ? AppColors.ink3 : AppColors.infoInk,
          ),
          const SizedBox(width: AppSpace.x8),
          Expanded(
            child: Text(
              text,
              style: AppText.meta.copyWith(
                color: end == null ? AppColors.ink3 : AppColors.infoInk,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
