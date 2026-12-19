import 'diagnosis.dart';
import 'scope.dart' show TraceStats;
import 'package:flutter/services.dart' show rootBundle;
import 'design_system.dart';
import 'current_flow.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'assistant.dart';
import 'project_view.dart';

class Lab extends StatefulWidget {
  final Data original;
  final Call call;
  final bool light, dayMode;
  final double? initialRating;

  const Lab(
    this.original,
    this.call,
    this.light, {
    this.dayMode = false,
    this.initialRating,
    super.key,
  });

  @override
  State<Lab> createState() => _LabState();

}

class _LabState extends State<Lab> with SingleTickerProviderStateMixin {
  late final clock = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 10),
  );
  late Data p = copyProject(widget.original);

  Data? frame, baseline;
  final meterZoom = TransformationController();
  List<Data> acFrames = [];
  Offset? red, black;

  double get sourceHz =>
      parts.fold<double>(0, (f, c) => math.max(f, (c['hz'] ?? 0).toDouble()));

  Data? beforeChallenge;
  String issue = '', a = '', b = '', fault = '', guess = '', channel = '';
  int tab = 0, revision = 0, score = 0;
  bool heat = false, loading = false;
  double rating = .25,
      tolerance = 5,
      span = 50,
      gain = 1,
      window = 1,
      cursor = .5,
      offset = 0;
  List<Data> samples = [];
  List<double> distribution = [];
  Timer? timer;

  List<Data> get parts => componentsOf(p);

  List<Data> get rows => (frame?['components'] as List? ?? []).cast<Data>();

  Map get nodes => frame?['nodeVoltages'] as Map? ?? {};

  List<String> get pins => nodes.keys.cast<String>().toList();

  @override
  void initState() {
    super.initState();
    heat = widget.initialRating != null;
    rating = widget.initialRating ?? .25;
    solve(initial: true);
  }

  @override
  void dispose() {
    timer?.cancel();
    meterZoom.dispose();
    clock.dispose();

    super.dispose();
  }

  Future<void> solve({bool initial = false, bool trace = false}) async {
    timer?.cancel();
    final ticket = ++revision;
    setState(() {
      loading = true;
      issue = '';

      samples = [];
      acFrames = [];
      distribution = [];

      if (initial || trace) frame = null;
    });

    try {
      final ac = sourceHz > 0;
      final dynamicCircuit =
          ac || parts.any((c) => ['capacitor', 'inductor'].contains(c['type']));
      final data =
          (await widget.call({
                'op': ac || trace && dynamicCircuit ? 'transient' : 'simulate',
                'project': copyProject(p),
                'duration': ac && !trace
                    ? (sourceHz == 5000 ? 36 : 5) / sourceHz
                    : span / 1000,
                'steps': ac && !trace ? 900 : 250,
              }))['result']
              as Data;
      if (!mounted || ticket != revision) return;

      if (trace) {
        samples = dynamicCircuit
            ? (data['samples'] as List).cast<Data>()
            : List.filled(251, data);
      }
      if (ac) acFrames = (data['samples'] as List).cast<Data>();
      frame = ac
          ? acFrames.last
          : trace
          ? samples.last
          : data;
      if (initial || baseline == null && fault.isEmpty) baseline = frame;

      if (!MediaQuery.disableAnimationsOf(context) && !clock.isAnimating) {
        clock.repeat();
      }
      if (!pins.contains(a)) a = pins.first;

      if (!pins.contains(b)) {
        b = pins.firstWhere((k) => k.startsWith('G'), orElse: () => pins.last);
      }
      if (!rows.any((r) => r['id'] == channel)) channel = rows.last['id'];
    } catch (e) {
      if (mounted && ticket == revision) {
        frame = null;
        issue = e.toString();
      }
    }
    if (mounted && ticket == revision) setState(() => loading = false);
  }

  Future<void> guarded(Future<void> Function() work) async {
    try {
      await work();
    } catch (e) {
      if (mounted) setState(() => issue = e.toString());
    }
  }

  void preview(Data data) {
    setState(() {
      if (data['id'] != p['id']) baseline = null;
      p = data;
      frame = null;
      fault = '';
      guess = '';

      tab = 0;
    });
    solve();
  }

  Future<void> sample() async {
    final ticket = ++revision;
    setState(() {
      loading = true;
      issue = '';
    });
    await guarded(() async {
      final r = await widget.call({
        'op': 'tolerance',
        'project': copyProject(p),
        'a': a,
        'b': b,
        'fraction': tolerance / 100,
      });

      if (mounted && ticket == revision) {
        distribution =
            (r['result'] as List).cast<num>().map((x) => x.toDouble()).toList()
              ..sort();
      }
    });

    if (mounted && ticket == revision) setState(() => loading = false);
  }

  void arrange() {
    final grouped = <String, List<Data>>{};

    for (final c in parts) {
      final group = switch (c['type']) {
        'ground' => 'return',
        'voltage' || 'current' => 'source',
        _ => 'load',
      };
      grouped.putIfAbsent(group, () => []).add(c);
    }
    for (final e in grouped.entries) {
      for (final (i, c) in e.value.indexed) {
        final col = e.key == 'source'
            ? 0
            : e.key == 'return'
            ? 1
            : 2 + i % 13;
        final row = e.key == 'load' ? i ~/ 13 : i;
        c['x'] = 200 + col * 280 + (row ~/ 11) * 140;
        c['y'] = 200 + (row % 11) * 260;
      }
    }
    setState(() {});
  }

  Widget schematic(Data data, {bool live = false, Finding? highlight}) {
    final cs = componentsOf(data);

    if (cs.isEmpty) return const Text('Start with a design below.');
    final xs = cs.map((c) => (c['x'] as num).toDouble()),
        ys = cs.map((c) => (c['y'] as num).toDouble());
    final l = xs.reduce(math.min) - 115, t = ys.reduce(math.min) - 110;
    final w = xs.reduce(math.max) - l + 145, h = ys.reduce(math.max) - t + 110;
    const height = 286.0;

    return SizedBox(
      height: height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: LayoutBuilder(
          builder: (context, size) {
            final scale = math.min(size.maxWidth / w, height / h);
            final drawing = GestureDetector(
              onTapUp: loading || !live || frame == null
                  ? null
                  : (d) {
                      final point =
                          (d.localPosition -
                                  Offset(size.maxWidth / 2, height / 2)) /
                              scale +
                          Offset(l + w / 2, t + h / 2);
                      double best = 24 / scale;
                      String? key;
                      for (final c in cs) {
                        for (int i = 0; i < pinCount(c['type']); i++) {
                          final distance = (point - pinPosition(c, i)).distance;
                          if (distance < best) {
                            best = distance;
                            key = "${c['id']}:$i";
                          }
                        }
                      }
                      if (key != null && pins.contains(key)) {
                        setState(() {
                          a = b;
                          b = key!;
                          distribution = [];
                        });
                      }
                    },
              child: CustomPaint(
                size: Size(size.maxWidth, height),
                foregroundPainter: live && frame != null
                    ? _Fit(
                        CurrentFlowPainter(
                          data,
                          frame!,
                          clock: clock,
                          viewScale: scale,
                          lightCanvas: widget.light,
                        ),
                        Offset(l + w / 2, t + h / 2),
                        scale,
                        animation: clock,
                      )
                    : null,
                painter: _Fit(
                  CircuitPainter(
                    data,
                    selected: highlight?.id,
                    selectedWire: highlight?.wire,
                    result: live ? frame : null,
                    viewScale: scale,
                    lightCanvas: widget.light,
                    heatRating: live && heat ? rating : null,
                  ),
                  Offset(l + w / 2, t + h / 2),
                  scale,
                ),
              ),
            );
            if (!live) return drawing;
            final area = GlobalKey();
            final center = Offset(size.maxWidth / 2, height / 2);
            Offset scene(Offset point) =>
                center + (point - Offset(l + w / 2, t + h / 2)) * scale;
            Offset screen(String key) => MatrixUtils.transformPoint(
              meterZoom.value,
              scene(terminalPosition(data, key)!),
            );
            Widget handle(bool first) {
              final at = (first ? red : black) ?? screen(first ? a : b);
              final color = first
                  ? const Color(0xffff695f)
                  : const Color(0xff232733);
              final sign = first ? -1.0 : 1.0;
              return Positioned(
                left: at.dx + sign * 13 - 22,
                top: at.dy - 22,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanUpdate: (d) {
                    final q =
                        (area.currentContext!.findRenderObject() as RenderBox)
                            .globalToLocal(d.globalPosition);
                    setState(() {
                      if (first) {
                        red = q;
                      } else {
                        black = q;
                      }
                    });
                  },
                  onPanCancel: () => setState(() {
                    red = null;
                    black = null;
                  }),
                  onPanEnd: (_) {
                    final target = first ? red : black;
                    if (target == null) return;
                    String? nearest;
                    var best = 42.0;
                    for (final pin in pins) {
                      if (terminalPosition(data, pin) == null) continue;
                      final dist = (screen(pin) - target).distance;
                      if (dist < best) {
                        nearest = pin;
                        best = dist;
                      }
                    }
                    setState(() {
                      if (nearest != null) {
                        if (first) {
                          a = nearest;
                        } else {
                          b = nearest;
                        }
                        distribution = [];
                      }
                      red = null;
                      black = null;
                    });
                  },
                  child: SizedBox.square(
                    dimension: 44,
                    child: Center(
                      child: Container(
                        width: 24,
                        height: 24,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: color,
                          border: Border.all(color: Colors.white, width: 1.5),
                        ),
                        child: Text(
                          first ? 'A' : 'B',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }

            double difference(Data frame) {
              final nodes = frame['nodeVoltages'];
              return ((nodes[a] ?? 0) - (nodes[b] ?? 0)).toDouble();
            }

            final ac = acFrames.isNotEmpty;
            final values = acFrames.map(difference).toList();
            final stats = TraceStats(values, 1);
            final mean = ac ? stats.mean : 0.0;
            final rms = ac
                ? math.sqrt(stats.average((v) => (v - mean) * (v - mean)))
                : 0.0;
            return Stack(
              key: area,
              fit: StackFit.expand,
              children: [
                InteractiveViewer(
                  transformationController: meterZoom,
                  minScale: .6,
                  maxScale: 10,
                  boundaryMargin: const EdgeInsets.all(300),
                  child: drawing,
                ),
                if (frame != null && pins.contains(a) && pins.contains(b)) ...[
                  AnimatedBuilder(
                    animation: meterZoom,
                    builder: (_, child) =>
                        Stack(children: [handle(true), handle(false)]),
                  ),
                  Positioned(
                    top: 7,
                    left: 7,
                    child: IgnorePointer(
                      child: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: panel,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: AnimatedBuilder(
                          animation: clock,
                          builder: (_, child) {
                            final v = ac
                                ? values[(clock.value * (values.length - 1))
                                      .round()]
                                : difference(frame!);
                            return Text(
                              ac
                                  ? 'AC RMS  ${engineering(rms, "V")}  ·  DC  '
                                    '${engineering(mean, "V")}\nA − B  '
                                    '${engineering(v, "V")}'
                                  : 'DC   ${engineering(v, "V")}',
                              style: technical(color: accent, size: 11),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ],
                Positioned(
                  top: 1,
                  right: 1,
                  child: IconButton(
                    tooltip: 'Fit meter',
                    onPressed: () => meterZoom.value = Matrix4.identity(),
                    icon: const Icon(Icons.fit_screen, color: accent),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget heading(String label) => Padding(
    padding: const EdgeInsets.only(top: 16, bottom: 8),
    child: Text(
      label,
      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17),
    ),
  );

  Widget button(String title, VoidCallback action) =>
      OutlinedButton(onPressed: loading ? null : action, child: Text(title));

  Widget pick(
    List<String> options,
    String value,
    ValueChanged<String> change,
  ) => DropdownButton<String>(
    isExpanded: true,
    value: options.contains(value) ? value : null,
    items: [
      for (final o in options)
        DropdownMenuItem(
          value: o,
          child: Text(o, overflow: TextOverflow.ellipsis),
        ),
    ],
    onChanged: loading ? null : (s) => change(s!),
  );

  List<Widget> measure() => [
    schematic(p, live: true),
    if (frame != null) ...[
      heading(
        acFrames.isEmpty ? 'Voltmeter  ·  A − B' : 'A − B  ·  final sample',
      ),
      Text(
        engineering((nodes[a] as num) - (nodes[b] as num), 'V'),
        style: const TextStyle(
          color: accent,
          fontSize: 32,
          fontWeight: FontWeight.bold,
        ),
      ),
      Row(
        children: [
          for (final first in [true, false])
            Expanded(
              child: pick(
                pins,
                first ? a : b,
                (s) => setState(() {
                  if (first) {
                    a = s;
                  } else {
                    b = s;
                  }
                  distribution = [];
                }),
              ),
            ),
        ],
      ),
      const Text('Pinch to zoom. Drag A and B onto terminals or tap two pins.'),
    ],
    if (fault.isEmpty) ...[
      Wrap(
        spacing: 8,
        children: [
          button('Arrange', arrange),
          button('Set baseline', () => setState(() => baseline = frame)),
          button('Reset', () => preview(copyProject(widget.original))),
        ],
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Resistor power map'),
        subtitle: Text('Amber above 75% · red above $rating W'),
        value: heat,
        onChanged: (v) => setState(() => heat = v),
      ),
      pick(
        ['0.125', '0.25', '0.5', '1.0', '2.0'],
        rating.toString(),
        (s) => setState(() => rating = double.parse(s)),
      ),
      for (final c in parts.where(
        (x) => ['resistor', 'voltage'].contains(x['type']) && x['value'] > 0,
      )) ...[
        heading("${c['label']}  ·  ${componentValue(c)}"),
        Slider(
          value: math.log(c['value']).clamp(-13.8, 20.7).toDouble(),
          min: -13.8,
          max: 20.7,
          onChanged: (v) {
            setState(() {
              c['value'] = double.parse(math.exp(v).toStringAsPrecision(3));
              revision++;
              loading = true;
              distribution = [];
              samples = [];
            });
            timer?.cancel();
            timer = Timer(const Duration(milliseconds: 90), () => solve());
          },
        ),
        if (c['type'] == 'resistor')
          button(
            'Use nearest E24 · ${engineering(nearest(c['value']), 'Ω')}',
            () {
              c['value'] = nearest(c['value']);
              solve();
            },
          ),
      ],
      heading('Current  /  power'),
      for (final r in rows) reading(r),
      if (frame != null && parts.any((c) => c['type'] == 'resistor')) ...[
        heading('Tolerance  ·  A − B'),
        Text('Independent resistor variation ±$tolerance%'),
        Slider(
          value: tolerance,
          min: 1,
          max: 20,
          divisions: 19,
          onChanged: loading
              ? null
              : (v) => setState(() {
                  tolerance = v;
                  distribution = [];
                }),
        ),
        button('Run 1,000 DC trials', sample),
        if (distribution.isNotEmpty) ...[
          Text(
            "Min ${engineering(distribution.first, 'V')}   Mean "
            "${engineering(
                distribution.reduce((a, b) => a + b) / distribution.length,
                'V'
              )}   Max ${engineering(distribution.last, 'V')}",
          ),
          chart(distribution, true),
        ],
      ],
    ],
  ];

  Widget reading(Data r) {
    final before = (baseline?['components'] as List?)
        ?.cast<Data>()
        .where((x) => x['id'] == r['id'] && x['type'] == r['type'])
        .firstOrNull;
    final hot = r['type'] == 'resistor' && r['power'] > rating;

    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(
        "${r['label']}    ${engineering(r['current'], 'A')}    ${engineering(r['power'], 'W')}",
        style: TextStyle(color: hot ? Colors.orange : null),
      ),
      subtitle: Text(
        [
          if (before != null)
            "Baseline ${engineering(before['current'], 'A')} · ${engineering(before['power'], 'W')}",
          if (hot) 'Above $rating W rating',
        ].join('  '),
      ),
    );
  }

  double nearest(num value) {
    final decade = math.pow(10, (math.log(value) / math.ln10).floor() - 1);

    return [
          10,
          11,
          12,
          13,
          15,
          16,
          18,
          20,
          22,
          24,
          27,
          30,
          33,
          36,
          39,
          43,
          47,
          51,
          56,
          62,
          68,
          75,
          82,
          91,
          100,
        ]
        .map((x) => (x * decade).toDouble())
        .reduce((a, b) => (a - value).abs() < (b - value).abs() ? a : b);
  }

  Widget chart(List<double> data, bool histogram) => SizedBox(
    height: 180,
    child: CustomPaint(painter: _Plot(data, histogram, gain, cursor)),
  );

  List<double> get trace => [
    for (final f in samples)
      ((f['components'] as List).firstWhere(
                (x) => x['id'] == channel,
              )['voltage']
              as num)
          .toDouble(),
  ];

  List<Widget> scope() {
    final all = trace;
    final count = math.max(2, (all.length * window).round());
    final start = ((all.length - count) * offset).round();
    final values = all.isEmpty
        ? <double>[]
        : all.skip(start).take(count).toList();
    final i = ((count - 1) * cursor).round();

    return [
      heading('Step response'),
      const Text('DC sources switch on at t = 0. Measure across a component.'),
      pick(
        ['1.0', '10.0', '50.0', '100.0', '1000.0', '5000.0'],
        span.toString(),
        (s) => setState(() {
          span = double.parse(s);
          samples = [];
        }),
      ),
      if (!parts.any((x) => ['inductor', 'capacitor'].contains(x['type'])))
        const Text(
          'Resistive DC gives a flat trace. For a charging curve try the RC example.',
        ),
      button('Capture $span ms', () => solve(trace: true)),
      if (values.isNotEmpty) ...[
        pick(
          rows.map((r) => r['id'].toString()).toList(),
          channel,
          (s) => setState(() => channel = s),
        ),
        chart(values, false),
        Text(
          '${engineering(values[i], "V")}   at   ${engineering((start + i) * span / 250000, "s")}',
        ),
        const Text('Cursor'),
        Slider(value: cursor, onChanged: (v) => setState(() => cursor = v)),
        Text('Vertical gain ×${gain.toStringAsFixed(1)}'),
        Slider(
          value: gain,
          min: .25,
          max: 5,
          onChanged: (v) => setState(() => gain = v),
        ),
        Text(
          'Time window ${(span * (count - 1) / 250).toStringAsPrecision(3)} ms',
        ),
        Slider(
          value: window,
          min: .05,
          onChanged: (v) => setState(() => window = v),
        ),
        if (window < 1)
          Slider(value: offset, onChanged: (v) => setState(() => offset = v)),
      ],
    ];
  }

  void detective() {
    final n = math.Random().nextInt(3) + 1;
    beforeChallenge ??= copyProject(p);
    p = buildDesign('series', 9, [1000, 1000, 1000], 0);
    frame = null;
    fault = 'R$n';
    guess = '';
    parts.firstWhere((x) => x['id'] == fault)['value'] = 4000;
    a = 'R1:0';
    b = 'R1:1';
    solve();
  }

  List<Widget> challenges() => [
    heading('Circuit Detective   •   $score solved'),
    const Text(
      'Three 1 kΩ resistors in series share 9 V. One has drifted to 4 kΩ. Find it by '
      'measuring the voltage drops.',
    ),
    button('New hidden fault', detective),
    if (fault.isNotEmpty) ...[
      if (frame != null)
        Text('A − B    ${engineering(nodes[a] - nodes[b], "V")}'),
      for (final id in ['R1', 'R2', 'R3'])
        Row(
          children: [
            Expanded(
              child: button(
                'Probe $id',
                () => setState(() {
                  a = '$id:0';
                  b = '$id:1';
                }),
              ),
            ),
            Expanded(
              child: button('Choose $id', () {
                if (guess == fault) return;
                setState(() {
                  guess = id;
                  if (guess == fault) score++;
                });
              }),
            ),
          ],
        ),
      if (guess != '')
        Text(
          guess == fault
              ? 'Correct. 9 V ÷ 6 kΩ = 1.5 mA. The 4 kΩ resistor drops 6 V.'
              : 'Try again. The same current passes through all three resistors.',
        ),
      button('Leave challenge', () {
        preview(beforeChallenge ?? copyProject(widget.original));
        beforeChallenge = null;
      }),
    ] else ...[
      heading('Inject a fault'),
      const Text(
        'Try an open or a near short in the lab copy. Reset restores the original circuit.',
      ),
      for (final c in parts.where((x) => x['type'] == 'resistor'))
        Wrap(
          spacing: 6,
          children: [
            for (final open in [true, false])
              button("${c['label']} · ${open ? 'open' : '0.01 Ω'}", () {
                if (open) {
                  c['type'] = 'switch';
                  c['value'] = 0;
                } else {
                  c['value'] = .01;
                }
                tab = 0;
                solve();
              }),
          ],
        ),
    ],
  ];

  String get code =>
      'SC1:${base64Url.encode(zlib.encode(utf8.encode(jsonEncode(p))))}';

  Future<void> scan() async {
    bool done = false;
    final raw = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (ctx) => Scaffold(
          appBar: AppBar(title: const Text('Scan a circuit')),
          body: MobileScanner(
            onDetect: (event) {
              final s = event.barcodes.firstOrNull?.rawValue;
              if (!done && s != null && s.startsWith('SC1:')) {
                done = true;
                Navigator.pop(ctx, s);
              }
            },
          ),
        ),
      ),
    );

    if (raw == null || !mounted) return;

    if (raw.length > 2000) throw const FormatException('Circuit too large');
    final data =
        jsonDecode(utf8.decode(zlib.decode(base64Url.decode(raw.substring(4)))))
            as Data;
    if (data['schema'] != 1 ||
        data['title'] is! String ||
        componentsOf(data).length > 128) {
      throw const FormatException('Invalid circuit');
    }
    for (final c in componentsOf(data)) {
      if (c['x'] is! num ||
          c['y'] is! num ||
          c['label'] is! String ||
          !c['x'].isFinite ||
          !c['y'].isFinite ||
          c['value'] is! num ||
          c['rotation'] is! num ||
          !componentNames.containsKey(c['type'])) {
        throw const FormatException('Incorrect component');
      }
    }
    data['id'] = freshId();
    await widget.call({'op': 'validate', 'project': data});

    if (mounted) preview(data);
  }

  Future<void> pdf() async {
    final doc = pw.Document(
      theme: pw.ThemeData.withFont(
        base: pw.Font.ttf(
          await rootBundle.load('assets/fonts/JetBrainsMono-Regular.ttf'),
        ),
      ),
    );
    final rec = ui.PictureRecorder();
    final canvas = Canvas(rec);
    final xs = parts.map((c) => (c['x'] as num).toDouble()),
        ys = parts.map((c) => (c['y'] as num).toDouble());
    final bounds = Rect.fromLTRB(
      xs.reduce(math.min) - 125,
      ys.reduce(math.min) - 115,
      xs.reduce(math.max) + 150,
      ys.reduce(math.max) + 115,
    );
    final scale = math.min(1200 / bounds.width, 660 / bounds.height);
    _Fit(
      CircuitPainter(p, result: frame, lightCanvas: true, viewScale: scale),
      bounds.center,
      scale,
    ).paint(canvas, const Size(1200, 660));
    final img = await rec.endRecording().toImage(1200, 660);
    final bytes = (await img.toByteData(format: ui.ImageByteFormat.png))!;
    img.dispose();
    final plot = ui.PictureRecorder();

    if (samples.isNotEmpty) {
      _Plot(trace, false, 1, cursor).paint(Canvas(plot), const Size(700, 220));
    }
    final graph = samples.isEmpty
        ? null
        : await plot.endRecording().toImage(700, 220);
    final graphBytes = await graph?.toByteData(format: ui.ImageByteFormat.png);
    final data = [
      for (final r in rows)
        [
          r['label'].toString(),
          for (final key in ['voltage', 'current', 'power'])
            (r[key] as num).toStringAsPrecision(5),
        ],
    ];
    doc.addPage(
      pw.MultiPage(
        build: (_) => [
          pw.Header(text: 'Short Circuit  /  ${p["title"]}'),
          pw.Image(pw.MemoryImage(bytes.buffer.asUint8List())),
          pw.Paragraph(
            text: samples.isEmpty
                ? 'DC solution    |    P = V x I'
                : 'Step response at $span ms    |    P = V x I',
          ),
          pw.TableHelper.fromTextArray(
            headers: ['Part', 'Voltage (V)', 'Current (A)', 'Power (W)'],
            data: data,
          ),
          if (graphBytes != null) ...[
            pw.Text('$channel voltage   0 to $span ms   |   $traceLabel'),
            pw.Image(pw.MemoryImage(graphBytes.buffer.asUint8List())),
          ],
        ],
      ),
    );
    await Printing.sharePdf(
      bytes: await doc.save(),
      filename: 'Short_Circuit.pdf',
    );
  }

  String get traceLabel =>
      'peak magnitude ${trace.map((x) => x.abs()).reduce(math.max).toStringAsPrecision(4)} V';

  List<Widget> share() => [
    heading('Share circuit'),
    if (code.length <= 1900)
      Center(
        child: daylight(
          widget.dayMode,
          QrImageView(
            data: code,
            size: 280,
            backgroundColor: Colors.white,
            padding: const EdgeInsets.all(18),
          ),
        ),
      )
    else
      const Text('Too large for a QR code. Use Export project.'),
    button('Scan circuit QR', () => guarded(scan)),
    if (frame != null) button('Share simulation PDF', () => guarded(pdf)),
  ];

  @override
  Widget build(BuildContext context) => daylight(
    widget.dayMode,
    Scaffold(
      appBar: AppBar(
        title: const Text('Circuit lab'),
        actions: [
          if (fault.isEmpty && frame != null)
            TextButton(
              onPressed: loading
                  ? null
                  : () => Navigator.pop(context, (p, heat ? rating : null)),
              child: const Text('Apply & run'),
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            SizedBox(
              height: 54,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  for (final (i, name) in [
                    'Measure',
                    'Scope',
                    'Faults',
                    'Share',
                  ].indexed)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text(name),
                        selected: i == tab,
                        onSelected: loading || fault.isNotEmpty
                            ? null
                            : (_) => setState(() => tab = i),
                      ),
                    ),
                ],
              ),
            ),
            if (loading) const LinearProgressIndicator(),
            Expanded(
              child: ListView(
                key: ValueKey(tab),
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 36),
                children: [
                  if (issue.isNotEmpty)
                    Text(issue, style: const TextStyle(color: Colors.orange)),
                  ...[measure, scope, challenges, share][tab](),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );

}

class _Fit extends CustomPainter {
  final CustomPainter painter;
  final Offset center;
  final double scale;

  _Fit(this.painter, this.center, this.scale, {Animation<double>? animation})
    : super(repaint: animation);

  @override
  void paint(Canvas c, Size s) {
    c.save();
    c.clipRect(Offset.zero & s);

    c.translate(s.width / 2, s.height / 2);
    c.scale(scale);
    c.translate(-center.dx, -center.dy);
    painter.paint(c, const Size(worldWidth, worldHeight));
    c.restore();
  }

  @override
  bool shouldRepaint(_Fit old) => true;

}

class _Plot extends CustomPainter {
  final List<double> values;
  final bool histogram;
  final double gain, cursor;

  _Plot(this.values, this.histogram, this.gain, this.cursor);

  @override
  void paint(Canvas c, Size s) {
    final rect = Offset.zero & s;
    c.save();
    c.clipRect(rect);
    c.drawRect(rect, Paint()..color = const Color(0xff08151d));
    final pen = Paint()..color = const Color(0xff233941);

    for (int i = 0; i <= 10; i++) {
      final x = i * s.width / 10;
      c.drawLine(Offset(x, 0), Offset(x, s.height), pen);
    }
    for (int i = 0; i <= 8; i++) {
      final y = i * s.height / 8;
      c.drawLine(Offset(0, y), Offset(s.width, y), pen);
    }
    pen.color = const Color(0xff60ebdd);

    if (histogram) {
      final bins = List.filled(20, 0);

      for (final v in values) {
        bins[values.last == values.first
            ? 10
            : ((v - values.first) / (values.last - values.first) * 20)
                  .floor()
                  .clamp(0, 19)]++;
      }
      final w = s.width / 20;

      for (int i = 0; i < 20; i++) {
        final h = bins[i] / bins.reduce(math.max) * s.height * .95;
        c.drawRect(Rect.fromLTWH(i * w, s.height - h, w - 2, h), pen);
      }
    } else {
      final peak = math.max(1e-12, values.map((x) => x.abs()).reduce(math.max));
      final path = Path();

      for (final (i, v) in values.indexed) {
        final x = i * s.width / (values.length - 1),
            y = s.height * (.5 - .46 * gain * v / peak);
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      c.drawPath(
        path,
        pen
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
      c.drawLine(
        Offset(cursor * s.width, 0),
        Offset(cursor * s.width, s.height),
        pen
          ..color = accent
          ..strokeWidth = 1,
      );
    }
    c.restore();
  }

  @override
  bool shouldRepaint(_Plot old) => true;

}
