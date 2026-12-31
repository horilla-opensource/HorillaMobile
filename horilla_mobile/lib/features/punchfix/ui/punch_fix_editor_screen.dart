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
import '../../attendance/ui/monthly_summary_screen.dart' show ChipLook;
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
  // what each day of the range holds on the server, for the colour under the date chips
  Map<String, String> _states = const {};
  // the days this request changes, by date: the day the others copy from, and whether it reaches its minimum hours
  Map<String, ({bool ref, bool met})> _marks = const {};
  final Map<String, FixDay> _dayCache = {};
  Timer? _marksTimer;
  int _marksRun = 0;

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
      _loadStates();
    }
    _open();
  }

  Future<void> _loadStates() async {
    try {
      final found = await ref
          .read(punchFixApiProvider)
          .days(_span.first, _span.last, employeeId: _employeeId);
      if (mounted) setState(() => _states = found);
    } on ApiFailure {
      // an older server has no colours to give; the chips stay plain
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _marksTimer?.cancel();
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
        _scheduleMarks();
      } on ApiFailure {
        // The figures stay as they were; sending is checked by the server.
      }
    });
  }

  void _scheduleMarks() {
    if (!_multi) return;
    _marksTimer?.cancel();
    _marksTimer = Timer(const Duration(milliseconds: 400), _refreshMarks);
  }

  /// Works out which days the request changes (edited ones, and the ones that take the copy) and whether each reaches its minimum hours.
  Future<void> _refreshMarks() async {
    final run = ++_marksRun;
    final edits = {..._edits};
    final current = _currentEdit();
    if (current != null) {
      edits[dayKey(_date)] = current;
    } else {
      edits.remove(dayKey(_date));
    }
    String? source;
    for (final e in edits.entries) {
      if (e.value.all &&
          e.value.handed.isNotEmpty &&
          (source == null || e.value.at > edits[source]!.at)) {
        source = e.key;
      }
    }
    final api = ref.read(punchFixApiProvider);
    final marks = <String, ({bool ref, bool met})>{};
    for (final d in _span) {
      final key = dayKey(d);
      if (edits.containsKey(key)) {
        marks[key] = (
          ref: key == source,
          met: key == dayKey(_date) ? _figures.met : edits[key]!.met,
        );
        continue;
      }
      if (source == null) continue;
      try {
        final day = _dayCache[key] ??= await api.day(d, employeeId: _employeeId);
        final copy = copiedOps(
          edits: edits,
          day: d,
          own: day.punches,
          override: _override,
        );
        if (copy.isEmpty) continue;
        final figures = await api.preview(d, copy, employeeId: _employeeId);
        marks[key] = (ref: false, met: figures.met);
      } on ApiFailure {
        // the day stays as the server shows it
      }
      if (!mounted || run != _marksRun) return;
    }
    if (mounted && run == _marksRun) setState(() => _marks = marks);
  }

  void _stage(List<PunchEntry> entries) {
    entries.sort((a, b) => a.time.compareTo(b.time));
    setState(() => _entries = entries);
    _preview();
  }

  /// Gets the figures of the edits at once when a preview is still waiting, so a conflict is never missed.
  Future<void> _settle() async {
    if (_debounce?.isActive != true) return;
    _debounce!.cancel();
    try {
      final figures = await ref
          .read(punchFixApiProvider)
          .preview(_date, _ops, employeeId: _employeeId);
      if (mounted) setState(() => _figures = figures);
    } on ApiFailure {
      // sending is checked by the server
    }
  }

  /// What this day holds as an edit of its own, or null when it is as it was (or only holds the copy of another day).
  DayEdit? _currentEdit() {
    final ops = opsOf(_entries);
    final auto = opsOf(_auto);
    final same = _auto.isNotEmpty && ops.toString() == auto.toString();
    if (ops.isEmpty || same) return null;
    return DayEdit(
      ops: ops,
      all: _all,
      at: DateTime.now().millisecondsSinceEpoch,
      // what the day ends with is what the other days take, so a moved or removed punch is copied too
      result: [
        for (final e in _entries)
          if (!e.removed) {'code': e.code, 'time': stamp(e.time)},
      ],
      conflicts: _figures.conflicts,
      met: _figures.met,
    );
  }

  /// Keeps what this day holds for the days that follow.
  void _keepDay() {
    if (!_multi) return;
    final edit = _currentEdit();
    if (edit == null) {
      _edits.remove(dayKey(_date));
    } else {
      _edits[dayKey(_date)] = edit;
    }
  }

  Future<void> _goTo(DateTime date) async {
    await _settle();
    _keepDay();
    _date = date;
    await _open();
  }

  /// The days of a multi-date request that still hold conflicting punches.
  Set<String> get _clashDays => {
    for (final e in _edits.entries)
      if (e.key != dayKey(_date) && e.value.conflicts > 0) e.key,
    if (_multi && opsOf(_entries).isNotEmpty && _figures.conflicts > 0)
      dayKey(_date),
  };

  bool get _onLastDay => !_multi || dayKey(_date) == dayKey(_span.last);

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
              _ => 'Activity Editor',
            },
            subtitle: who.isEmpty
                ? null
                : '$who · ${DateFormat('d MMM yyyy').format(_date)}',
            onBack: () => context.pop(),
            // adding a punch and undoing the changes live up here, so the bottom bar is only for what the changes lead to
            trailing: _editable && !_loading && _error == null
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_dirty)
                        IconButton(
                          tooltip: 'Reset Changes',
                          onPressed: () {
                            setState(() => _entries = _day!.punches);
                            _preview();
                          },
                          icon: const Icon(
                            Icons.undo_rounded,
                            color: AppColors.ink,
                          ),
                        ),
                      IconButton(
                        tooltip: 'Add Punch',
                        onPressed: _addPunch,
                        icon: const Icon(
                          Icons.add_circle_outline,
                          color: AppColors.ink,
                        ),
                      ),
                    ],
                  )
                : null,
          ),
          if (_multi)
            _DayStrip(
              days: _span,
              current: _date,
              onPick: _goTo,
              states: _states,
              marks: _marks,
              clash: _clashDays,
            ),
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
          original: _ops.isNotEmpty ? _day?.punches : null,
          originalFigures: _day?.figures,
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
    final actions = _actions(conflict: conflict);
    // a new request shows no bar until something is changed
    if (actions.isEmpty) {
      return const SizedBox.shrink();
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.screen,
        AppSpace.x6,
        AppSpace.screen,
        AppSpace.x8,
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
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // The two options stack on the left and the buttons sit beside them, so the bar stays short.
            if (_multi && _editable)
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _MiniSwitch(
                      label: 'Apply To All Dates',
                      value: _all,
                      onChanged: (v) {
                        setState(() => _all = v);
                        _scheduleMarks();
                      },
                    ),
                    _MiniSwitch(
                      label: 'Override Existing',
                      hint: 'Days With Punches Are Left Alone Unless This Is On',
                      value: _override,
                      onChanged: (v) async {
                        await _settle();
                        _keepDay();
                        setState(() => _override = v);
                        if (!_edits.containsKey(dayKey(_date))) await _open();
                        _scheduleMarks();
                      },
                    ),
                  ],
                ),
              )
            else
              const Spacer(),
            const SizedBox(width: AppSpace.x8),
            // beside the switches the buttons keep to the right edge; alone they take the row
            if (_multi && _editable)
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: AppSpace.x8,
                children: actions,
              )
            else
              Flexible(
                child: Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: AppSpace.x8,
                  runSpacing: AppSpace.x8,
                  children: actions,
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
        if (_multi) {
          // the days are walked through with Next, and the request is sent from the last one
          if (!_onLastDay) {
            return [
              AppButton(
                label: 'Next',
                compact: true,
                expand: false,
                onPressed: _busy
                    ? null
                    : () => _goTo(
                        DateTime(_date.year, _date.month, _date.day + 1),
                      ),
              ),
            ];
          }
          final clash = _clashDays.isNotEmpty;
          final send = AppButton(
            label: 'Submit Request',
            compact: true,
            expand: false,
            onPressed: _busy || clash || _editedDays == 0 ? null : _submit,
          );
          return [
            clash
                ? Tooltip(
                    message: 'Resolve The Conflicting Punches First',
                    child: send,
                  )
                : send,
          ];
        }
        if (!_dirty) return const [];  // a request is offered only once something has been changed
        return [
          tip(
            AppButton(
              label: 'Submit Request',
              compact: true,
              expand: false,
              onPressed: _busy || conflict ? null : _submit,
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
  }) => askReason(
    context,
    title: title,
    label: label,
    required: required,
    initial: initial,
  );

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
      await _settle();
      _keepDay();
      if (!mounted) return;
      if (_clashDays.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Resolve The Conflicting Punches First'),
          ),
        );
        return;
      }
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

/// A switch and its label on one short line, for the slim bar under the editor.
class _MiniSwitch extends StatelessWidget {
  const _MiniSwitch({
    required this.label,
    required this.value,
    required this.onChanged,
    this.hint,
  });

  final String label;
  final String? hint;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final row = InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => onChanged(!value),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 40,
            height: 24,
            child: FittedBox(
              child: Switch(
                value: value,
                onChanged: onChanged,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                label,
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ),
    );
    return hint == null ? row : Tooltip(message: hint!, child: row);
  }
}

class _DayStrip extends StatelessWidget {
  const _DayStrip({
    required this.days,
    required this.current,
    required this.onPick,
    this.states = const {},
    this.marks = const {},
    this.clash = const {},
  });

  final List<DateTime> days;
  final DateTime current;
  final ValueChanged<DateTime> onPick;

  /// What each day holds on the server, by date; the colour of the bar under the date.
  final Map<String, String> states;

  /// The days the request changes: yellow, blue for the day the others copy from, green once the minimum hours are met.
  final Map<String, ({bool ref, bool met})> marks;

  /// Days whose edits still conflict; they show red.
  final Set<String> clash;

  // the colours of the web editor's day chips
  static const _colors = {
    'validated': Color(0xFF12B76A),
    'clean': Color(0xFFFDB022),
    'open': Color(0xFF2E90FA),
    'conflict': Color(0xFFF04438),
    'punches': Color(0xFF7A5AF8),
    // what this request does to a day
    'changed': Color(0xFFFACC15),
    'ref': Color(0xFF3B82F6),
    'met': Color(0xFF12B76A),
  };
  static const _names = {
    'validated': 'Validated',
    'clean': 'Waiting To Be Validated',
    'open': 'Open',
    'conflict': 'Conflict',
    'punches': 'Punches Without Attendance',
    'changed': 'Changed By This Request',
    'ref': 'The Day The Others Copy',
    'met': 'Changed, Meets The Minimum Hours',
  };

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 64,
      color: AppColors.surface,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.x12),
        children: [
          for (final d in days) _chip(d),
        ],
      ),
    );
  }

  Widget _chip(DateTime d) {
    final key = dayKey(d);
    final here = key == dayKey(current);
    final mark = marks[key];
    final state = clash.contains(key)
        ? 'conflict'
        : mark == null
        ? states[key]
        : mark.met
        ? 'met'
        : mark.ref
        ? 'ref'
        : 'changed';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: AppSpace.x8),
      child: Tooltip(
        message: _names[state] ?? 'Nothing Recorded',
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: here ? null : () => onPick(d),
          child: Container(
            width: 48,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              color: here ? AppColors.brandTint : null,
              border: Border.all(
                color: here ? AppColors.brandTintBorder : AppColors.line2,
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
                const SizedBox(height: 2),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  width: 26,
                  height: 4,
                  decoration: BoxDecoration(
                    color: _colors[state] ?? AppColors.line,
                    borderRadius: BorderRadius.circular(2),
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

class _MultiNote extends StatelessWidget {
  const _MultiNote({required this.edited, required this.total});

  final int edited;
  final int total;

  @override
  Widget build(BuildContext context) => _Notice(
    icon: Icons.date_range_outlined,
    text:
        'Request For Multiple Dates · $total Days · $edited Edited. Apply To '
        'All Dates Copies The Punches Of The Day You Edit To The Days Without '
        'Punches, Override Existing Replaces The Punches Of The Others Too.',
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

/// A day's code on its coloured square, as the day-wise summary draws it.
class _CellMark extends StatelessWidget {
  const _CellMark({required this.code});

  final String code;

  @override
  Widget build(BuildContext context) {
    final look = ChipLook.of(switch (code) {
      'P' => 'present',
      'HD' => 'half_present',
      'SH' => 'short',
      _ => 'absent',
    }, code);
    return Container(
      constraints: const BoxConstraints(minWidth: 30),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      alignment: Alignment.center,
      decoration: look.decoration(8),
      child: Text(
        code,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w800,
          color: look.fg,
        ),
      ),
    );
  }
}

/// Drops the seconds from an HH:MM:SS figure.
String _hm(String v) {
  final m = RegExp(r'^(\d+:\d{2}):\d{2}$').firstMatch(v);
  return m == null ? v : m.group(1)!;
}

class _Chips extends StatelessWidget {
  const _Chips({required this.figures});

  final FixFigures figures;

  @override
  Widget build(BuildContext context) {
    final conflict = figures.conflicts > 0;
    Widget tile(
      String label,
      String value, {
      Color? color,
      bool alert = false,
      Widget? mark,
    }) {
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
                  child: mark ?? Text(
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
        tile('Worked', _hm(figures.worked), color: AppColors.success),
        gap,
        tile('Break', _hm(figures.breakTime)),
        gap,
        figures.showsOvertime
            ? tile('Overtime', _hm(figures.overtime), color: AppColors.success)
            : tile('Pending', _hm(figures.pending)),
        gap,
        tile('Pairs', '${figures.pairs}'),
        gap,
        tile(
          'Day',
          // a conflict is told as it is; otherwise the day shows as its cell does in the day-wise summary
          conflict || figures.cell.isEmpty ? figures.status : figures.cell,
          color: conflict ? AppColors.danger : null,
          alert: conflict,
          mark: conflict || figures.cell.isEmpty
              ? null
              : _CellMark(code: figures.cell),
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
/// Asks for a short text in the app's own dialog: a reason for a request, or a note when one is rejected.
/// Returns the trimmed text, or null when it is cancelled.
Future<String?> askReason(
  BuildContext context, {
  required String title,
  required String label,
  bool required = true,
  String initial = '',
  String confirm = 'Send',
  String hint = 'Write A Short Reason',
  String missing = 'A Reason Is Required',
  IconData icon = Icons.edit_note_rounded,
}) async {
  final controller = TextEditingController(text: initial);
  final result = await showDialog<String>(
    context: context,
    builder: (context) => _ReasonDialog(
      title: title,
      label: label,
      controller: controller,
      required: required,
      confirm: confirm,
      hint: hint,
      missing: missing,
      icon: icon,
    ),
  );
  controller.dispose();
  return result;
}

class _ReasonDialog extends StatefulWidget {
  const _ReasonDialog({
    required this.title,
    required this.label,
    required this.controller,
    required this.required,
    this.confirm = 'Send',
    this.hint = 'Write A Short Reason',
    this.missing = 'A Reason Is Required',
    this.icon = Icons.edit_note_rounded,
  });

  final String title;
  final String label;
  final TextEditingController controller;
  final bool required;
  final String confirm;
  final String hint;
  final String missing;
  final IconData icon;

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
                  child: Icon(
                    widget.icon,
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
                hintText: widget.hint,
                hintStyle: AppText.body.copyWith(color: AppColors.ink4),
                filled: true,
                fillColor: AppColors.bg2,
                contentPadding: const EdgeInsets.all(AppSpace.x14),
                border: _border(AppColors.cardBorder),
                enabledBorder: _border(AppColors.cardBorder),
                focusedBorder: _border(AppColors.brandStrong, 1.5),
                errorText: _missing ? widget.missing : null,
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
                  label: widget.confirm,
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
