import 'dart:async';
import 'dart:ui' show FontFeature;
import 'package:flutter/services.dart' show HapticFeedback;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../core/api/api_failure.dart';
import '../../../core/theme/tokens.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/app_card.dart';
import '../../../shared/widgets/app_top_bar.dart';
import '../data/punch_fix_api.dart';
import '../data/punch_fix_models.dart';
import 'punch_fix_timeline.dart';

/// What the editor opens: a day, a span of days, or a request to answer.
class FixEditorArgs {
  const FixEditorArgs({
    this.date,
    this.from,
    this.till,
    this.requestId,
    this.employeeId,
  });

  final DateTime? date;
  final DateTime? from;
  final DateTime? till;
  final int? requestId;
  final int? employeeId;
}

enum _Mode { request, update, review, view }

/// The timeline editor of an attendance fix request. A person edits the day's
/// punches, sees what the day adds up to (worked out by the server), and sends
/// the edits to a manager with a reason; the manager opens the same screen with
/// the request's edits drawn on it and approves or rejects.
class PunchFixEditorScreen extends ConsumerStatefulWidget {
  const PunchFixEditorScreen({super.key, required this.args});

  final FixEditorArgs args;

  @override
  ConsumerState<PunchFixEditorScreen> createState() => _EditorState();
}

class _EditorState extends ConsumerState<PunchFixEditorScreen> {
  _Mode _mode = _Mode.request;
  FixRequest? _fix;
  FixDay? _day;
  late DateTime _date;
  List<PunchEntry> _entries = const [];
  List<Map<String, dynamic>> _carried = const [];
  List<PunchEntry> _auto = const [];
  FixFigures _figures = FixFigures.empty;
  bool _loading = true;
  bool _busy = false;
  String? _error;
  Timer? _debounce;

  // A request over several days keeps what was edited on each while the
  // person moves between them.
  final Map<String, DayEdit> _edits = {};
  List<DateTime> _span = const [];
  bool _all = true;
  bool _override = false;

  int? get _employeeId => widget.args.employeeId ?? _fix?.employee.id;
  bool get _multi => _span.length > 1;

  @override
  void initState() {
    super.initState();
    final a = widget.args;
    _date = a.date ?? a.from ?? DateTime.now();
    if (a.from != null && a.till != null) {
      var d = DateTime(a.from!.year, a.from!.month, a.from!.day);
      final last = DateTime(a.till!.year, a.till!.month, a.till!.day);
      final days = <DateTime>[];
      while (!d.isAfter(last) && days.length < 31) {
        days.add(d);
        d = DateTime(d.year, d.month, d.day + 1);
      }
      _span = days;
      _date = days.first;
    }
    _open();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _open() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final api = ref.read(punchFixApiProvider);
      if (widget.args.requestId != null && _fix == null) {
        final fix = await api.request(widget.args.requestId!);
        _fix = fix;
        _date = fix.day;
        _mode = fix.waiting && fix.canReview
            ? _Mode.review
            : fix.waiting && fix.isOwner
            ? _Mode.update
            : _Mode.view;
      }
      final day = await api.day(_date, employeeId: _employeeId);
      _day = day;
      _carried = const [];
      var entries = day.punches;
      if (_mode == _Mode.review || _mode == _Mode.update) {
        entries = withChanges(day.punches, _fix!.changes);
        _carried = [
          for (final c in _fix!.changes)
            if (c['op'] == 'assign') c,
        ];
      } else if (_mode == _Mode.request && day.waiting != null && !_multi) {
        // One request waits for a day, so it is opened for editing.
        _fix = day.waiting;
        _mode = _Mode.update;
        entries = withChanges(day.punches, day.waiting!.changes);
        _carried = [
          for (final c in day.waiting!.changes)
            if (c['op'] == 'assign') c,
        ];
      }
      _auto = const [];
      if (_multi) {
        final saved = _edits[dayKey(_date)];
        if (saved != null) {
          entries = withChanges(day.punches, saved.ops);
          _all = saved.all;
        } else {
          final copy = copiedOps(
            edits: _edits,
            day: _date,
            own: day.punches,
            override: _override,
          );
          if (copy.isNotEmpty) {
            entries = withChanges(day.punches, copy);
            _auto = entries;
          }
        }
      }
      _entries = entries;
      _figures = day.figures;
      if (mounted) setState(() => _loading = false);
      _preview();
    } on ApiFailure catch (failure) {
      if (mounted) {
        setState(() {
          _error = failure.message;
          _loading = false;
        });
      }
    }
  }

  List<Map<String, dynamic>> get _ops => [..._carried, ...opsOf(_entries)];

  void _preview() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () async {
      try {
        final figures = await ref
            .read(punchFixApiProvider)
            .preview(_date, _ops, employeeId: _employeeId);
        if (mounted) setState(() => _figures = figures);
      } on ApiFailure {
        // The figures stay as they were; sending is checked by the server.
      }
    });
  }

  void _stage(List<PunchEntry> entries) {
    entries.sort((a, b) => a.time.compareTo(b.time));
    setState(() => _entries = entries);
    _preview();
  }

  /// Keeps what this day holds for the days that follow.
  void _keepDay() {
    if (!_multi) return;
    final ops = opsOf(_entries);
    final auto = opsOf(_auto);
    final same = _auto.isNotEmpty && ops.toString() == auto.toString();
    if (ops.isEmpty || same) {
      _edits.remove(dayKey(_date));
    } else {
      _edits[dayKey(_date)] = DayEdit(
        ops: ops,
        all: _all,
        at: DateTime.now().millisecondsSinceEpoch,
      );
    }
  }

  Future<void> _goTo(DateTime date) async {
    _keepDay();
    _date = date;
    await _open();
  }

  bool get _dirty => _ops.isNotEmpty;
  int get _editedDays =>
      _edits.keys.where((k) => k != dayKey(_date)).length +
      (opsOf(_entries).isNotEmpty ? 1 : 0);

  bool get _editable =>
      _mode == _Mode.request ||
      _mode == _Mode.update ||
      _mode == _Mode.review;

  @override
  Widget build(BuildContext context) {
    final who = _day?.person.name ?? '';
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: Column(
        children: [
          AppTopBar(
            title: switch (_mode) {
              _Mode.review => 'Review Attendance Request',
              _Mode.view => 'Attendance Request',
              _ => 'New Attendance Request',
            },
            subtitle: who.isEmpty
                ? null
                : '$who · ${DateFormat('d MMM yyyy').format(_date)}',
            onBack: () => context.pop(),
          ),
          if (_multi) _DayStrip(days: _span, current: _date, onPick: _goTo),
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              child: KeyedSubtree(
                key: ValueKey('$_loading${dayKey(_date)}$_error'),
                child: _body(),
              ),
            ),
          ),
          if (!_loading && _error == null) _bar(),
        ],
      ),
    );
  }

  Widget _body() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpace.x20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: AppSpace.x12),
              AppButton(label: 'Try Again', onPressed: _open),
            ],
          ),
        ),
      );
    }
    final locked = _day?.locked ?? false;
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.screen,
        AppSpace.x12,
        AppSpace.screen,
        AppSpace.scrollBottom,
      ),
      children: [
        if (_multi) _MultiNote(edited: _editedDays, total: _span.length),
        if (_fix != null && _mode != _Mode.request) _ReasonNote(fix: _fix!),
        if (_day?.seal != null)
          _SealNote(seal: _day!.seal!)
        else if (locked && _mode == _Mode.request)
          const _Notice(
            icon: Icons.lock_outline,
            text:
                'This Day Is Approved, Change The Punches And Send An Attendance Request.',
          ),
        if (_mode == _Mode.review)
          const _Notice(
            icon: Icons.lock_outline,
            text:
                'Approving Locks This Day, The Biometric Devices Can No Longer Change It.',
          ),
        if (!_multi && _mode != _Mode.view) _dayPicker(),
        const SizedBox(height: AppSpace.x8),
        _Chips(figures: _figures),
        const SizedBox(height: AppSpace.x12),
        PunchFixTimeline(
          figures: _figures,
          date: _date,
          entries: _entries,
          editable: _editable,
          onAdd: _addPunchAt,
          onEdit: _editPunch,
          onMove: _movePunch,
        ),
        const SizedBox(height: AppSpace.x12),
        _punchList(),
      ],
    );
  }

  Widget _dayPicker() {
    final today = DateTime(
      DateTime.now().year,
      DateTime.now().month,
      DateTime.now().day,
    );
    final canNext = _date.isBefore(today);
    Widget step(IconData icon, String tip, VoidCallback? onTap) {
      return Tooltip(
        message: tip,
        child: Material(
          color: AppColors.surface,
          shape: CircleBorder(
            side: BorderSide(
              color: onTap == null ? AppColors.line2 : AppColors.line,
            ),
          ),
          elevation: onTap == null ? 0 : 1.5,
          shadowColor: const Color(0x33000000),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(
              width: 44,
              height: 44,
              child: Icon(
                icon,
                size: 22,
                color: onTap == null ? AppColors.line3 : AppColors.ink,
              ),
            ),
          ),
        ),
      );
    }

    final days = [
      for (var i = -3; i <= 3; i++) _date.add(Duration(days: i)),
    ];
    return Column(
      children: [
        Row(
          children: [
            step(
              Icons.chevron_left_rounded,
              'Previous Day',
              () => _goTo(_date.subtract(const Duration(days: 1))),
            ),
            const SizedBox(width: AppSpace.x10),
            Expanded(
              child: Material(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(22),
                elevation: 1.5,
                shadowColor: const Color(0x33000000),
                child: InkWell(
                  borderRadius: BorderRadius.circular(22),
                  onTap: () async {
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: _date,
                      firstDate: today.subtract(const Duration(days: 366)),
                      lastDate: today,
                      builder: pickerTheme,
                    );
                    if (picked != null) await _goTo(picked);
                  },
                  child: Container(
                    height: 44,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(color: AppColors.line),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(
                          Icons.event_rounded,
                          size: 18,
                          color: AppColors.brandStrong,
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            DateFormat('EEE, d MMM yyyy').format(_date),
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (_date == today) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.brandTint,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Text(
                              'Today',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: AppColors.brandTintInk,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: AppSpace.x10),
            step(
              Icons.chevron_right_rounded,
              'Next Day',
              canNext ? () => _goTo(_date.add(const Duration(days: 1))) : null,
            ),
          ],
        ),
        const SizedBox(height: AppSpace.x10),
        Row(
          children: [
            for (final d in days)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: _DayPill(
                    day: d,
                    selected: d == _date,
                    enabled: !d.isAfter(today),
                    onTap: () => _goTo(d),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _punchList() {
    if (_entries.isEmpty) {
      return const AppCard(
        child: Center(
          child: Padding(
            padding: EdgeInsets.all(AppSpace.x12),
            child: Text('No Punches On This Day'),
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
          child: Row(
            children: [
              const Text(
                'Punches',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: AppColors.bg2,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '${_entries.where((e) => !e.removed).length}',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
          alignment: Alignment.topCenter,
          child: Column(
            children: [
              for (var i = 0; i < _entries.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _PunchRow(
                    entry: _entries[i],
                    stray: !_entries[i].removed &&
                        _figures.stray.any(
                          (m) => m.difference(_entries[i].time).inSeconds.abs() < 1,
                        ),
                    onTap: _editable ? () => _editPunch(i) : null,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _editPunch(int index) async {
    final entry = _entries[index];
    final result = await showModalBottomSheet<_PunchResult>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      showDragHandle: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadii.hero)),
      ),
      builder: (_) => _PunchSheet(entry: entry, date: _date),
    );
    if (result == null) return;
    final list = [..._entries];
    if (result.remove) {
      if (entry.isNew) {
        list.removeAt(index);
      } else {
        list[index] = entry.copyWith(removed: !entry.removed);
      }
    } else {
      list[index] = entry.copyWith(code: result.code, time: result.time);
    }
    _stage(list);
  }

  void _movePunch(int index, DateTime time) {
    final list = [..._entries];
    list[index] = list[index].copyWith(time: time);
    _stage(list);
  }

  Future<void> _addPunchAt(DateTime time) => _addPunch(at: time);

  Future<void> _addPunch({DateTime? at}) async {
    final result = await showModalBottomSheet<_PunchResult>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      showDragHandle: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadii.hero)),
      ),
      builder: (_) => _PunchSheet(date: _date, at: at),
    );
    if (result == null || result.remove) return;
    _stage([..._entries, PunchEntry(code: result.code, time: result.time)]);
  }

  Widget _bar() {
    final conflict = _figures.conflicts > 0;
    return Container(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.screen,
        AppSpace.x10,
        AppSpace.screen,
        AppSpace.x12,
      ),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(top: BorderSide(color: AppColors.line)),
        boxShadow: [
          BoxShadow(color: Color(0x14000000), blurRadius: 12, offset: Offset(0, -3)),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_multi && _editable) ...[
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: const Text('Apply To All Selected Dates'),
                value: _all,
                onChanged: (v) => setState(() => _all = v),
              ),
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: const Text('Override Existing'),
                subtitle: const Text(
                  'Days With Punches Are Left Alone Unless This Is On',
                ),
                value: _override,
                onChanged: (v) async {
                  _keepDay();
                  setState(() => _override = v);
                  if (!_edits.containsKey(dayKey(_date))) await _open();
                },
              ),
            ],
            if (_editable)
              Row(
                children: [
                  IconButton(
                    tooltip: 'Add Punch',
                    onPressed: _addPunch,
                    icon: const Icon(Icons.add_circle_outline),
                  ),
                  if (_dirty)
                    TextButton(
                      onPressed: () {
                        setState(() => _entries = _day!.punches);
                        _preview();
                      },
                      child: const Text('Reset'),
                    ),
                  const Spacer(),
                  if (_dirty)
                    Text(
                      '${opsOf(_entries).length} Changes',
                      style: const TextStyle(fontSize: 12, color: AppColors.ink3),
                    ),
                ],
              ),
            // The buttons get a row of their own and wrap, so a long label never overflows a narrow screen.
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: AppSpace.x8,
                runSpacing: AppSpace.x8,
                children: _actions(conflict: conflict),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _actions({required bool conflict}) {
    final hint = conflict ? 'Resolve The Conflicting Punches First' : null;
    Widget tip(Widget child) =>
        hint == null ? child : Tooltip(message: hint, child: child);
    switch (_mode) {
      case _Mode.review:
        return [
          AppButton(
            label: 'Reject',
            tone: AppButtonTone.outlinedDanger,
            compact: true,
            expand: false,
            onPressed: _busy ? null : _reject,
          ),
          tip(
            AppButton(
              label: 'Approve',
              compact: true,
            expand: false,
              onPressed: _busy || conflict ? null : _approve,
            ),
          ),
        ];
      case _Mode.update:
        return [
          AppButton(
            label: 'Cancel Request',
            tone: AppButtonTone.outlinedDanger,
            compact: true,
            expand: false,
            onPressed: _busy ? null : _cancel,
          ),
          tip(
            AppButton(
              label: 'Update',
              compact: true,
            expand: false,
              onPressed: _busy || conflict || !_dirty ? null : _update,
            ),
          ),
        ];
      case _Mode.view:
        return [
          AppButton(
            label: 'Close',
            compact: true,
            expand: false,
            onPressed: () => context.pop(),
          ),
        ];
      case _Mode.request:
        final ready = _multi ? _editedDays > 0 : _dirty;
        return [
          tip(
            AppButton(
              label: 'Submit Request',
              compact: true,
            expand: false,
              onPressed: _busy || conflict || !ready ? null : _submit,
            ),
          ),
        ];
    }
  }

  Future<String?> _ask(
    String title,
    String label, {
    bool required = true,
    String initial = '',
  }) async {
    final controller = TextEditingController(text: initial);
    final result = await showDialog<String>(
      context: context,
      builder: (context) => _ReasonDialog(
        title: title,
        label: label,
        controller: controller,
        required: required,
      ),
    );
    controller.dispose();
    return result;
  }

  Future<void> _run(
    Future<void> Function() job,
    String done, {
    String Function()? message,
  }) async {
    setState(() => _busy = true);
    try {
      await job();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message?.call() ?? done)),
      );
      context.pop(true);
    } on ApiFailure catch (failure) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(failure.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submit() async {
    final reason = await _ask(
      'New Attendance Request',
      'Why Do These Punches Need A Fix?',
    );
    if (reason == null) return;
    final api = ref.read(punchFixApiProvider);
    if (_multi) {
      _keepDay();
      var done = 'Requests Were Sent For Approval';
      await _run(() async {
        final sent = await api.submitMany(
          days: _edits,
          span: [for (final d in _span) dayKey(d)],
          reason: reason,
          override: _override,
          employeeId: _employeeId,
        );
        done = sentSummary(sent);
      }, done, message: () => done);
      return;
    }
    await _run(
      () => api.submit(
        day: _date,
        ops: _ops,
        reason: reason,
        employeeId: _employeeId,
      ),
      'Your Request Was Sent For Approval',
    );
  }

  Future<void> _update() async {
    final reason = await _ask(
      'Update Your Request',
      'Why Do These Punches Need A Fix?',
      initial: _fix?.reason ?? '',
    );
    if (reason == null) return;
    await _run(
      () => ref
          .read(punchFixApiProvider)
          .answer(_fix!.id, 'update', reason: reason, ops: _ops),
      'Your Request Was Updated',
    );
  }

  Future<void> _cancel() => _run(
    () => ref.read(punchFixApiProvider).answer(_fix!.id, 'cancel'),
    'The Request Was Cancelled',
  );

  Future<void> _approve() async {
    final note = await _ask(
      'Approve This Request?',
      'Note For The Employee (Optional)',
      required: false,
    );
    if (note == null) return;
    await _run(
      () => ref
          .read(punchFixApiProvider)
          .answer(_fix!.id, 'approve', note: note, ops: _ops),
      'The Request Was Approved',
    );
  }

  Future<void> _reject() async {
    final note = await _ask(
      'Reject This Request',
      'Tell The Employee Why It Is Rejected',
    );
    if (note == null) return;
    await _run(
      () => ref.read(punchFixApiProvider).answer(_fix!.id, 'reject', note: note),
      'The Request Was Rejected',
    );
  }
}

class _DayStrip extends StatelessWidget {
  const _DayStrip({
    required this.days,
    required this.current,
    required this.onPick,
  });

  final List<DateTime> days;
  final DateTime current;
  final ValueChanged<DateTime> onPick;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 64,
      color: AppColors.surface,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.x12),
        children: [
          for (final d in days)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 3,
                vertical: AppSpace.x8,
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: dayKey(d) == dayKey(current) ? null : () => onPick(d),
                child: Container(
                  width: 48,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    color: dayKey(d) == dayKey(current)
                        ? AppColors.brandTint
                        : null,
                    border: Border.all(
                      color: dayKey(d) == dayKey(current)
                          ? AppColors.brandTintBorder
                          : AppColors.line2,
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        DateFormat('EEE').format(d).toUpperCase(),
                        style: const TextStyle(fontSize: 9),
                      ),
                      Text(
                        '${d.day}',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _MultiNote extends StatelessWidget {
  const _MultiNote({required this.edited, required this.total});

  final int edited;
  final int total;

  @override
  Widget build(BuildContext context) => _Notice(
    icon: Icons.date_range_outlined,
    text:
        'Request For Multiple Dates · $total Days · $edited Edited. Switch '
        'Apply To All Selected Dates On To Copy The Punches You Add To The '
        'Days You Leave Alone.',
  );
}

class _ReasonNote extends StatelessWidget {
  const _ReasonNote({required this.fix});

  final FixRequest fix;

  @override
  Widget build(BuildContext context) => _Notice(
    icon: Icons.chat_bubble_outline,
    text:
        '${fix.employee.name}: ${fix.reason}'
        '${fix.reviewNote.isEmpty ? '' : '\nNote: ${fix.reviewNote}'}',
  );
}

class _SealNote extends StatelessWidget {
  const _SealNote({required this.seal});

  final DaySeal seal;

  @override
  Widget build(BuildContext context) {
    const ink = Color(0xFF067647);
    final who = [
      if (seal.by.isNotEmpty) 'By ${seal.by}',
      if (seal.at.isNotEmpty) seal.at,
    ].join(' · ');
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpace.x8),
      padding: const EdgeInsets.all(AppSpace.x12),
      decoration: BoxDecoration(
        color: AppColors.successBg,
        border: Border.all(color: const Color(0xFFABEFC6)),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            seal.locked ? Icons.lock_outline : Icons.verified_outlined,
            size: 20,
            color: ink,
          ),
          const SizedBox(width: AppSpace.x8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  seal.title,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: ink,
                  ),
                ),
                if (who.isNotEmpty)
                  Text(
                    who,
                    style: const TextStyle(fontSize: 11.5, color: ink),
                  ),
                Text(
                  seal.text,
                  style: const TextStyle(fontSize: 12, color: ink),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: AppSpace.x8),
    padding: const EdgeInsets.all(AppSpace.x12),
    decoration: BoxDecoration(
      color: AppColors.warningBg,
      border: Border.all(color: AppColors.warningBorder),
      borderRadius: BorderRadius.circular(14),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: AppColors.warningInk),
        const SizedBox(width: AppSpace.x8),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(fontSize: 12.5, color: AppColors.warningInk),
          ),
        ),
      ],
    ),
  );
}

class _Chips extends StatelessWidget {
  const _Chips({required this.figures});

  final FixFigures figures;

  @override
  Widget build(BuildContext context) {
    final conflict = figures.conflicts > 0;
    Widget tile(String label, String value, {Color? color, bool alert = false}) {
      return Expanded(
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          decoration: BoxDecoration(
            color: alert ? AppColors.dangerBg : AppColors.surface,
            border: Border.all(
              color: alert ? AppColors.dangerBorder : AppColors.line,
            ),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            children: [
              Text(
                label,
                maxLines: 1,
                style: const TextStyle(fontSize: 10.5, color: AppColors.ink3),
              ),
              const SizedBox(height: 3),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 180),
                child: FittedBox(
                  key: ValueKey(value),
                  fit: BoxFit.scaleDown,
                  child: Text(
                    value,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: color ?? AppColors.ink,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    const gap = SizedBox(width: AppSpace.x6);
    return Row(
      children: [
        tile('Worked', figures.worked, color: AppColors.success),
        gap,
        tile('Break', figures.breakTime),
        gap,
        figures.showsOvertime
            ? tile('Overtime', figures.overtime, color: AppColors.success)
            : tile('Pending', figures.pending),
        gap,
        tile('Pairs', '${figures.pairs}'),
        gap,
        tile(
          'Day',
          figures.status,
          color: conflict ? AppColors.danger : null,
          alert: conflict,
        ),
      ],
    );
  }
}

/// The day as a bar: the shift behind, the worked spans in green and a check
/// in left open as a marker. Drawn from what the server adds up.
class _PunchRow extends StatelessWidget {
  const _PunchRow({required this.entry, required this.stray, this.onTap});

  final PunchEntry entry;
  final bool stray;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final inn = entry.code == checkIn;
    final tone = entry.removed
        ? AppColors.danger
        : stray
            ? const Color(0xFFE5483B)
            : (inn ? const Color(0xFF1E9A57) : const Color(0xFFF5A524));
    final where = [
      if (entry.device.isNotEmpty) entry.device,
      if (entry.source.isNotEmpty) entry.source,
    ].join(' · ');
    final sub = entry.isNew
        ? 'Added By You'
        : entry.changed
            ? 'Was ${DateFormat('HH:mm:ss').format(entry.originalTime!)}'
            : where;
    final (chip, chipFg, chipBg) = entry.removed
        ? ('Removed', AppColors.danger, AppColors.dangerBg)
        : stray
            ? ('Conflict', AppColors.danger, AppColors.dangerBg)
            : entry.isNew
                ? ('New', AppColors.brandTintInk, AppColors.brandTint)
                : entry.changed
                    ? ('Changed', AppColors.infoInk, AppColors.infoBg)
                    : ('', Colors.transparent, Colors.transparent);
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: stray ? AppColors.dangerBorder : AppColors.line,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: tone.withValues(alpha: .13),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  inn ? Icons.login_rounded : Icons.logout_rounded,
                  size: 19,
                  color: tone,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      children: [
                        Text(
                          DateFormat('HH:mm:ss').format(entry.time),
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color: entry.removed ? AppColors.ink4 : AppColors.ink,
                            decoration:
                                entry.removed ? TextDecoration.lineThrough : null,
                          ),
                        ),
                        Text(
                          inn ? 'Check In' : 'Check Out',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: tone,
                          ),
                        ),
                      ],
                    ),
                    if (sub.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          sub,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.ink3,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (chip.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                  decoration: BoxDecoration(
                    color: chipBg,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    chip,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: chipFg,
                    ),
                  ),
                ),
              if (onTap != null)
                const Padding(
                  padding: EdgeInsets.only(left: 4),
                  child: Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: AppColors.ink4,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PunchResult {
  const _PunchResult({required this.code, required this.time, this.remove = false});

  final int code;
  final DateTime time;
  final bool remove;
}

class _PunchSheet extends StatefulWidget {
  const _PunchSheet({this.entry, required this.date, this.at});

  final PunchEntry? entry;
  final DateTime date;
  final DateTime? at;

  @override
  State<_PunchSheet> createState() => _PunchSheetState();
}

class _PunchSheetState extends State<_PunchSheet> {
  late int _code = widget.entry?.code ?? checkIn;
  late TimeOfDay _time = widget.entry == null
      ? (widget.at == null
            ? const TimeOfDay(hour: 9, minute: 0)
            : TimeOfDay.fromDateTime(widget.at!))
      : TimeOfDay.fromDateTime(widget.entry!.time);

  DateTime get _when {
    final seconds = widget.entry?.time.second ?? 0;
    return DateTime(
      widget.date.year,
      widget.date.month,
      widget.date.day,
      _time.hour,
      _time.minute,
      seconds,
    );
  }

  Widget _kind(int code, String label, IconData icon, Color tone, Color tint) {
    final on = _code == code;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _code = code),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(vertical: 9),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: on ? tint : AppColors.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: on ? tone : AppColors.line),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(color: tone, shape: BoxShape.circle),
              ),
              const SizedBox(width: 7),
              Text(
                label,
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppSpace.x20,
        AppSpace.x4,
        AppSpace.x20,
        MediaQuery.of(context).viewInsets.bottom + AppSpace.x20,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: const BoxDecoration(
                  color: AppColors.brandTint,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  entry == null ? Icons.add_rounded : Icons.edit_rounded,
                  size: 20,
                  color: AppColors.brandStrong,
                ),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry == null ? 'Add Punch' : 'Edit Punch',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Text(
                    DateFormat('EEEE, d MMM yyyy').format(widget.date),
                    style: const TextStyle(fontSize: 12.5, color: AppColors.ink3),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: AppSpace.x20),
          Row(
            children: [
              _kind(checkIn, 'Check In', Icons.login_rounded,
                  const Color(0xFF1E9A57), AppColors.successBg),
              const SizedBox(width: 6),
              _kind(checkOut, 'Check Out', Icons.logout_rounded,
                  const Color(0xFFF5A524), AppColors.warningBg),
            ],
          ),
          const SizedBox(height: AppSpace.x12),
          _TimeWheels(
            time: _time,
            onChanged: (t) => setState(() => _time = t),
          ),
          const SizedBox(height: AppSpace.x20),
          Row(
            children: [
              if (entry != null) ...[
                AppButton(
                  label: entry.removed
                      ? 'Keep'
                      : (entry.isNew ? 'Discard' : 'Remove'),
                  tone: AppButtonTone.outlinedDanger,
                  expand: false,
                  onPressed: () => Navigator.pop(
                    context,
                    _PunchResult(code: _code, time: _when, remove: true),
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: AppButton(
                  label: entry == null ? 'Add Punch' : 'Save',
                  onPressed: () => Navigator.pop(
                    context,
                    _PunchResult(code: _code, time: _when),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DayPill extends StatelessWidget {
  const _DayPill({
    required this.day,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final DateTime day;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected
        ? Colors.white
        : enabled
            ? AppColors.ink
            : AppColors.line3;
    return GestureDetector(
      onTap: enabled && !selected ? onTap : null,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: selected ? AppColors.brandStrong : AppColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? AppColors.brandStrong : AppColors.line,
          ),
        ),
        child: Column(
          children: [
            Text(
              DateFormat('E').format(day).toUpperCase(),
              style: TextStyle(
                fontSize: 9.5,
                letterSpacing: .6,
                color: selected ? Colors.white70 : AppColors.ink4,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              '${day.day}',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );
  }
}


/// The time as two large blocks, hour and minute, each with a step above and
/// below, that also move by dragging up or down, and quick nudges underneath.
class _TimeWheels extends StatefulWidget {
  const _TimeWheels({required this.time, required this.onChanged});

  final TimeOfDay time;
  final ValueChanged<TimeOfDay> onChanged;

  @override
  State<_TimeWheels> createState() => _TimeWheelsState();
}

class _TimeWheelsState extends State<_TimeWheels> {
  late int _minutes = widget.time.hour * 60 + widget.time.minute;
  Timer? _repeat;
  double _drag = 0;

  @override
  void dispose() {
    _repeat?.cancel();
    super.dispose();
  }

  void _nudge(int by) {
    HapticFeedback.selectionClick();
    setState(() => _minutes = (_minutes + by) % 1440 < 0 ? (_minutes + by) % 1440 + 1440 : (_minutes + by) % 1440);
    widget.onChanged(TimeOfDay(hour: _minutes ~/ 60, minute: _minutes % 60));
  }

  void _hold(int by) {
    _nudge(by);
    _repeat?.cancel();
    _repeat = Timer.periodic(const Duration(milliseconds: 110), (_) => _nudge(by));
  }

  void _release() => _repeat?.cancel();

  Widget _step(IconData icon, int by) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _nudge(by),
      onLongPressStart: (_) => _hold(by),
      onLongPressEnd: (_) => _release(),
      onLongPressCancel: _release,
      child: Container(
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          color: AppColors.surface,
          shape: BoxShape.circle,
          border: Border.all(color: AppColors.line),
        ),
        child: Icon(icon, size: 18, color: AppColors.ink2),
      ),
    );
  }

  Widget _field(int value, int unit) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _step(Icons.remove_rounded, -unit),
        GestureDetector(
          onVerticalDragUpdate: (d) {
            _drag -= d.delta.dy;
            final every = unit == 60 ? 22.0 : 9.0;
            while (_drag.abs() >= every) {
              _nudge(_drag > 0 ? unit : -unit);
              _drag += _drag > 0 ? -every : every;
            }
          },
          onVerticalDragEnd: (_) => _drag = 0,
          child: SizedBox(
            width: 40,
            child: Text(
              value.toString().padLeft(2, '0'),
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
        _step(Icons.add_rounded, unit),
      ],
    );
  }

  Widget _chip(String label, VoidCallback onTap) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 7),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.line),
          ),
          child: Text(
            label,
            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(
        color: AppColors.bg2,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Row(
            children: [
              const Icon(Icons.schedule_rounded, size: 20, color: AppColors.ink3),
              const SizedBox(width: 8),
              const Text(
                'Time',
                style: TextStyle(fontSize: 13, color: AppColors.ink3),
              ),
              const Spacer(),
              _field(_minutes ~/ 60, 60),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 2),
                child: Text(
                  ':',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: AppColors.brandStrong,
                  ),
                ),
              ),
              _field(_minutes % 60, 1),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              _chip('−15', () => _nudge(-15)),
              const SizedBox(width: 6),
              _chip('−5', () => _nudge(-5)),
              const SizedBox(width: 6),
              _chip('Now', () {
                final n = TimeOfDay.now();
                _nudge(n.hour * 60 + n.minute - _minutes);
              }),
              const SizedBox(width: 6),
              _chip('+5', () => _nudge(5)),
              const SizedBox(width: 6),
              _chip('+15', () => _nudge(15)),
            ],
          ),
        ],
      ),
    );
  }
}

/// The brand look for the system date pickers, which otherwise show the
/// Material pink.
Widget pickerTheme(BuildContext context, Widget? child) {
  final base = Theme.of(context);
  return Theme(
    data: base.copyWith(
      colorScheme: base.colorScheme.copyWith(
        primary: AppColors.brandStrong,
        onPrimary: Colors.white,
        surface: AppColors.surface,
        onSurface: AppColors.ink,
        surfaceTint: Colors.transparent,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: AppColors.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
      datePickerTheme: DatePickerThemeData(
        backgroundColor: AppColors.surface,
        surfaceTintColor: Colors.transparent,
        headerBackgroundColor: AppColors.brandStrong,
        headerForegroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: AppColors.brandStrong),
      ),
    ),
    child: child!,
  );
}

/// The reason box: a rounded card with an inset field, a counter and two buttons.
class _ReasonDialog extends StatefulWidget {
  const _ReasonDialog({
    required this.title,
    required this.label,
    required this.controller,
    required this.required,
  });

  final String title;
  final String label;
  final TextEditingController controller;
  final bool required;

  @override
  State<_ReasonDialog> createState() => _ReasonDialogState();
}

class _ReasonDialogState extends State<_ReasonDialog> {
  static const _limit = 300;
  bool _missing = false;

  void _send() {
    final text = widget.controller.text.trim();
    if (widget.required && text.isEmpty) {
      setState(() => _missing = true);
      return;
    }
    Navigator.pop(context, text);
  }

  OutlineInputBorder _border(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadii.field),
        borderSide: BorderSide(color: color, width: width),
      );

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AppColors.surface,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(
        horizontal: AppSpace.x20,
        vertical: AppSpace.x28,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.card),
      ),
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
                Container(
                  width: 40,
                  height: 40,
                  decoration: const BoxDecoration(
                    color: AppColors.brandTint,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.edit_note_rounded,
                    color: AppColors.brandStrong,
                    size: 22,
                  ),
                ),
                const SizedBox(width: AppSpace.x12),
                Expanded(
                  child: Text(
                    widget.title,
                    style: AppText.cardTitle.copyWith(fontSize: 17),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpace.x16),
            Text(
              widget.label,
              style: AppText.meta.copyWith(
                color: _missing ? AppColors.danger : AppColors.ink3,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: AppSpace.x8),
            TextField(
              controller: widget.controller,
              autofocus: true,
              minLines: 3,
              maxLines: 5,
              maxLength: _limit,
              textCapitalization: TextCapitalization.sentences,
              style: AppText.body,
              onChanged: (_) {
                if (_missing) setState(() => _missing = false);
              },
              decoration: InputDecoration(
                hintText: 'Write A Short Reason',
                hintStyle: AppText.body.copyWith(color: AppColors.ink4),
                filled: true,
                fillColor: AppColors.bg2,
                contentPadding: const EdgeInsets.all(AppSpace.x14),
                border: _border(AppColors.cardBorder),
                enabledBorder: _border(AppColors.cardBorder),
                focusedBorder: _border(AppColors.brandStrong, 1.5),
                errorText: _missing ? 'A Reason Is Required' : null,
                errorBorder: _border(AppColors.dangerBorder),
                counterStyle: AppText.meta.copyWith(color: AppColors.ink4),
              ),
            ),
            const SizedBox(height: AppSpace.x8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                AppButton(
                  label: 'Cancel',
                  tone: AppButtonTone.quiet,
                  compact: true,
                  expand: false,
                  onPressed: () => Navigator.pop(context),
                ),
                const SizedBox(width: AppSpace.x8),
                AppButton(
                  label: 'Send',
                  compact: true,
                  expand: false,
                  onPressed: _send,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
