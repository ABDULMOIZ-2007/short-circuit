part of 'live.dart';

// Use the three-lane drawing only for this exact parallel topology.
// The return wire can be missing during the fault demonstration.
bool isBank(Data p) {
  final parts = componentsOf(p);

  if (parts.map((e) => e['id']).join(',') != 'V1,G1,R1,R2,R3' ||
      parts.skip(2).any((e) => e['type'] != 'resistor')) {
    return false;
  }
  String key(String a, String b) => ([a, b]..sort()).join('/');
  final links = wiresOf(p).map((w) => key(w['from'], w['to'])).toSet();

  for (final pair in [
    'V1:1 G1:0',
    'V1:0 R1:0',
    'R1:1 G1:0',
    'R1:0 R2:0',
    'R2:1 R1:1',
    'R2:0 R3:0',
  ]) {
    final ab = pair.split(' ');

    if (!links.remove(key(ab.first, ab.last))) return false;
  }
  links.remove(key('R3:1', 'R2:1'));
  links.remove(key('R3:1', 'V1:1'));

  return links.isEmpty;
}

class StagePainter extends CustomPainter {
  final Data p;
  final Data? frame;
  final String? focus;
  final bool fault, building, bank, repairing;
  final Animation<double> clock, motion;

  StagePainter(
    this.p,
    this.frame,
    this.focus,
    this.fault,
    this.building,
    this.clock,
    this.motion,
    this.bank,
    this.repairing,
  ) : super(repaint: Listenable.merge([clock, motion]));

  double step(double start, double duration) =>
      ((motion.value - start) / duration).clamp(0.0, 1.0);

  void label(
    Canvas c,
    String text,
    Offset at,
    Color color,
    double size, {
    bool right = false,
  }) {
    final t = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontFamily: 'SCMono',
          fontWeight: FontWeight.w600,
          fontSize: size,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    t.paint(c, at - Offset(right ? t.width : 0, t.height / 2));
  }

  void trace(Canvas c, Path path, Color color, double progress, num amps) {
    final metrics = path.computeMetrics().toList();

    if (metrics.isEmpty || progress <= 0) return;
    final m = metrics.first;
    final line = m.extractPath(0, m.length * progress);
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    c.drawPath(
      line,
      pen
        ..strokeWidth = 6
        ..color = color.withValues(alpha: .15)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );
    c.drawPath(
      line,
      pen
        ..maskFilter = null
        ..strokeWidth = 1.9
        ..color = color.withValues(alpha: .85),
    );

    if (progress < 1 || amps.abs() < 1e-10) return;
    final count = math.max(1, (m.length / 38).round());
    final cycles = (8 + amps.abs() * 1500).clamp(8, 48).round();

    for (int i = 0; i < count; i++) {
      final f =
          (i + clock.value * cycles * (amps < 0 ? -1 : 1)) % count / count;
      final d = f * m.length, point = m.getTangentForOffset(d)!.position;
      c.drawCircle(
        point,
        4.5,
        Paint()
          ..color = color
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
      );
      c.drawCircle(point, 1.85, Paint()..color = Colors.white);
    }
  }

  @override
  void paint(Canvas c, Size size) {
    if (size.isEmpty) return;
    c.save();
    c.clipRect(Offset.zero & size);
    final box = Offset.zero & size;
    c.drawRect(
      box,
      Paint()
        ..shader = const RadialGradient(
          radius: .85,
          colors: [Color(0xff202841), canvasDark],
        ).createShader(box),
    );
    final grid = Paint()..color = const Color(0xff364059);

    for (double x = 8; x < size.width; x += 18) {
      for (double y = 9; y < size.height; y += 18) {
        c.drawCircle(Offset(x, y), .72, grid);
      }
    }
    if (bank) {
      drawBank(c, size);
    } else {
      drawCircuit(c, size);
    }
    c.restore();
  }

  void drawBank(Canvas c, Size size) {
    final parts = componentsOf(p);
    final rows = (frame?['components'] as List? ?? []);
    num current(String id) =>
        rows.where((r) => r['id'] == id).firstOrNull?['current'] ?? 0;
    final w = size.width, h = size.height, m = w * .49, l = 15.0, r = w - 15;
    final k = math.min(w / 340, h / 305).clamp(.6, 1.18);
    final t = motion.value;
    final index = ['R1', 'R2', 'R3'].indexOf(focus ?? '');

    if (index >= 0 && !building) {
      final z = 1 + .32 * math.pow(math.sin(math.pi * t), 2);
      final origin = Offset(m, h * (.30 + .255 * index));
      c.translate(origin.dx, origin.dy);
      c.scale(z.toDouble());
      c.translate(-origin.dx, -origin.dy);
    }
    final y0 = h * .09;
    final supply = Offset(m, y0);
    trace(
      c,
      Path()
        ..moveTo(r, y0)
        ..lineTo(m + 18 * k, y0),
      accent,
      building ? step(0, .14) : 1,
      -current('V1'),
    );
    trace(
      c,
      Path()
        ..moveTo(m - 18 * k, y0)
        ..lineTo(l, y0),
      accent,
      building ? step(0, .14) : 1,
      -current('V1'),
    );
    c.drawCircle(supply, 18 * k, Paint()..color = surfaceDeep);
    c.drawCircle(
      supply,
      18 * k,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = accent
        ..strokeWidth = 2,
    );
    label(c, '+ −', supply - Offset(13 * k, 0), accent, 14 * k);
    label(
      c,
      componentValue(parts.first),
      Offset(l + 6, y0 - 14 * k),
      accent,
      11 * k,
    );
    label(c, 'GND', Offset(r - 5, y0 - 14 * k), muted, 10 * k, right: true);

    for (int i = 0; i < 3; i++) {
      final id = 'R${i + 1}',
          y = h * (.30 + .255 * i),
          prev = i == 0 ? y0 : y - .255 * h;
      final broken = fault && focus == id, active = focus == id;
      final color = broken ? _red : [_blue, accent, _gold][i];
      final amount = current(id);
      final branch = building ? step(.12 + .245 * i, .235) : 1.0;

      if (branch == 0) continue;
      final sum = [
        for (int j = i; j < 3; j++) current('R${j + 1}'),
      ].fold<num>(0, (a, b) => a + b);
      trace(
        c,
        Path()
          ..moveTo(l, prev)
          ..lineTo(l, y),
        accent,
        math.min(1, branch * 3),
        sum,
      );
      trace(
        c,
        Path()
          ..moveTo(r, y)
          ..lineTo(r, prev),
        accent,
        math.min(1, branch * 3),
        sum,
      );

      if (active) {
        final box = RRect.fromRectAndRadius(
          Rect.fromLTRB(l + 5, y - 32 * k, r - 5, y + 30 * k),
          const Radius.circular(12),
        );
        c.drawRRect(box, Paint()..color = color.withValues(alpha: .09));
        c.drawRRect(
          box,
          Paint()
            ..style = PaintingStyle.stroke
            ..color = color.withValues(alpha: .55),
        );
      }
      final path = Path()
        ..moveTo(l, y)
        ..lineTo(m - 30 * k, y);
      for (var j = 0; j < 8; j++) {
        path.lineTo(m + (-26.25 + j * 7.5) * k, y + (j.isEven ? -9 : 9) * k);
      }
      path.lineTo(m + 30 * k, y);
      final closing = repairing && active && !fault && !building && id == 'R3'
          ? 1 - step(.12, .55)
          : 0.0;
      path.lineTo(broken ? r - 48 * k : r - 48 * k * closing, y);
      trace(c, path, color, branch, closing > 0 ? 0 : amount);

      if (broken) {
        for (final x in [r - 48 * k, r]) {
          c.drawCircle(Offset(x, y), 4, Paint()..color = _red);
        }
        label(c, '×', Offset(r - 30 * k, y - 1), _red, 18 * k);
      }
      if (!building && active && !fault) {
        c.drawCircle(
          Offset(r, y),
          4 + 26 * t,
          Paint()
            ..style = PaintingStyle.stroke
            ..color = accent.withValues(alpha: 1 - t)
            ..strokeWidth = 2,
        );
      }
      if (branch > .36) {
        label(c, id, Offset(l + 16 * k, y - 16 * k), color, 13 * k);
        label(
          c,
          componentValue(parts[i + 2]),
          Offset(l + 16 * k, y + 17 * k),
          softWhite,
          12 * k,
        );
        label(
          c,
          broken
              ? 'OPEN'
              : frame == null
              ? '—'
              : engineering(amount, 'A'),
          Offset(r - 16 * k, y - 16 * k),
          color,
          13 * k,
          right: true,
        );
        for (final x in [l, r]) {
          c.drawCircle(Offset(x, y), 3.4, Paint()..color = color);
        }
      }
    }
    label(
      c,
      fault
          ? 'FAULT  /  DC'
          : t < 1 && building
          ? 'ASSEMBLING'
          : 'PARALLEL  /  DC',
      Offset(l, h * .958),
      fault ? _red : muted,
      10 * k,
    );
    label(c, '03 BRANCHES', Offset(r, h * .958), muted, 10 * k, right: true);
  }

  void drawCircuit(Canvas c, Size size) {
    final parts = componentsOf(p), wires = wiresOf(p);

    if (parts.isEmpty) {
      label(
        c,
        'Describe your first circuit',
        Offset(16, size.height / 2),
        accent,
        13,
      );
      return;
    }
    final xs = parts.map((e) => (e['x'] as num).toDouble()),
        ys = parts.map((e) => (e['y'] as num).toDouble());
    final rect = Rect.fromLTRB(
      xs.reduce(math.min) - 110,
      ys.reduce(math.min) - 98,
      xs.reduce(math.max) +
          (parts.any((p) => p["type"] == "switch") ? 215 : 138),
      ys.reduce(math.max) + 98,
    );
    final a = parts.where((x) => x['id'] == focus).firstOrNull;
    final pulse = a == null || building
        ? 0.0
        : math.pow(math.sin(motion.value * math.pi), 2).toDouble();
    final center = a == null
        ? rect.center
        : Offset.lerp(
            rect.center,
            Offset(a['x'].toDouble(), a['y'].toDouble()),
            pulse * .6,
          )!;
    final scale =
        math.min(size.width / rect.width, size.height / rect.height) *
        (1 + .45 * pulse);
    c.translate(size.width / 2, size.height / 2);
    c.scale(scale);
    c.translate(-center.dx, -center.dy);
    final f = building ? motion.value : 1.0;
    final partial = <String, dynamic>{
      ...p,
      'components': parts
          .take((parts.length * math.min(1, f * 2)).ceil())
          .toList(),
      'wires': wires
          .take((wires.length * ((f - .45) / .55).clamp(0, 1)).floor())
          .toList(),
    };
    CircuitPainter(
      partial,
      viewScale: scale,
      selected: fault ? null : focus,
      faultId: fault ? focus : null,
    ).paint(c, size);

    if (frame != null && f == 1) {
      CurrentFlowPainter(
        p,
        frame!,
        clock: clock,
        viewScale: scale,
      ).paint(c, size);
    }
  }

  @override
  bool shouldRepaint(StagePainter old) => true;

}
