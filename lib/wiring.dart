part of 'assistant.dart';

// A wire joins entire nodes, including any other pins already on them.
class Wiring {
  final Data project;

  Wiring(this.project);

  List<Data> get parts => componentsOf(project);

  List<Data> get wires => wiresOf(project);

  Set<String> node(String start) {
    final found = {start};
    final ground = parts
        .where((p) => p['type'] == 'ground')
        .map((p) => "${p['id']}:0")
        .toSet();
    final todo = [start];
    while (todo.isNotEmpty) {
      final pin = todo.removeLast();
      void visit(String x) {
        if (found.add(x)) todo.add(x);
      }

      if (ground.contains(pin)) ground.forEach(visit);

      for (final w in wires) {
        if (w['from'] == pin) visit(w['to']);
        if (w['to'] == pin) visit(w['from']);
      }
    }
    return found;
  }

  String resolve(String input) {
    var s = input
        .trim()
        .replaceAll(RegExp(r"['’]s\b|\b(the|of|pin|terminal)\b"), ' ')
        .trim();
    if (s == 'ground' ||
        s == '0v' ||
        s == 'vcc' ||
        s == 'supply' ||
        s == 'positive rail' ||
        s == 'negative rail') {
      final g = s == 'ground' || s == '0v';
      final options = parts.where(
        (p) => p['type'] == (g ? 'ground' : 'voltage'),
      );

      if (options.length != 1) {
        throw FormatException('Specify one ${g ? "ground" : "source"} by ID.');
      }
      return "${options.single['id']}:${s == 'negative rail' ? 1 : 0}";
    }
    final match = RegExp(r'\b[a-z]+\d+\b').firstMatch(s);

    if (match == null) {
      throw const FormatException(
        'Give both pin names, e.g. connect Q1 base to R2:1.',
      );
    }
    final id = match[0]!.toUpperCase();
    final part = parts.where((p) => p['id'] == id).firstOrNull;

    if (part == null) throw FormatException('$id is missing.');
    final type = part['type'] as String;
    final names = pinNames(type);
    final key = s.replaceFirst(match[0]!, '').replaceAll(RegExp(r'[\s.:]'), '');

    if (key.isEmpty) {
      if (names.length == 1) return '$id:0';

      if (['resistor', 'capacitor', 'inductor', 'switch'].contains(type)) {
        final free = [
          for (int i = 0; i < 2; i++)
            if (!wires.any((w) => w['from'] == '$id:$i' || w['to'] == '$id:$i'))
              i,
        ];
        if (free.isNotEmpty) return '$id:${free.first}';
      }
    }
    const aliases = {
      'collector': 'C',
      'base': 'B',
      'emitter': 'E',
      'anode': 'A',
      'cathode': 'K',
      'wiper': 'W',
      'positive': '+',
      'plus': '+',
      'negative': '−',
      'minus': '−',
      '-': '−',
    };
    final name = aliases[key] ?? key.toUpperCase();
    final i = int.tryParse(key) ?? names.indexOf(name);

    if (i < 0 ||
        i >= names.length ||
        (['collector', 'base', 'emitter'].contains(key) &&
            !['npn', 'pnp'].contains(type)) ||
        (key == 'anode' && type == 'potentiometer')) {
      throw FormatException('Choose a pin on $id · ${names.join(" / ")}.');
    }
    return '$id:$i';
  }

  void connect(String a, String b) {
    final left = node(a), right = node(b);

    if (left.contains(b)) {
      throw const FormatException('Those pins already share a node.');
    }
    bool merges(String x, String y) =>
        left.contains(x) && right.contains(y) ||
        left.contains(y) && right.contains(x);
    for (final p in parts) {
      final id = p['id'], type = p['type'];

      if (type == 'ground') continue;

      if (merges('$id:0', '$id:1')) {
        throw FormatException('That wire would bypass $id.');
      }
      if (['npn', 'pnp'].contains(type) && merges('$id:1', '$id:2')) {
        throw FormatException(
          'That would short the base to the emitter of $id.',
        );
      }
    }
    if (wires.length >= 512) throw const FormatException('Wire limit reached.');
    wires.add({'from': a, 'to': b});
  }

}

// In the engine Q:0, Q:1, Q:2 mean collector, emitter and base respectively.
Data transistorStage(
  String type,
  double volts,
  double beta,
  double ma,
  bool switching,
  bool led,
) {
  final high = type == 'pnp';
  final p = buildDesign('series', volts, [], 0);
  p['title'] =
      '${type.toUpperCase()} · ${switching ? "Switch" : "Common emitter"}';
  final parts = componentsOf(p), wires = wiresOf(p);
  wires.removeLast();
  parts.first['rotation'] = 90;
  parts.first['y'] = 205;
  parts[1]['y'] = 860;
  void add(String id, String kind, num value, int x, int y, int angle) {
    parts.add({
      'id': id,
      'label': id,
      'type': kind,
      'value': value,
      'x': x,
      'y': y,
      'rotation': angle,
    });
  }

  void link(String a, String b) => wires.add({'from': a, 'to': b});
  final drive = high ? 'G1:0' : 'V1:0', returnPin = high ? 'V1:0' : 'G1:0';
  final amps = ma / 1000;
  final baseCurrent = amps / (switching ? 10 : beta);
  final loadDrop = switching ? volts - (led ? 2.0 : 0) - .15 : volts / 2;
  add('Q1', type, beta, high ? 556 : 880, high ? 307 : 660, high ? 180 : 0);
  add(
    'R1',
    'resistor',
    loadDrop / amps,
    high ? 532 : 904,
    high ? 690 : 280,
    90,
  );
  add(
    'R2',
    'resistor',
    (volts - .67) / baseCurrent,
    high ? 850 : 610,
    switching ? (high ? 307 : 660) : 460,
    switching ? 0 : 90,
  );
  link('Q1:1', returnPin);
  link('Q1:2', high ? 'R2:0' : 'R2:1');
  final input = high ? 'R2:1' : 'R2:0';

  if (switching) {
    add('S1', 'switch', 1, high ? 1070 : 410, high ? 535 : 395, 90);
    link(input, high ? 'S1:0' : 'S1:1');
    link(high ? 'S1:1' : 'S1:0', drive);
  } else {
    link(input, drive);
  }
  link(high ? 'R1:1' : 'R1:0', drive);
  final load = high ? 'R1:0' : 'R1:1';

  if (led) {
    add('LED1', 'led', 2, high ? 532 : 904, high ? 505 : 465, 90);

    link(load, high ? 'LED1:1' : 'LED1:0');
    link('Q1:0', high ? 'LED1:0' : 'LED1:1');
  } else {
    link(load, 'Q1:0');
  }
  return p;
}

extension SmartWiring on CircuitEdit {
  // Only restore connections that agree with the requested topology.
  Future<Proposal?> completeStage(Call call) async {
    final qs = parts.where((p) => ['npn', 'pnp'].contains(p['type']));

    if (qs.length != 1) return null;
    final led = parts.any((p) => p['type'] == 'led');
    final sw = parts.any((p) => p['type'] == 'switch');
    final model = transistorStage(qs.single['type'], 5, 100, 5, sw, led);
    final auto = has(
      'auto wire|autowire|auto-wire|wire everything|connect everything|wire it up',
    );

    if (!auto && project['title'] != model['title']) return null;

    if (led && !sw ||
        parts.length != componentsOf(model).length ||
        componentsOf(model).any(
          (c) =>
              !parts.any((p) => p['id'] == c['id'] && p['type'] == c['type']),
        )) {
      return auto
          ? Proposal(
              'For auto wiring use Q1, V1, G1, R1 load and R2 base. Add S1 for a switch and '
              'optionally LED1.',
            )
          : null;
    }
    final reference = Wiring(model), actual = Wiring(project);

    for (final w in wires) {
      if (!reference.node(w['from']).contains(w['to'])) {
        return Proposal(
          'Existing wire ${w["from"]} ↔ ${w["to"]} conflicts with this stage. Check it first.',
        );
      }
    }
    final before = wires.length;

    for (final w in wiresOf(model)) {
      if (!actual.node(w['from']).contains(w['to'])) {
        actual.connect(w['from'], w['to']);
      }
    }
    if (wires.length == before) {
      return Proposal('All stage pins are connected. Try “read Q1”.');
    }
    final review = (await call({'op': 'review', 'project': project}))['result'];

    if (review['valid'] != true) {
      return Proposal('Wiring failed the DC check. ${review["message"]}');
    }
    final row = (review['frame']['components'] as List).firstWhere(
      (r) => r['id'] == 'Q1',
    );

    return Proposal(
      'Added ${wires.length - before} wire(s) · Q1 ${row["state"]}\nR1 load · R2 base · '
      'IC ${engineering(row["collectorCurrent"], "A")}',
      project,
      !auto,
      true,
      'Q1',
    );
  }

  Future<Proposal?> wiringRequest(Call call) async {
    final connect = RegExp(
      r'^(?:please )?(connect|join|link|wire|disconnect|unlink|reconnect)\s+(.+)$',
    ).firstMatch(text);
    final build =
        has('npn|pnp') &&
        has(
          'build|design|create|make|generate|draw|circuit|common emitter|switch|driver|amplifier',
        );
    final restore = RegExp(
      r'^(?:please )?(?:fix it|fix|repair|repair it|auto wire|autowire|auto-wire|wire '
      r'everything|connect everything|wire it up)[.!]?$',
    ).hasMatch(text);

    if (!restore && !build && connect == null) return null;

    if (has(
      "not|never|dont|don't|don’t|without|how|why|cancel|avoid|except|undo",
    )) {
      return Proposal('Nothing changed.');
    }
    try {
      if (restore) return await completeStage(call);

      if (build) {
        if (has('npn') && has('pnp') ||
            has(
              'darlington|bridge|follower|oscillator|pair|feedback|push|pull|common base|'
              'common collector|two|dual|gain|ac|multistage|divider',
            ) ||
            RegExp(r'\d\s*(?:k|ohm|a|w)\b').hasMatch(text)) {
          return Proposal(
            'Choose one NPN or PNP DC bias stage or LED switch. For custom circuits, name '
            'the pins to wire.',
          );
        }
        double read(String pattern, double fallback) {
          final hits = RegExp(pattern).allMatches(text);
          if (hits.length > 1) {
            throw const FormatException(
              'Give one supply, one target current and one beta.',
            );
          }
          return hits.isEmpty ? fallback : double.parse(hits.single[1]!);
        }

        final v = read(r'(-?\d*\.?\d+)\s*(?:v|volts?)\b', 5);
        final ma = read(r'(-?\d*\.?\d+)\s*(?:ma|milliamps?)\b', 5);
        final beta = read(r'(?:beta|β|hfe)\s*=?\s*(-?\d*\.?\d+)', 100);
        final led = has('led'), sw = led || has('switch|driver');
        if (v < 3.3 ||
            v > 24 ||
            ma < .1 ||
            ma > 50 ||
            beta < 20 ||
            beta > 500) {
          return Proposal(
            'Use 3.3–24 V, 0.1–50 mA and β 20–500 for this design.',
          );
        }
        final type = has('npn') ? 'npn' : 'pnp';
        final p = transistorStage(type, v, beta, ma, sw, led);
        final result = (await call({'op': 'review', 'project': p}))['result'];
        if (result['valid'] != true) {
          return Proposal('DC check failed. ${result["message"]}');
        }
        final row = (result['frame']['components'] as List).firstWhere(
          (r) => r['id'] == 'Q1',
        );
        final num ic = row['collectorCurrent'];
        if ((type == 'npn' ? ic : -ic) <= 0 ||
            row['state'] != (sw ? 'Saturation' : 'Active') ||
            (ic.abs() * 1000 - ma).abs() > ma * .15) {
          return Proposal(
            'The bias missed the target. Try another supply or current.',
          );
        }
        return Proposal(
          '${p["title"]} · ${row["state"]} · IC ${engineering(ic.abs(), "A")}\nR1 load · '
          'R2 base · emitter to ${type == "npn" ? "ground" : "V+"}',
          p,
          false,
          true,
          'Q1',
        );
      }
      final ends = connect![2]!
          .replaceFirst(RegExp(r'^between '), '')
          .replaceFirst(RegExp(r'[.!?]+$'), '')
          .split(RegExp(r'\s+(?:to|from|and|with|onto)\s+'));
      if (ends.length != 2) {
        return Proposal(
          'Name two endpoints, e.g. connect Q1 emitter to ground.',
        );
      }
      final graph = Wiring(project);
      final a = graph.resolve(ends.first), b = graph.resolve(ends.last);

      if (connect[1] == 'disconnect' || connect[1] == 'unlink') {
        final before = wires.length;
        wires.removeWhere(
          (w) => a != b && {w['from'], w['to']}.containsAll([a, b]),
        );
        if (before == wires.length) {
          return Proposal('No direct wire between $a and $b.');
        }
        return await finish('Removed $a ↔ $b', a.split(':').first, call);
      }
      graph.connect(a, b);
      final label = 'Connected $a ↔ $b';
      final result = (await call({
        'op': 'review',
        'project': project,
      }))['result'];

      if (result['valid'] == true) {
        return Proposal(
          '$label · DC verified',
          project,
          false,
          true,
          a.split(':').first,
        );
      }
      if (result['exception'] == 'OpenTerminal' ||
          !parts.any((p) => p['type'] == 'ground')) {
        return Proposal(
          '$label · incomplete\n${inspectCircuit(project)?.description ?? result["message"]}',
          project,
          false,
          false,
          a.split(':').first,
        );
      }
      return Proposal('Connection blocked. ${result["message"]}');
    } on FormatException catch (e) {
      return Proposal(e.message);
    } catch (e) {
      return Proposal('No changes made. $e');
    }
  }

}
