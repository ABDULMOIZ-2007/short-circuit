import 'diagnosis.dart';
import 'project_view.dart';

part 'edit_commands.dart';
part 'wiring.dart';

typedef Data = Map<String, dynamic>;
typedef Call = Future<Data> Function(Data);

class Proposal {
  final String text;
  final Data? project;
  final bool repaired;
  final bool runAfter;
  final String? focus;
  String? followUp;

  Proposal.follow(this.text, this.followUp)
    : project = null,
      repaired = false,
      runAfter = false,
      focus = null;

  Proposal(
    this.text, [
    this.project,
    this.repaired = false,
    this.runAfter = true,
    this.focus,
  ]);
}

// Nearest-example classifier over character trigrams. No network or model download.
class IntentModel {
  static const examples = {
    'parallel': [
      'parallel branches',
      'parallel',
      'branches',
      'separate paths',
      'each branch',
    ],
    'series': ['series', 'in series', 'single loop'],
    'divider': [
      'divider',
      'divide voltage',
      'step down',
      'voltage divider',
      'reduce voltage',
    ],
    'rc': ['time constant', 'rc', 'charging', 'capacitor'],
    'led': ['led', 'light emitting diode', 'forward drop'],
    'check': ['check', 'fault', 'diagnose', 'troubleshoot', 'why is it broken'],
    'explain': ['why', 'explain', 'show current', 'power', 'readings'],
  };

  Set<String> grams(String s) {
    s = '  $s  ';

    return {for (int i = 0; i + 2 < s.length; i++) s.substring(i, i + 3)};
  }

  String predict(String s) {
    final words = s
        .replaceAll(RegExp('[^a-z ]'), ' ')
        .split(RegExp(r'\s+'))
        .where((w) => w.length >= 2)
        .toList();
    double best = .62;
    String answer = '';

    for (final e in examples.entries) {
      for (final phrase in e.value) {
        final a = grams(phrase);
        for (int i = 0; i < words.length; i++) {
          final b = grams(
            words.skip(i).take(phrase.split(' ').length).join(' '),
          );
          final score = 2 * a.intersection(b).length / (a.length + b.length);
          if (score > best) {
            best = score;
            answer = e.key;
          }
        }
      }
    }
    return answer;
  }

}

List<double> units(String s, String unit) =>
    RegExp(r'(?<![\d.])(\d*\.?\d+)\s*(' + unit + r')\b').allMatches(s).map((m) {
      final u = m[2]!;

      return double.parse(m[1]!) *
          (u.startsWith('k')
              ? 1000
              : u == 'ma' || u == 'ms'
              ? 0.001
              : u == 'ua'
              ? 0.000001
              : 1);
    }).toList();

String freshId() => 'p-${DateTime.now().microsecondsSinceEpoch}';

Data buildDesign(String mode, double v, List values, double drop) {
  final parts = <Data>[], wires = <Data>[];
  void add(String id, String type, num value, int x, int y, int rotation) =>
      parts.add({
        'id': id,
        'label': id,
        'type': type,
        'value': value,
        'x': x,
        'y': y,
        'rotation': rotation,
      });
  void wire(String a, String b) => wires.add({'from': a, 'to': b});
  add('V1', 'voltage', v, 220, 360, 90);
  add('G1', 'ground', 0, 220, 540, 0);
  wire('V1:1', 'G1:0');

  if (mode == 'led') values = [...values, drop];
  var last = 'V1:0';

  for (int i = 0; i < values.length; i++) {
    final type = i == 1 && mode == 'rc'
        ? 'capacitor'
        : i == 1 && mode == 'led'
        ? 'led'
        : 'resistor';
    final id = type == 'resistor'
        ? 'R${i + 1}'
        : type == 'led'
        ? 'LED1'
        : 'C1';
    final parallel = mode == 'parallel',
        vertical = parallel || i == values.length - 1;
    add(
      id,
      type,
      values[i] as num,
      460 + i * 240,
      vertical ? 360 : 180,
      vertical ? 90 : 0,
    );
    wire(last, '$id:0');

    if (parallel) wire('$id:1', i == 0 ? 'G1:0' : 'R$i:1');
    last = '$id:${parallel ? 0 : 1}';
  }
  if (mode != 'parallel') wire(last, 'G1:0');

  return {
    'schema': 1,
    'id': freshId(),
    'title': '${mode.toUpperCase()} · ${engineering(v, "V")}',
    'components': parts,
    'wires': wires,
  };
}

Future<Proposal> ask(String raw, Data original, Call call) async {
  final editProposal = await CircuitEdit(original, null, raw).parse(call);

  if (editProposal != null) return editProposal;
  var s = raw
      .toLowerCase()
      .replaceAll('ω', 'ohm')
      .replaceAll(RegExp('[µμ]'), 'u')
      .replaceAll(
        RegExp(r'\bmilli\s*amp(?:ere)?s?\b|(?<=\d)milliamps?\b'),
        'ma',
      )
      .replaceAll(RegExp(r'microamps?\b'), 'ua')
      .replaceAll(RegExp(r'volts?\b'), 'v')
      .replaceAll(RegExp(r'\bamps?\b'), 'a')
      .replaceAll(RegExp(r'kilo\s*ohms?\b'), 'kohm')
      .replaceAll(
        RegExp(r'\b(?:paralel|parrallel|parralel|parellel)\b'),
        'parallel',
      )
      .replaceAll(RegExp(r'\b(?:brach|brances|branchs)\b'), 'branch')
      .replaceAll(RegExp(r'\b(?:battery|supply)\b'), 'source')
      .replaceAll(
        RegExp(r'\b(?:resistor|resistance)\s*(?=\d+\b(?!\s*(?:ohm|k|ma|v)))'),
        'r',
      )
      .replaceAllMapped(
        RegExp(r'\b(r)\s+(?=\d+\b(?!\s*(?:ohm|k|ma|v)))'),
        (m) => m[1]!,
      )
      .replaceAll(RegExp(r'[,!?;:]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  const numbers = [
    'zero',
    'one',
    'two',
    'three',
    'four',
    'five',
    'six',
    'seven',
    'eight',
    'nine',
    'ten',
    'eleven',
    'twelve',
  ];
  s = s.replaceAllMapped(
    RegExp(r'\b(' + numbers.join('|') + r')\b'),
    (m) => numbers.indexOf(m[0]!).toString(),
  );
  bool has(String pattern) => RegExp('\\b(?:$pattern)\\b').hasMatch(s);
  s = s.replaceAllMapped(
    RegExp(r'\b(?:resistor|r)\s+(\d+)\b(?!\s*(?:ohm|k|ma|v))'),
    (m) => 'r${m[1]}',
  );
  final repair = has(
    'fix|fixx|repair|correct it|correct this|resolve|mend|restore|reconnect|rectify|sort '
    'out|make it work|get it working|fixit',
  );
  final blocked = has(
    "don’t|don't|dont|do not|never|no changes|without|not yet|no|stop|later|just tell|"
    "undo|cancel|how|would|should|explain|what|why|which|if|not",
  );
  final diagnostic = has(
    "faults?|faulty|broken|wrong|issues?|errors?|troubleshoot|debug|diagnos(e|is|tics?)|"
    "problems?|check|inspect|scan|shorted|short circuit|not working|doesn.t work|no current|"
    "isn.t working|not flowing|won.t work|find the mistake|what.s up|not running|not "
    "getting|doesnt work|isnt working",
  );

  if (repair || diagnostic) {
    final finding = inspectCircuit(original);

    if (finding != null) {
      final next = finding.repair;

      if (next == null) return Proposal(finding.description);
      final target = RegExp(r'\b(?:r|v|g|led|c|l|sw)\d+\b').allMatches(s);
      final unknown = s
          .replaceAll(RegExp(r'[^a-z0-9 ]'), ' ')
          .split(' ')
          .any(
            (w) =>
                w.isNotEmpty &&
                w != finding.id.toLowerCase() &&
                !'fix fixx fixit repair resolve correct mend restore reconnect rectify sort '
                 'out make work get working please pls plz now can could you just go ahead '
                 'and do help me bro hey this that it the my circuit wiring issue problem '
                 'fault short error automatically for detected connection wire missing '
                 'ground supply resistor'
                    .split(' ')
                    .contains(w),
          );
      final other = target.any((x) => x[0] != finding.id.toLowerCase());

      if (!repair ||
          blocked ||
          unknown ||
          other ||
          has(
            'instead|except|only if|unless|and then|also|set|change|remove|delete|move',
          )) {
        return Proposal(
          '${finding.description}\nSuggested fix: ${finding.action}. No changes made.',
        );
      }
      final remaining = inspectCircuit(next);

      if (remaining != null && !remaining.description.contains('is open.')) {
        return Proposal(
          'No changes made. The proposed fix would leave another issue. ${remaining.description}',
        );
      }
      try {
        final data = await call({'op': 'simulate', 'project': next});
        if (data['result'] is! Data) throw StateError('No DC solution.');
        if (finding.confirm) {
          return Proposal(
            '${finding.action}? Review the proposed change.',
            next,
          );
        }
        return Proposal('${finding.action}. DC check passed.', next, true);
      } catch (e) {
        return Proposal('No changes made. The repair failed the DC check. $e');
      }
    }
    try {
      await call({'op': 'simulate', 'project': original});
    } catch (e) {
      return Proposal('DC check failed. $e No unique repair found.');
    }
    if (repair) {
      return Proposal('No supported wiring fault found. Nothing changed.');
    }
  }
  if (has("don't|don’t|dont|do not|never|cancel|undo|without changing")) {
    return Proposal('No changes made.');
  }
  if (RegExp(r'-\s*\d').hasMatch(s)) {
    return Proposal('Use positive design values.');
  }
  final vs = units(s, 'v'),
      amps = units(s, 'ma|ua|a'),
      rs = units(s, 'kohms?|ohms?|k'),
      secs = units(s, 'ms|s|seconds?');
  final p = copyProject(original);
  final parts = componentsOf(p);
  final branch = RegExp(r'\b(?:branch\s*|r)(\d+)\b').firstMatch(s);

  if (branch != null &&
      has('double|halve|half|twice') &&
      has('current|branch')) {
    final n = int.parse(branch[1]!);
    final id = 'R$n';
    final c = parts
        .where((x) => x['id'] == id && x['type'] == 'resistor')
        .firstOrNull;
    if (c == null) return Proposal('Choose an existing resistor branch.');
    Future<num> read() async {
      final frame = (await call({'op': 'simulate', 'project': p}))['result'];

      return (frame['components'] as List).firstWhere(
            (x) => x['id'] == id,
          )['current']
          as num;
    }

    final old = await read();
    final ratio = has('double|twice') ? 2.0 : .5;
    c['value'] = c['value'] / ratio;
    final changed = await read();

    if (old.abs() < 1e-12 || (changed - old * ratio).abs() > old.abs() * 1e-5) {
      return Proposal(
        'The branch voltage changes with the load. Try a resistor directly across a voltage source.',
      );
    }
    return Proposal(
      '$id at fixed voltage · I = V/R\n${engineering(old, "A")} → '
      '${engineering(changed, "A")} with ${componentValue(c)}',
      p,
    );
  }
  final labels = RegExp(
    r'\b(?:r|v)\d+\b',
  ).allMatches(s).map((m) => m[0]!).toSet();
  final command = RegExp(
    r'\b(set|change|make|double|halve|replace|adjust|update|increase|reduce|switch)\b',
  ).firstMatch(s);

  if (labels.length > 1 && command != null) {
    return Proposal('Change one component at a time.');
  }
  if ((labels.isNotEmpty &&
          (command != null || rs.isNotEmpty || vs.isNotEmpty)) ||
      (has('source') &&
          command != null &&
          vs.length <= 1 &&
          amps.isEmpty &&
          !has('series|parallel|divider|led|rc'))) {
    final id = labels.firstOrNull ?? 'source';

    if (id == 'source' &&
        parts.where((x) => x['type'] == 'voltage').length != 1) {
      return Proposal('Which voltage source? Give its label.');
    }
    if (rs.length + vs.length > 1 || amps.isNotEmpty || has('by|from')) {
      return Proposal('Give one final value with its unit.');
    }
    final c = parts
        .where(
          (x) =>
              x['id'].toString().toLowerCase() == id ||
              x['label'].toString().toLowerCase() == id ||
              (['source', 'battery'].contains(id) && x['type'] == 'voltage'),
        )
        .firstOrNull;
    if (c == null) {
      return Proposal('Select an existing resistor or source by label.');
    }
    final old = c['value'] as num;
    final value = command?[1] == 'double'
        ? old * 2
        : command?[1] == 'halve'
        ? old / 2
        : (c['type'] == 'voltage' ? vs : rs).firstOrNull;
    if (value == null || value <= 0) {
      return Proposal('Try “Set R1 to 2.2 kΩ” or “Set V1 to 9 V”.');
    }
    c['value'] = value;
    await call({'op': 'simulate', 'project': p});

    return Proposal(
      "${c['label']}   $old → $value ${componentUnits[c['type']]}",
      p,
    );
  }
  var mode = IntentModel().predict(s);

  if (has('parallel|branches|branch|paths') && !has('series')) {
    mode = 'parallel';
  }
  if (has('series')) mode = 'series';

  if (has('divider|divide|step down|reduce voltage')) mode = 'divider';

  if (has('led')) mode = 'led';

  if (has('rc')) mode = 'rc';

  if (diagnostic || s.contains('why') || s.contains('explain')) {
    mode = 'explain';
  }
  if (mode == 'check' || mode == 'explain') {
    if (!parts.any((x) => x['type'] == 'ground')) {
      return Proposal(
        'Add a ground to the source return so every voltage has a reference.',
      );
    }
    final frame =
        (await call({'op': 'simulate', 'project': p}))['result'] as Data;
    final lines = <String>[];

    for (final row in (frame['components'] as List).cast<Data>()) {
      final power = row['power'] as num;
      final current = row['current'] as num;

      if (row['type'] == 'resistor') {
        final r = parts.firstWhere((x) => x['id'] == row['id'])['value'] as num;
        lines.add(
          "${row['label']}   ${engineering(row['voltage'], 'V')} ÷ ${engineering(r, 'Ω')} "
          "= ${engineering(current, 'A')}\nP = VI = "
          "${engineering(power, 'W')}${current.abs() < 1e-10 ? ' · no current, check the return path' : ''}",
        );
      }
    }
    return Proposal(
      [
        'DC solution found. Parallel paths share voltage. At the same voltage, higher '
        'resistance means lower current.',
        ...lines,
      ].join('\n\n'),
    );
  }
  if (mode == '' && vs.length == 2) mode = 'divider';

  if (mode == '' && vs.length == 1 && amps.length == 1) mode = 'series';

  if (vs.isEmpty || mode == '') {
    return Proposal(
      'Include a supply in V and the target. Try “12 V to 5 V divider”.',
    );
  }
  if (vs.length == 2 &&
      (mode == 'divider' || mode == 'led') &&
      vs.first < vs.last) {
    if (RegExp(r'\d\s*v\s+to\s+\d').hasMatch(s)) {
      return Proposal('A passive circuit needs a higher input voltage.');
    }
    final high = vs.last;
    vs[1] = vs.first;
    vs[0] = high;
  }
  final v = vs.first;
  final q = <String, dynamic>{'op': 'design', 'supply': v, 'mode': mode};

  if (mode == 'parallel' || mode == 'series') {
    final n =
        RegExp(
          r'\b(\d+|one|two|three|four|five|six)\s+(?:parallel |series )?(?:branch|resistor|path)',
        ).firstMatch(s)?[1] ??
        RegExp(
          r'\b(?:branches|paths|resistors)\s+(?:of |are |= )?(\d+)\b(?!\s*(?:v|ma|a|ua)\b)',
        ).firstMatch(s)?[1];
    final count = n == null
        ? (amps.length > 1
              ? amps.length
              : mode == 'parallel'
              ? 2
              : 1)
        : int.tryParse(n) ??
              ['', 'one', 'two', 'three', 'four', 'five', 'six'].indexOf(n);
    if (count < 1 ||
        count > 12 ||
        amps.isEmpty ||
        amps.length > 1 && (amps.length != count || mode == 'series')) {
      return Proposal(
        'Specify 1–12 resistors and a current in mA for each path.',
      );
    }
    if (mode == 'parallel' &&
        count > 1 &&
        amps.length == 1 &&
        !RegExp(
          r'each|per branch|per path|in every|in both|apiece|individually|total|combined|'
          r'altogether|overall',
        ).hasMatch(s)) {
      return Proposal(
        'Is that current per branch or total? Add “each” or “total” to the request.',
      );
    }
    q['currents'] = amps.length > 1
        ? amps
        : List.filled(
            count,
            amps.first /
                (mode == 'parallel' && has('total|combined|altogether|overall')
                    ? count
                    : 1),
          );
  } else if (mode == 'divider') {
    if (vs.length != 2) {
      return Proposal('Give input then output, e.g. 12 V to 5 V.');
    }
    q['target'] = vs.last;
  } else if (mode == 'rc') {
    if (rs.isEmpty || secs.isEmpty) {
      return Proposal('Try “5 V RC, 10 kΩ, 1 s time constant”.');
    }
    q.addAll({'seconds': secs.first, 'resistance': rs.first});
  } else if (mode == 'led') {
    if (vs.length != 2 || amps.length != 1) {
      return Proposal(
        'Specify supply, LED drop and current, e.g. 9 V LED 2 V 15 mA.',
      );
    }
    q.addAll({'drop': vs.last, 'current': amps.first});
  }
  final d = (await call(q))['result'] as Data;
  final circuit = buildDesign(mode, v, d['values'], vs.last);
  final frame =
      (await call({'op': 'simulate', 'project': circuit}))['result'] as Data;
  final lines = <String>[
    switch (mode) {
      'divider' =>
        "Unloaded E24 divider • Vout = Vin × R2 / (R1 + "
        "R2)\n${engineering(d['output'], 'V')} · "
        "${(d['errorPercent'] as num).toStringAsFixed(3)}% nominal error",
      'rc' => 'C = τ / R · DC result below is steady state.',
      'led' => 'R = (Vs − Vf) / I · actual current uses the LED model.',
      'series' => 'Each equal resistor = Vs / (I × count)',
      _ => 'Each branch uses R = Vs / I',
    },
  ];

  for (final c in componentsOf(circuit).skip(2)) {
    final row = (frame['components'] as List).firstWhere(
      (r) => r['id'] == c['id'],
    );
    lines.add(
      "${c['label']}   ${engineering(c['value'], componentUnits[c['type']]!)}   ·   "
      "${engineering(row['current'], 'A')}",
    );
  }
  if (mode == 'parallel' || mode == 'series') {
    final i = (frame['components'] as List).first['current'].abs() as num;
    lines.add(
      'Supply current ${engineering(i, "A")} · Equivalent resistance ${engineering(v / i, "Ω")}',
    );
  }
  return Proposal(lines.join('\n'), circuit);
}
