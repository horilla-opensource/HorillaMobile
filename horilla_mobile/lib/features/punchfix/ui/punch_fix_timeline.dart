import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/tokens.dart';
import '../../../shared/widgets/app_card.dart';
import '../data/punch_fix_models.dart';

/// The day as a canvas: tap empty space to add a punch, tap a punch to edit
/// it, drag a punch to move it, pinch (or Ctrl + wheel) to zoom.
class PunchFixTimeline extends StatefulWidget {
  const PunchFixTimeline({
    super.key,
    required this.figures,
    required this.date,
    required this.entries,
    required this.editable,
    required this.onAdd,
    required this.onEdit,
    required this.onMove,
    this.original,
    this.originalFigures,
  });

  final FixFigures figures;
  final DateTime date;
  final List<PunchEntry> entries;
  final bool editable;
  final ValueChanged<DateTime> onAdd;
  final ValueChanged<int> onEdit;
  final void Function(int index, DateTime time) onMove;

  /// The day's punches as they were before the changes; when set, the card offers to show them while a button is held.
  final List<PunchEntry>? original;

  /// What the day added up to before the changes, shown with [original].
  final FixFigures? originalFigures;

  @override
  State<PunchFixTimeline> createState() => _PunchFixTimelineState();
}

const _kGreen = Color(0xFF34B36B);
const _kGreenDeep = Color(0xFF1E9A57);
const _kAmber = Color(0xFFF5A524);
const _kRed = Color(0xFFE5483B);
const _kBreak = Color(0xFFFDE9D0);
const _kHeight = 132.0;

class _PunchFixTimelineState extends State<PunchFixTimeline> {
  static const _presets = [1.0, 2.0, 4.0, 8.0];
  static const _grab = 20.0;
  static const _maxZoom = 16.0;

  double _zoom = 1;
  bool _showOriginal = false;
  DateTime? _cursor;
  int? _drag;
  DateTime? _dragTime;
  Offset? _down;
  bool _moved = false;
  double _view = 1;
  final _scroll = ScrollController();

  final _pointers = <int, Offset>{};
  double? _pinchStart, _pinchZoom, _pinchFraction, _pinchFocal;

  double get _width => _view * _zoom;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(PunchFixTimeline old) {
    super.didUpdateWidget(old);
    if (old.date != widget.date) _cursor = null;
  }

  DateTime get _start =>
      DateTime(widget.date.year, widget.date.month, widget.date.day);

  /// Minutes a drag snaps to: coarse when the whole day is in view.
  int get _snap => _zoom < 1.8 ? 15 : (_zoom < 3.5 ? 5 : 1);

  double _xOf(DateTime t) =>
      (t.difference(_start).inSeconds / 86400).clamp(0.0, 1.0) * _width;

  DateTime _timeAt(double x) {
    final raw = ((x / _width).clamp(0.0, 1.0) * 1440).round();
    final minutes = ((raw / _snap).round() * _snap).clamp(0, 1439);
    return _start.add(Duration(minutes: minutes));
  }

  int? _hit(double x) {
    int? best;
    var gap = _grab;
    for (var i = 0; i < widget.entries.length; i++) {
      final e = widget.entries[i];
      if (e.removed) continue;
      final d = (_xOf(e.time) - x).abs();
      if (d <= gap) {
        gap = d;
        best = i;
      }
    }
    return best;
  }

  /// Zooms around a point of the view so what is under the fingers stays put.
  void _zoomTo(double zoom, {required double focalView, required double fraction}) {
    final next = zoom.clamp(1.0, _maxZoom);
    setState(() => _zoom = next);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final target = (fraction * _width - focalView).clamp(
        0.0,
        _scroll.position.maxScrollExtent,
      );
      _scroll.jumpTo(target);
    });
  }

  void _preset(double z) {
    final live = widget.entries.where((e) => !e.removed).toList();
    final focus = live.isNotEmpty
        ? live.first.time
        : _start.add(const Duration(hours: 9));
    final fraction = focus.difference(_start).inSeconds / 86400;
    setState(() => _zoom = z.clamp(1.0, _maxZoom));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(
        (fraction * _width - _view / 2).clamp(
          0.0,
          _scroll.position.maxScrollExtent,
        ),
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    });
  }

  void _onDown(PointerDownEvent e) {
    _pointers[e.pointer] = e.localPosition;
    if (_pointers.length == 2) {
      // A second finger turns the gesture into a pinch.
      final pts = _pointers.values.toList();
      _pinchStart = (pts[0] - pts[1]).distance;
      _pinchZoom = _zoom;
      final mid = (pts[0] + pts[1]) / 2;
      _pinchFraction = mid.dx / _width;
      _pinchFocal = mid.dx - (_scroll.hasClients ? _scroll.offset : 0);
      setState(() {
        _drag = null;
        _dragTime = null;
        _moved = true;
      });
      return;
    }
    _down = e.position;
    _moved = false;
    _drag = null;
    if (!widget.editable) return;
    final hit = _hit(e.localPosition.dx);
    if (hit != null) {
      setState(() {
        _drag = hit;
        _dragTime = widget.entries[hit].time;
      });
    } else if (_cursor != null && (_xOf(_cursor!) - e.localPosition.dx).abs() <= _grab) {
      setState(() {
        _drag = -1;
        _dragTime = _cursor;
      });
    }
  }

  void _onMove(PointerMoveEvent e) {
    _pointers[e.pointer] = e.localPosition;
    if (_pointers.length >= 2 && _pinchStart != null && _pinchStart! > 0) {
      final pts = _pointers.values.toList();
      final scale = (pts[0] - pts[1]).distance / _pinchStart!;
      _zoomTo(
        _pinchZoom! * scale,
        focalView: _pinchFocal!,
        fraction: _pinchFraction!,
      );
      return;
    }
    if (_down != null && (e.position - _down!).distance > 6) _moved = true;
    if (_drag != null && _moved) {
      final next = _timeAt(e.localPosition.dx);
      if (next != _dragTime) {
        HapticFeedback.selectionClick();
        setState(() => _dragTime = next);
      }
    }
  }

  void _onUp(PointerUpEvent e) {
    final wasPinch = _pointers.length >= 2;
    _pointers.remove(e.pointer);
    if (wasPinch) {
      if (_pointers.length < 2) _pinchStart = null;
      return;
    }
    final drag = _drag, time = _dragTime;
    setState(() {
      _drag = null;
      _dragTime = null;
    });
    if (!widget.editable) return;
    if (drag == -1) {
      // The key frame: drag it along the day, tap its plus to add there.
      if (_moved && time != null) {
        setState(() => _cursor = time);
      } else if (_cursor != null) {
        widget.onAdd(_cursor!);
      }
    } else if (drag != null) {
      if (_moved && time != null) {
        widget.onMove(drag, time);
      } else {
        widget.onEdit(drag);
      }
    } else if (!_moved) {
      setState(() => _cursor = _timeAt(e.localPosition.dx));
    }
  }

  void _onCancel(PointerCancelEvent e) {
    _pointers.remove(e.pointer);
    _pinchStart = null;
    setState(() {
      _drag = null;
      _dragTime = null;
    });
  }

  void _onSignal(PointerSignalEvent e) {
    final x = e.localPosition.dx;
    final offset = _scroll.hasClients ? _scroll.offset : 0.0;
    if (e is PointerScaleEvent) {
      // The browser turns a trackpad pinch and Ctrl + wheel into these.
      GestureBinding.instance.pointerSignalResolver.register(e, (_) {
        _zoomTo(_zoom * e.scale, focalView: x - offset, fraction: x / _width);
      });
    } else if (e is PointerScrollEvent && e.scrollDelta.dx.abs() > 0 ||
        e is PointerScrollEvent && HardwareKeyboard.instance.isShiftPressed) {
      // A sideways wheel or trackpad swipe pans the day; the page keeps the
      // vertical wheel.
      final ev = e;
      final delta = ev.scrollDelta.dx.abs() > 0 ? ev.scrollDelta.dx : ev.scrollDelta.dy;
      GestureBinding.instance.pointerSignalResolver.register(e, (_) {
        if (!_scroll.hasClients) return;
        _scroll.jumpTo(
          (_scroll.offset + delta).clamp(0.0, _scroll.position.maxScrollExtent),
        );
      });
    }
  }

  void _onPanZoomStart(PointerPanZoomStartEvent e) {
    _pinchZoom = _zoom;
    final x = e.localPosition.dx;
    _pinchFraction = x / _width;
    _pinchFocal = x - (_scroll.hasClients ? _scroll.offset : 0);
  }

  void _onPanZoomUpdate(PointerPanZoomUpdateEvent e) {
    if (_pinchZoom == null) return;
    _zoomTo(
      _pinchZoom! * e.scale,
      focalView: _pinchFocal!,
      fraction: _pinchFraction!,
    );
  }

  void _onPanZoomEnd(PointerPanZoomEndEvent e) => _pinchZoom = null;

  static String _length(String? a, String? b) {
    if (a == null || b == null) return '';
    int m(String hm) {
      final p = hm.split(':');
      return int.parse(p[0]) * 60 + int.parse(p[1]);
    }

    var d = m(b) - m(a);
    if (d <= 0) d += 1440;
    return '${d ~/ 60}h ${d % 60}m';
  }

  static String _worked(String hms) {
    final p = hms.split(':');
    if (p.length < 2) return hms;
    return '${int.tryParse(p[0]) ?? 0}h ${int.tryParse(p[1]) ?? 0}m';
  }

  @override
  Widget build(BuildContext context) {
    final f = _showOriginal && widget.originalFigures != null
        ? widget.originalFigures!
        : widget.figures;
    final busy = _drag != null || _pointers.length >= 2;
    return AppCard(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.x12,
        AppSpace.x12,
        AppSpace.x12,
        AppSpace.x12,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: const BoxDecoration(
                  color: AppColors.infoBg,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.schedule_rounded,
                  size: 19,
                  color: AppColors.info,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  f.shift.isEmpty
                      ? 'No Shift'
                      : 'Shift ${f.shiftStart ?? ''} – ${f.shiftEnd ?? ''}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: AppColors.ink,
                  ),
                ),
              ),
              if (_length(f.shiftStart, f.shiftEnd).isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: AppColors.infoBg,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.work_rounded, size: 14, color: AppColors.info),
                      const SizedBox(width: 5),
                      Text(
                        _length(f.shiftStart, f.shiftEnd),
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.infoInk,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, box) {
              _view = box.maxWidth;
              return SingleChildScrollView(
                controller: _scroll,
                scrollDirection: Axis.horizontal,
                physics: busy
                    ? const NeverScrollableScrollPhysics()
                    : const ClampingScrollPhysics(),
                child: IgnorePointer(
                  ignoring: _showOriginal,
                  child: Listener(
                  onPointerDown: _onDown,
                  onPointerMove: _onMove,
                  onPointerUp: _onUp,
                  onPointerCancel: _onCancel,
                  onPointerSignal: _onSignal,
                  onPointerPanZoomStart: _onPanZoomStart,
                  onPointerPanZoomUpdate: _onPanZoomUpdate,
                  onPointerPanZoomEnd: _onPanZoomEnd,
                  child: CustomPaint(
                    size: Size(_width, _kHeight),
                    painter: _Painter(
                      figures: f,
                      date: widget.date,
                      entries: _showOriginal && widget.original != null
                          ? widget.original!
                          : widget.entries,
                      drag: _drag,
                      dragTime: _dragTime,
                      zoom: _zoom,
                      cursor: _cursor,
                    ),
                  ),
                ),
                ),
              );
            },
          ),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, row) => Row(
            children: [
              // the zoom chips give way first on a narrow card; the toggle and the total keep their size
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Container(
                    height: 30,
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(
                      color: AppColors.bg2,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final z in _presets)
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => _preset(z),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 180),
                              height: 26,
                              alignment: Alignment.center,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                              ),
                              decoration: BoxDecoration(
                                color: (_zoom - z).abs() < .25
                                    ? AppColors.surface
                                    : null,
                                borderRadius: BorderRadius.circular(16),
                                boxShadow: (_zoom - z).abs() < .25
                                    ? const [
                                        BoxShadow(
                                          color: Color(0x1A000000),
                                          blurRadius: 4,
                                          offset: Offset(0, 1),
                                        ),
                                      ]
                                    : null,
                              ),
                              child: Text(
                                '${z.toInt()}×',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: (_zoom - z).abs() < .25
                                      ? AppColors.ink
                                      : AppColors.ink3,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                ),
              ),
              const SizedBox(width: AppSpace.x12),
              // the toggle and the total are one block at one size; only a very narrow card scales it
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: row.maxWidth * .62),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.timer_outlined,
                        size: 16,
                        color: AppColors.ink3,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        _worked(f.worked),
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: AppColors.info,
                        ),
                      ),
                      // the toggle closes the row, at the right edge
                      if (widget.original != null) ...[
                        const SizedBox(width: 10),
                        _HoldOriginal(
                          held: _showOriginal,
                          onChanged: (v) => setState(() => _showOriginal = v),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 10),
            child: Divider(height: 1, color: AppColors.line2),
          ),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              children: const [
                _Key(color: _kGreen, label: 'Work Period', shape: BoxShape.rectangle),
                SizedBox(width: 14),
                _Key(color: _kBreak, label: 'Break', shape: BoxShape.rectangle),
                SizedBox(width: 14),
                _Key(color: _kGreenDeep, label: 'Check In', shape: BoxShape.circle),
                SizedBox(width: 14),
                _Key(color: _kAmber, label: 'Check Out', shape: BoxShape.circle),
                SizedBox(width: 14),
                _Key(color: _kRed, label: 'Conflict', shape: BoxShape.circle),
              ],
            ),
          ),
          if (widget.original != null)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                'Hold Original To See The Punches Before These Changes',
                style: TextStyle(fontSize: 11, color: AppColors.ink4),
              ),
            ),
          if (widget.editable)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Tap To Place A Key Frame, Tap Its Plus To Add · Drag To Move · Snaps To $_snap Min',
                style: const TextStyle(fontSize: 11, color: AppColors.ink4),
              ),
            ),
        ],
      ),
    );
  }
}

/// A pill that shows the day as it was before the changes for as long as it is held down.
class _HoldOriginal extends StatelessWidget {
  const _HoldOriginal({required this.held, required this.onChanged});

  final bool held;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Hold To See The Punches Before These Changes',
      child: Listener(
        onPointerDown: (_) => onChanged(true),
        onPointerUp: (_) => onChanged(false),
        onPointerCancel: (_) => onChanged(false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          height: 30,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: held ? AppColors.ink : AppColors.bg2,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.visibility_outlined,
                size: 15,
                color: held ? AppColors.surface : AppColors.ink2,
              ),
              const SizedBox(width: 5),
              Text(
                'Original',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: held ? AppColors.surface : AppColors.ink2,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Key extends StatelessWidget {
  const _Key({required this.color, required this.label, required this.shape});

  final Color color;
  final String label;
  final BoxShape shape;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: shape == BoxShape.circle ? 12 : 18,
          height: 12,
          decoration: BoxDecoration(
            color: color,
            shape: shape,
            borderRadius: shape == BoxShape.circle ? null : BorderRadius.circular(6),
          ),
        ),
        const SizedBox(width: 6),
        Text(label, style: const TextStyle(fontSize: 12, color: AppColors.ink3)),
      ],
    );
  }
}

class _Painter extends CustomPainter {
  _Painter({
    required this.figures,
    required this.date,
    required this.entries,
    required this.drag,
    required this.dragTime,
    required this.zoom,
    required this.cursor,
  });

  final FixFigures figures;
  final DateTime date;
  final List<PunchEntry> entries;
  final int? drag;
  final DateTime? dragTime;
  final double zoom;
  final DateTime? cursor;

  static const _laneTop = 20.0, _laneBottom = 80.0;
  static const _chipTop = 92.0;

  String _hm(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  TextPainter _tp(String s, double size, Color color, {FontWeight? w}) {
    return TextPainter(
      text: TextSpan(
        text: s,
        style: TextStyle(fontSize: size, color: color, fontWeight: w),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
  }

  void _center(Canvas c, TextPainter p, Offset at) =>
      p.paint(c, Offset(at.dx - p.width / 2, at.dy - p.height / 2));

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final start = DateTime(date.year, date.month, date.day);
    double x(DateTime t) =>
        (t.difference(start).inSeconds / 86400).clamp(0.0, 1.0) * w;
    final moving = drag != null && drag! >= 0 && dragTime != null;
    final spanTop = _laneTop + 20, spanBottom = _laneBottom - 10;

    final lane = RRect.fromRectAndRadius(
      Rect.fromLTRB(0, _laneTop, w, _laneBottom),
      const Radius.circular(16),
    );
    canvas.drawRRect(lane, Paint()..color = const Color(0xFFF1F5F9));
    canvas.save();
    canvas.clipRRect(lane);

    // The shift tints the lane behind everything.
    final s = figures.shiftStart, e = figures.shiftEnd;
    if (s != null && e != null) {
      DateTime at(String hm) {
        final p = hm.split(':');
        return DateTime(
          date.year, date.month, date.day, int.parse(p[0]), int.parse(p[1]),
        );
      }

      final a = at(s);
      var b = at(e);
      if (!b.isAfter(a)) b = b.add(const Duration(days: 1));
      canvas.drawRect(
        Rect.fromLTRB(x(a), _laneTop, x(b), _laneBottom),
        Paint()..color = AppColors.infoBg.withValues(alpha: .9),
      );
    }

    // Grid: a line for every labelled hour, finer ones when zoomed in.
    final step = zoom >= 8 ? 1 : (zoom >= 4 ? 2 : (zoom >= 2 ? 3 : 6));
    for (var h = 1; h < 24; h++) {
      final major = h % step == 0;
      if (!major && zoom < 4) continue;
      canvas.drawLine(
        Offset(h / 24 * w, _laneTop),
        Offset(h / 24 * w, _laneBottom),
        Paint()
          ..color = AppColors.line.withValues(alpha: major ? .9 : .5)
          ..strokeWidth = 1,
      );
    }

    // Break underneath as a slim bar, the worked periods on top of it.
    final spans = figures.spans;
    final mid = (spanTop + spanBottom) / 2;
    if (spans.length > 1) {
      final first = spans.map((p) => p.$1).reduce((p, q) => p.isBefore(q) ? p : q);
      final last = spans.map((p) => p.$2).reduce((p, q) => p.isAfter(q) ? p : q);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(x(first), mid - 5, x(last), mid + 5),
          const Radius.circular(5),
        ),
        Paint()..color = _kBreak,
      );
    }
    final fade = moving ? .4 : 1.0;
    for (final (a, b) in spans) {
      final r = RRect.fromRectAndRadius(
        Rect.fromLTRB(x(a), mid - 11, math.max(x(b), x(a) + 6), mid + 11),
        const Radius.circular(11),
      );
      canvas.drawRRect(
        r,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              const Color(0xFF5FD398).withValues(alpha: fade),
              _kGreen.withValues(alpha: fade),
            ],
          ).createShader(r.outerRect),
      );
      final mins = b.difference(a).inMinutes;
      final text = mins >= 60 ? '${mins ~/ 60}h ${mins % 60}m' : '${mins}m';
      final tp = _tp(text, 10.5, Colors.white, w: FontWeight.w700);
      if (tp.width + 28 < r.width) _center(canvas, tp, r.center);
    }
    canvas.restore();

    for (final o in figures.opens) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x(o) - 2, spanTop, 4, spanBottom - spanTop),
          const Radius.circular(2),
        ),
        Paint()..color = AppColors.info,
      );
    }

    // Hour labels with a small tick above the lane.
    for (var h = 0; h <= 24; h += step) {
      final tp = _tp(
        '${h.toString().padLeft(2, '0')}:00',
        10.5,
        AppColors.ink3,
        w: FontWeight.w500,
      );
      final cx = h == 0
          ? tp.width / 2
          : (h == 24 ? w - tp.width / 2 : h / 24 * w);
      _center(canvas, tp, Offset(cx, 6));
      if (h > 0 && h < 24) {
        canvas.drawLine(
          Offset(h / 24 * w, 14),
          Offset(h / 24 * w, _laneTop),
          Paint()
            ..color = AppColors.line3
            ..strokeWidth = 1,
        );
      }
    }

    // Now.
    final now = DateTime.now();
    if (now.year == date.year && now.month == date.month && now.day == date.day) {
      final nx = x(now);
      canvas.drawLine(
        Offset(nx, _laneTop),
        Offset(nx, _laneBottom),
        Paint()
          ..color = AppColors.brand
          ..strokeWidth = 1.5,
      );
    }

    // The key frame: a dotted guide that a new punch is added on.
    final cur = drag == -1 && dragTime != null ? dragTime : cursor;
    if (cur != null) {
      final cx = x(cur);
      final dot = Paint()
        ..color = AppColors.brandStrong
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round;
      for (var y = _laneTop - 4.0; y < _laneBottom + 4; y += 6) {
        canvas.drawLine(Offset(cx, y), Offset(cx, y + 2.5), dot);
      }
      final plus = Offset(cx, _laneTop + 14);
      canvas.drawCircle(plus, 13, Paint()..color = Colors.white);
      canvas.drawCircle(plus, 11, Paint()..color = AppColors.brandStrong);
      final arm = Paint()
        ..color = Colors.white
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(plus.translate(-5, 0), plus.translate(5, 0), arm);
      canvas.drawLine(plus.translate(0, -5), plus.translate(0, 5), arm);
      final label = _tp(_hm(cur), 11, Colors.white, w: FontWeight.w700);
      final chip = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(cx, _laneBottom + 12),
          width: label.width + 16,
          height: 19,
        ),
        const Radius.circular(10),
      );
      canvas.drawRRect(chip, Paint()..color = AppColors.brandStrong);
      _center(canvas, label, chip.center);
    }

    // Punches: a filled bubble on its stem, with the time in a chip below.
    final order = [for (var i = 0; i < entries.length; i++) i]
      ..sort((p, q) => x(entries[p].time).compareTo(x(entries[q].time)));
    final rowEnd = [-1e9, -1e9];
    for (final i in order) {
      final en = entries[i];
      final active = drag == i && dragTime != null;
      final t = active ? dragTime! : en.time;
      final inn = en.code == checkIn;
      final stray = !en.removed &&
          figures.stray.any((m) => m.difference(t).inSeconds.abs() < 1);
      final base = en.removed
          ? AppColors.danger.withValues(alpha: .5)
          : stray
              ? _kRed
              : (inn ? _kGreenDeep : _kAmber);
      final px = x(t);
      final bubble = Offset(px, _laneTop + 14);

      canvas.drawLine(
        bubble,
        Offset(px, _laneBottom + 8),
        Paint()
          ..color = base
          ..strokeWidth = active ? 3 : 2.2
          ..strokeCap = StrokeCap.round,
      );
      final radius = active ? 12.0 : 9.5;
      canvas.drawCircle(
        bubble.translate(0, 1.5),
        radius + 1,
        Paint()
          ..color = Colors.black.withValues(alpha: .18)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
      );
      canvas.drawCircle(bubble, radius + 2, Paint()..color = Colors.white);
      canvas.drawCircle(bubble, radius, Paint()..color = base);

      final changed = en.isNew || en.changed;
      final label = _tp(
        _hm(t),
        11,
        active ? Colors.white : AppColors.ink,
        w: FontWeight.w600,
      );
      final cw = label.width + 16;
      var row = px - cw / 2 > rowEnd[0] ? 0 : (px - cw / 2 > rowEnd[1] ? 1 : 0);
      if (px - cw / 2 <= rowEnd[row]) row = rowEnd[0] <= rowEnd[1] ? 0 : 1;
      rowEnd[row] = px + cw / 2 + 3;
      final chip = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(px, _chipTop + row * 22 + 9),
          width: cw,
          height: 19,
        ),
        const Radius.circular(10),
      );
      canvas.drawRRect(
        chip,
        Paint()
          ..color = active
              ? AppColors.ink
              : (changed ? AppColors.brandTint : Colors.white),
      );
      canvas.drawRRect(
        chip,
        Paint()
          ..style = PaintingStyle.stroke
          ..color = changed && !active ? AppColors.brandTintBorder : AppColors.line,
      );
      _center(canvas, label, chip.center);
    }
  }

  @override
  bool shouldRepaint(_Painter old) => true;
}
