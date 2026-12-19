import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'project_view.dart';
import 'design_system.dart';

typedef Frame = Map<String, dynamic>;
const traceColors = [
  Color(0xff65edab),
  Color(0xff64bcff),
  Color(0xffffb45c),
  Color(0xffdf9afc),
];
const scopeBg = Color(0xff090d12);

class Trace {
  final String id, metric;
  final List<double> y;

  Trace(this.id, this.metric, List<Frame> frames)
    : y = [
        for (final f in frames)
          if (id.contains(':'))
            (f['nodeVoltages'][id] as num).toDouble()
          else
            ((f['components'] as List).firstWhere((r) => r['id'] == id)[metric]
                    as num)
                .toDouble(),
      ];

  String get unit => metric == 'current'
      ? 'A'
      : metric == 'power'
      ? 'W'
      : 'V';

  String get name =>
      "${unit == 'A'
          ? 'I'
          : unit == 'W'
          ? 'P'
          : 'V'}($id)";

}

// All statistics use the same visible time interval as the plotted data.
class TraceStats {
  final List<double> values;
  final double dt;

  TraceStats(this.values, this.dt);
  late final low = values.reduce(math.min), high = values.reduce(math.max);
  // Trapezoid rule agrees with the C++ RMS meter for an inclusive time range.
  double average(double Function(double) transform) {
    if (values.length == 1) return transform(values.first);
    var total = 0.0;

    for (int i = 0; i < values.length; i++) {
      total +=
          transform(values[i]) * (i == 0 || i == values.length - 1 ? 0.5 : 1);
    }
    return total / (values.length - 1);
  }

  late final mean = average((v) => v);
  late final rms = math.sqrt(average((v) => v * v));

  double? get frequency {
    if (high - low < 1e-10 || dt <= 0) return null;
    final crossings = <double>[];

    for (int i = 1; i < values.length; i++) {
      final a = values[i - 1], b = values[i];

      if (a <= mean && b > mean) {
        crossings.add((i - 1 + (mean - a) / (b - a)) * dt);
      }
    }
    return crossings.length < 2
        ? null
        : (crossings.length - 1) / (crossings.last - crossings.first);
  }

  // Project both signals on the reference frequency to compare their fundamentals.
  (double, double) phasor(double hz) {
    var x = 0.0, y = 0.0;

    for (int i = 0; i < values.length; i++) {
      final angle = 2 * math.pi * hz * dt * i,
          v = (values[i] - mean) * (i == 0 || i == values.length - 1 ? 0.5 : 1);
      x += v * math.cos(angle);
      y -= v * math.sin(angle);
    }
    return (math.sqrt(x * x + y * y), math.atan2(y, x) * 180 / math.pi);
  }

}

class ScopeView extends StatefulWidget {
  final List<Frame> frames;
  final String initial, metric;
  final ValueChanged<double>? seek;
  final VoidCallback? close;
  final bool expanded;
  final String? reference;
  final double initialSpan;
  final List<Trace>? overlay;
  final (double, double, double?, double?)? initialView;
  final Animation<double>? clock;
  final void Function(String, String)? changed;

  const ScopeView(
    this.frames,
    this.initial,
    this.metric, {
    super.key,
    this.reference,
    this.initialSpan = 1,
    this.overlay,
    this.initialView,
    this.seek,
    this.close,
    this.expanded = false,
    this.clock,
    this.changed,
  });

  @override
  State<ScopeView> createState() => _ScopeViewState();

}

class _ScopeViewState extends State<ScopeView> {
  final capture = GlobalKey();
  final traces = <Trace>[];
  late String id, metric;
  double left = 0, span = 1, anchor = 0, previousSpan = 1;
  double? a, b;
  bool cursorB = false, pan = false;

  List<Frame> get frames => widget.frames;

  int get end => frames.length - 1;

  int index(double t) => (t * end).round().clamp(0, end);

  double time(int i) => (frames[i]['time'] as num).toDouble();

  @override
  void initState() {
    super.initState();
    reset();

    if (widget.overlay != null) {
      traces.removeRange(1, traces.length);
      traces.addAll(widget.overlay!);
    }
    final view = widget.initialView;

    if (view != null) {
      left = view.$1;
      span = view.$2;
      a = view.$3;
      b = view.$4;
    }
  }

  void reset() {
    id = widget.initial;
    metric = widget.metric;
    traces
      ..clear()
      ..add(Trace(id, metric, frames));
    span = widget.initialSpan;
    left = 1 - span;

    if (widget.reference != null &&
        widget.reference != id &&
        metric == 'voltage') {
      traces.add(Trace(widget.reference!, metric, frames));
    }
    a = null;
    b = null;
  }

  @override
  void didUpdateWidget(ScopeView old) {
    super.didUpdateWidget(old);

    if (old.initial != widget.initial && id != widget.initial ||
        old.metric != widget.metric && metric != widget.metric ||
        !identical(old.frames.first, frames.first)) {
      reset();
    }
  }

  void choose(String key, String kind, {bool add = false}) {
    if (!key.contains(':') &&
        !(frames.first['components'] as List).any((r) => r['id'] == key)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Select a component to measure current or power.'),
        ),
      );
      return;
    }
    setState(() {
      if (!add) {
        id = key;
        metric = kind;
        traces.removeAt(0);
      }
      traces.removeWhere((t) => t.id == key && t.metric == kind);
      traces.insert(add ? traces.length : 0, Trace(key, kind, frames));

      if (!add) widget.changed?.call(id, metric);
    });
  }

  Future<void> picker(bool add) async {
    var kind = metric;
    final result = await showModalBottomSheet<(String, String)>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (context, update) => Column(
          children: [
            Wrap(
              children: [
                for (final m in ['voltage', 'current', 'power', 'node'])
                  TextButton(
                    onPressed: () => update(() => kind = m),
                    child: Text(
                      m,
                      style: TextStyle(color: m == kind ? accent : muted),
                    ),
                  ),
              ],
            ),
            Expanded(
              child: ListView(
                children: [
                  if (kind == 'node')
                    for (final key
                        in (frames.first['nodeVoltages'] as Map).keys)
                      ListTile(
                        title: Text('V($key) to ground'),
                        onTap: () =>
                            Navigator.pop(ctx, (key as String, 'voltage')),
                      )
                  else
                    for (final row in frames.first['components'])
                      ListTile(
                        title: Text("${row['id']}   ${row['label'] ?? ''}"),
                        onTap: () =>
                            Navigator.pop(ctx, (row['id'] as String, kind)),
                      ),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    if (mounted && result != null) choose(result.$1, result.$2, add: add);
  }

  Future<void> export() async {
    try {
      final boundary =
          capture.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 3);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      final file = await const MethodChannel(
        'short_circuit/image',
      ).invokeMethod<String>('savePlot', bytes!.buffer.asUint8List());

      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Saved $file')));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not save this plot. Check available storage.'),
          ),
        );
      }
    }
  }

  void cursor(double pos) {
    final v = index(pos) / end;
    setState(() {
      if (cursorB) {
        b = v;
      } else {
        a = v;
      }
    });
    widget.seek?.call(v);
  }

  void full() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (ctx) => Scaffold(
          body: SafeArea(
            child: SingleChildScrollView(
              child: ScopeView(
                frames,
                id,
                metric,
                expanded: true,
                initialSpan: widget.initialSpan,
                overlay: traces.skip(1).toList(),
                initialView: (left, span, a, b),
                seek: widget.seek,
                close: () => Navigator.pop(ctx),
                clock: widget.clock,
                key: GlobalObjectKey(traces),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final small = widget.close != null && !widget.expanded;
    final size = MediaQuery.sizeOf(context);
    final lo = index(left), hi = index(left + span);
    final dt = time(end) / end;
    TraceStats stats(Trace t) => TraceStats(t.y.sublist(lo, hi + 1), dt);
    final first = traces.first, info = stats(first), hz = info.frequency;
    final comparison = traces
        .skip(1)
        .where((t) => t.unit == first.unit)
        .firstOrNull;
    String value(num n) => engineering(n, first.unit);
    String gain = '';
    final refHz = comparison == null ? null : stats(comparison).frequency;

    if (comparison != null &&
        hz != null &&
        refHz != null &&
        (refHz / hz - 1).abs() < .05) {
      final (x, p) = stats(comparison).phasor(refHz);
      final (y, q) = info.phasor(refHz);

      if (x > 1e-12 && y > 1e-12) {
        gain =
            '${first.name}/${comparison.name}  ${(y / x).toStringAsPrecision(3)}×   '
            '${(20 * math.log(y / x) / math.ln10).toStringAsFixed(2)} dB   '
            '${((q - p + 540) % 360 - 180).toStringAsFixed(1)}°';
      }
    }
    final panes = traces.map((t) => t.unit).toSet().length;
    final height = small
        ? 122.0
        : widget.expanded
        ? math.max(160.0, size.height - 328)
        : 210.0;
    Widget icon(IconData i, String label, VoidCallback? f, {bool on = false}) =>
        IconButton(
          tooltip: label,
          visualDensity: VisualDensity.compact,
          onPressed: f,
          icon: Icon(i, color: on ? accent : muted, size: 18),
        );
    return ColoredBox(
      color: scopeBg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: TextButton(
                  onPressed: () => picker(false),
                  child: Text(
                    first.name,
                    overflow: TextOverflow.ellipsis,
                    style: technical(size: 12, color: traceColors.first),
                  ),
                ),
              ),
              if (!small)
                icon(
                  Icons.add_chart,
                  'Add trace',
                  traces.length < 4 ? () => picker(true) : null,
                ),
              icon(
                Icons.pan_tool_outlined,
                'Drag to pan',
                () => setState(() => pan = !pan),
                on: pan,
              ),
              if (!small)
                icon(
                  Icons.restart_alt,
                  'Fit all',
                  () => setState(() {
                    span = 1;
                    left = 0;
                    a = null;
                    b = null;
                    pan = false;
                  }),
                ),
              if (!small)
                icon(Icons.file_download_outlined, 'Save PNG', export),
              if (!widget.expanded) icon(Icons.fullscreen, 'Full screen', full),
              if (widget.close != null)
                icon(Icons.close, 'Close plot', widget.close),
            ],
          ),
          if (!small)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final m in ['voltage', 'current', 'power'])
                    TextButton(
                      onPressed: () => choose(id.split(':').first, m),
                      child: Text(
                        m[0].toUpperCase() + m.substring(1),
                        style: TextStyle(
                          fontSize: 12,
                          color: metric == m ? accent : muted,
                        ),
                      ),
                    ),
                  TextButton(
                    onPressed: () => setState(() {
                      span = math.min(.4, widget.initialSpan);
                      left = 1 - span;
                      a = null;
                      b = null;
                    }),
                    child: const Text(
                      'Skip startup',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          RepaintBoundary(
            key: capture,
            child: ColoredBox(
              color: scopeBg,
              child: Column(
                children: [
                  if (!small)
                    Wrap(
                      children: [
                        for (int i = 0; i < traces.length; i++)
                          InkWell(
                            onTap: () => i == 0
                                ? picker(false)
                                : setState(() => traces.removeAt(i)),
                            child: Padding(
                              padding: const EdgeInsets.all(6),
                              child: Text(
                                '${traces[i].name}${i == 0 ? "" : " ×"}',
                                style: technical(
                                  color: traceColors[i],
                                  size: 11,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  SizedBox(
                    height: small ? height : math.max(height, panes * 136.0),
                    width: double.infinity,
                    child: LayoutBuilder(
                      builder: (ctx, box) {
                        double fraction(Offset pos) =>
                            ((pos.dx - 57) / (box.maxWidth - 69)).clamp(
                              0.0,
                              1.0,
                            );
                        return GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTapUp: (e) =>
                              cursor(left + fraction(e.localPosition) * span),
                          onScaleStart: (e) {
                            previousSpan = span;
                            anchor = left + fraction(e.localFocalPoint) * span;
                          },
                          onScaleUpdate: (e) {
                            final f = fraction(e.localFocalPoint);
                            if (e.pointerCount == 1 && !pan) {
                              cursor(left + span * f);
                              return;
                            }
                            setState(() {
                              span = (previousSpan / e.scale).clamp(
                                math.min(1.0, 8 / end),
                                1.0,
                              );
                              left = (anchor - f * span).clamp(0.0, 1 - span);
                            });
                          },
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              CustomPaint(
                                painter: ScopePainter(
                                  frames,
                                  id,
                                  metric: metric,
                                  cursor: a,
                                  second: b,
                                  traces: traces,
                                  lo: lo,
                                  hi: hi,
                                ),
                              ),
                              if (widget.clock != null)
                                IgnorePointer(
                                  child: CustomPaint(
                                    painter: TimeMarker(
                                      widget.clock!,
                                      left,
                                      span,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                  if (a != null || b != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Wrap(
                        spacing: 10,
                        children: [
                          for (final pair in [('A', a), ('B', b)])
                            if (pair.$2 != null)
                              Text(
                                '${pair.$1}  ${engineering(time(index(pair.$2!)), "s")}  '
                                '${value(first.y[index(pair.$2!)])}',
                                style: technical(color: Colors.white),
                              ),
                          if (a != null && b != null)
                            Text(
                              'Δt ${engineering(time(index(b!)) - time(index(a!)), "s")}  '
                              'Δ${first.unit} '
                              '${value(first.y[index(b!)] - first.y[index(a!)])}',
                              style: technical(color: accent),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (!small) ...[
            Row(
              children: [
                for (final name in ['A', 'B'])
                  TextButton(
                    onPressed: () => setState(() {
                      cursorB = name == 'B';
                      pan = false;
                      cursor(left + span * (cursorB ? .75 : .25));
                    }),
                    child: Text(
                      'Cursor $name',
                      style: TextStyle(
                        fontSize: 11,
                        color: (name == 'B') == cursorB ? accent : muted,
                      ),
                    ),
                  ),
                Expanded(
                  child: Text(
                    pan ? 'Pan / pinch' : 'Drag / pinch',
                    textAlign: TextAlign.center,
                    style: technical(),
                  ),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 1, 12, 14),
              child: Wrap(
                spacing: 16,
                runSpacing: 7,
                children: [
                  for (final item in [
                    'RMS  ${value(info.rms)}',
                    'Avg  ${value(info.mean)}',
                    'Pk–pk  ${value(info.high - info.low)}',
                    'Peak  ${value(math.max(info.high.abs(), info.low.abs()))}',
                    if (hz != null) engineering(hz, 'Hz'),
                    if (first.unit == 'V')
                      'Ripple RMS  ${value(math.sqrt(math.max(0, info.rms * info.rms - info.mean * info.mean)))}',
                    if (gain.isNotEmpty) gain,
                  ])
                    Text(item, style: technical(size: 10, color: softWhite)),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

}

class TimeMarker extends CustomPainter {
  final Animation<double> clock;
  final double start, span;

  TimeMarker(this.clock, this.start, this.span) : super(repaint: clock);

  @override
  void paint(Canvas c, Size s) {
    final x = 57 + (clock.value - start) / span * (s.width - 69);

    if (x >= 57 && x <= s.width - 12) {
      c.drawLine(
        Offset(x, 4),
        Offset(x, s.height - 22),
        Paint()..color = Colors.white38,
      );
    }
  }

  @override
  bool shouldRepaint(TimeMarker old) => true;

}

class ScopePainter extends ResultChart {
  final List<Trace> traces;
  final int lo, hi;
  final double? second;

  ScopePainter(
    super.samples,
    super.component, {
    required super.metric,
    required super.cursor,
    required this.traces,
    required this.lo,
    required this.hi,
    this.second,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.width - 69;

    if (width < 10 || hi <= lo) return;
    final units = traces.map((t) => t.unit).toSet().toList();
    final step = (size.height - 21) / units.length;
    final grid = Paint()
      ..color = const Color(0xff2d3944)
      ..strokeWidth = .7;
    double x(int i) => 57 + width * (i - lo) / (hi - lo);

    for (int k = 0; k < units.length; k++) {
      final selected = traces.where((t) => t.unit == units[k]);
      double min = double.infinity, max = -double.infinity;

      for (final t in selected) {
        for (int i = lo; i <= hi; i++) {
          min = math.min(min, t.y[i]);
          max = math.max(max, t.y[i]);
        }
      }
      final pad = math.max(1e-12, (max - min) * .1);
      min -= pad;
      max += pad;
      final top = step * k + 9, h = step - 17;
      double y(double v) => top + h * (max - v) / (max - min);

      for (int j = 0; j <= 20; j++) {
        final py = top + h * j / 20;
        canvas.drawLine(
          Offset(57, py),
          Offset(size.width - 12, py),
          j % 5 == 0
              ? grid
              : (Paint()
                  ..color = const Color(0xff161e26)
                  ..strokeWidth = .5),
        );
        if (j % 5 == 0) {
          label(
            canvas,
            engineering(max - (max - min) * j / 20, units[k]),
            Offset(54, py - 6),
            right: true,
          );
        }
      }
      final ticks = width > 470 ? 8 : 4;

      for (int j = 0; j <= ticks * 4; j++) {
        final px = 57 + width * j / (ticks * 4);
        canvas.drawLine(
          Offset(px, top),
          Offset(px, top + h),
          j % 4 == 0
              ? grid
              : (Paint()
                  ..color = const Color(0xff161e26)
                  ..strokeWidth = .5),
        );
        if (j % 4 == 0 && k == units.length - 1) {
          final t =
              samples[lo + ((hi - lo) * j / (ticks * 4)).round()]['time']
                  as num;
          label(
            canvas,
            engineering(t, 's'),
            Offset(px - (j == ticks * 4 ? 0 : 10), top + h + 6),
            right: j == ticks * 4,
          );
        }
      }
      if (min < 0 && max > 0) {
        canvas.drawLine(
          Offset(57, y(0)),
          Offset(size.width - 12, y(0)),
          Paint()..color = Colors.white30,
        );
      }
      for (final t in selected) {
        final path = Path()..moveTo(x(lo), y(t.y[lo]));
        for (int i = lo + 1; i <= hi; i++) {
          path.lineTo(x(i), y(t.y[i]));
        }
        canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.65
            ..strokeJoin = StrokeJoin.round
            ..color = traceColors[traces.indexOf(t)],
        );
      }
      for (final pos in [cursor, second]) {
        if (pos == null) continue;
        final i = (pos * (samples.length - 1)).round();
        if (i < lo || i > hi) continue;
        final pen = Paint()
          ..color = pos == cursor ? Colors.white : Colors.amber;
        canvas.drawLine(Offset(x(i), top), Offset(x(i), top + h), pen);
        for (final t in selected) {
          canvas.drawCircle(Offset(x(i), y(t.y[i])), 3, pen);
        }
      }
    }
  }

}
