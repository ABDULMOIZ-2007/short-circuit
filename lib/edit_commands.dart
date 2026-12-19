part of 'assistant.dart';

// One edit per preview. Work on a copy so Cancel never mutates the drawing.
class CircuitEdit {
  final Data project;
  final String? selected;
  final String text;

  CircuitEdit(Data original, this.selected, String raw)
    : project = copyProject(original),
      text = raw
          .replaceAll(RegExp(r'M\s*(?:Ω|ohms?)\b|MΩ|M\b'), 'megohm')
          .toLowerCase()
          .replaceAll('ω', 'ohm')
          .replaceAll(RegExp(r'kilo\s*ohms?'), 'kohm')
          .replaceAll(RegExp(r'\bcap\b'), 'capacitor')
          .replaceAllMapped(
            RegExp(
              r'\b(resistor|capacitor|inductor|r|v|c|l) (one|two|three|four|five|six)\b',
            ),
            (m) =>
                "${m[1]![0]}${['', 'one', 'two', 'three', 'four', 'five', 'six'].indexOf(m[2]!)}",
          )
          .replaceAll(RegExp('[µμ]'), 'u')
          .replaceAll(
            RegExp(
              r'\b(?:resistor|resistance)\s+(?=\d+\b(?!\s*(?:ohm|k|v|\.)))',
            ),
            'r',
          )
          .replaceAll(
            RegExp(r'\b(?:battery|voltage source|power supply)\b'),
            'voltage',
          )
          .replaceAll(RegExp(r'\bcurrent source\b'), 'current')
          .replaceAll(RegExp(r'\b(?:zener diode|zd)\b'), 'zener')
          .replaceAll(RegExp(r'\b(?:gnd|earth)\b'), 'ground')
          .replaceAll(RegExp(r'\bpot\b'), 'potentiometer')
          .replaceAll(RegExp(r'\b(?:paralel|parrallel)\b'), 'parallel')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();

  List<Data> get parts => componentsOf(project);

  List<Data> get wires => wiresOf(project);

  bool has(String pattern) => RegExp('\\b(?:$pattern)\\b').hasMatch(text);

  String fresh(String type) {
    final prefix = componentPrefixes[type];
    var i = 1;
    while (parts.any((c) => c['id'] == '$prefix$i')) {
      i++;
    }
    return '$prefix$i';
  }

  void wire(String a, String b) {
    if (a == b || wires.any((w) => {w['from'], w['to']}.containsAll([a, b]))) {
      return;
    }
    wires.add({'from': a, 'to': b});
  }

  void renamePin(String a, String b) {
    for (final w in wires) {
      for (final side in ['from', 'to']) {
        if (w[side] == a) w[side] = b;
      }
    }
  }

  // Keep other wires on each junction connected, without shorting the two ends.
  void remove(Data target) {
    for (var i = 0; i < pinCount(target['type']); i++) {
      final pin = "${target['id']}:$i";
      final others = <String>{};
      wires.removeWhere((w) {
        if (w['from'] == pin) {
          others.add(w['to']);
          return true;
        }
        if (w['to'] == pin) {
          others.add(w['from']);
          return true;
        }
        return false;
      });

      for (final other in others.skip(1)) {
        wire(others.first, other);
      }
    }
    parts.remove(target);
  }

  (num, num)? space(Data? anchor, bool parallel) {
    final origin = anchor ?? parts.lastOrNull;
    final num x = origin?['x'] ?? 240, y = origin?['y'] ?? 300;
    final vertical = (origin?['rotation'] ?? 0) % 180 != 0;

    for (var r = 1; r <= 12; r++) {
      for (final sign in [1, -1]) {
        for (int shift = -r + 1; shift < r; shift++) {
          final dx = vertical == parallel ? sign * r : shift;
          final dy = vertical == parallel ? shift : sign * r;
          final a = x + dx * 192, b = y + dy * 192;
          if (!parts.any(
            (c) => (c['x'] - a).abs() < 150 && (c['y'] - b).abs() < 130,
          )) {
            return (a, b);
          }
        }
      }
    }
    return null;
  }

  num? readValue(String type, String body) {
    if (type == 'switch') {
      if (has('on|closed|close')) return 1;

      if (has('off|open')) return 0;
    }
    final hits = RegExp(
      r'(?<![a-z0-9.])(-?\d*\.?\d+)\s*([a-z]*)',
    ).allMatches(body).toList();

    if (hits.isEmpty) return null;

    if (hits.length > 1) {
      throw const FormatException('Give one value per edit.');
    }
    final hit = hits.single;
    var unit = hit[2]!
        .replaceAll('ohms', 'ohm')
        .replaceAll(RegExp(r'volts?$'), 'v')
        .replaceAll(RegExp(r'amps?$'), 'a');
    if ([
      'please',
      'in',
      'to',
      'across',
      'after',
      'before',
      'with',
      'resistor',
      'instead',
    ].contains(unit)) {
      unit = '';
    }
    if (['k', 'meg'].contains(unit)) unit += 'ohm';
    final base = componentUnits[type]!
        .toLowerCase()
        .replaceAll('ω', 'ohm')
        .replaceAll(RegExp(r'kilo\s*ohms?'), 'kohm')
        .replaceAll(RegExp(r'\bcap\b'), 'capacitor')
        .replaceAllMapped(
          RegExp(
            r'\b(resistor|capacitor|inductor|r|v|c|l) (one|two|three|four|five|six)\b',
          ),
          (m) =>
              "${m[1]![0]}${['', 'one', 'two', 'three', 'four', 'five', 'six'].indexOf(m[2]!)}",
        );
    const scale = {
      '': 1.0,
      'p': 1e-12,
      'n': 1e-9,
      'u': 1e-6,
      'm': .001,
      'k': 1000.0,
      'meg': 1e6,
    };

    if (unit.isNotEmpty && (base.isEmpty || !unit.endsWith(base))) {
      throw FormatException(
        'Use ${componentUnits[type]} for ${componentNames[type]}.',
      );
    }
    final prefix = unit.isEmpty
        ? ''
        : unit.substring(0, unit.length - base.length);
    if (!scale.containsKey(prefix)) {
      throw const FormatException('Use an SI value like 2.2 kΩ or 10 µF.');
    }
    final value = double.parse(hit[1]!) * scale[prefix]!;
    final (lo, hi) = switch (type) {
      'resistor' || 'potentiometer' => (1e-6, 1e12),
      'capacitor' => (1e-12, 1.0),
      'inductor' => (1e-9, 1e6),
      'led' => (.8, 3.6),
      'diode' => (.15, 1.2),
      'zener' => (.5, 200.0),
      'npn' || 'pnp' => (1.0, 1000.0),
      'switch' => (0.0, 1.0),
      'ground' => (0.0, 0.0),
      _ => (-1e6, 1e6),
    };

    if (!value.isFinite ||
        value < lo ||
        value > hi ||
        type == 'switch' && value != 0 && value != 1) {
      throw FormatException(
        'Invalid ${componentNames[type]} value. Range: $lo to $hi ${componentUnits[type]}.',
      );
    }
    return value;
  }

  Future<Proposal?> parse(Call call) async {
    final wiring = await wiringRequest(call);

    if (wiring != null) return wiring;
    final add = has('add|insert|put|place|attach');
    final drop = has('remove|delete|erase|take out|get rid of');
    final swap = has('replace|swap|substitute|turn into');
    final edit = has(
      'change|set|adjust|update|modify|make|open|close|turn on|turn off',
    );

    if (!add && !drop && !swap && !edit) return null;

    if (has(
      "not|never|dont|don't|don’t|without|how|why|what if|cancel|undo|avoid|except|do nothing",
    )) {
      return Proposal('No changes made.');
    }
    if (has('fix|repair|diagnose|troubleshoot|make it work')) return null;

    if ([add, drop, swap].where((v) => v).length > 1 ||
        has(
              'then|also|and|both|all|every|multiple|two|three|four|five|resistors|'
              'capacitors|leds|diodes',
            ) &&
            (add || drop || swap)) {
      return Proposal(
        'Edit one part at a time. Try “Add a 1 kΩ resistor across R1”.',
      );
    }
    if (edit &&
        !add &&
        !swap &&
        !drop &&
        has('series|parallel|divider|branches|rc') &&
        !has('it|this|that')) {
      return null;
    }
    if (text == 'add') {
      return Proposal.follow(
        'What should I add? Try “resistor” or “LED”.',
        'add',
      );
    }
    if (text == 'change' && selected == null) {
      return Proposal.follow('Which part should I change?', 'change');
    }
    final ref = RegExp(r'\b(?:led|rv|zd|[rvclisgdq])\d+\b(?!\.\d)');
    final ids = ref
        .allMatches(text)
        .map((m) => m[0]!.replaceAll(' ', '').toUpperCase())
        .toSet();
    if (ids.length > 1) {
      return Proposal(
        'Name one existing part and describe the new part by type.',
      );
    }
    final id = ids.firstOrNull ?? selected;
    Data? target = parts.where((p) => p['id'] == id).firstOrNull;

    if (ids.isNotEmpty && target == null) {
      return Proposal('${ids.first} is not on this drawing.');
    }
    final body = text.replaceAll(ref, ' ');
    final types = componentNames.keys
        .where((t) => RegExp('\\b$t\\b').hasMatch(body))
        .toList();
    if ((add || swap) &&
        types.isEmpty &&
        RegExp(r'\d\s*(?:k|k?ohms?|megohms?)\b').hasMatch(body)) {
      types.add('resistor');
    }
    if (types.isEmpty && has('source')) types.add('voltage');

    if ((add || swap) &&
        types.isEmpty &&
        RegExp(r'\d\s*[pnum]?f\b').hasMatch(body)) {
      types.add('capacitor');
    }
    if ((add || swap) &&
        types.isEmpty &&
        RegExp(r'\d\s*[num]?h\b').hasMatch(body)) {
      types.add('inductor');
    }
    if (swap &&
        ids.isEmpty &&
        types.length > 1 &&
        !has('it|this|that|selected')) {
      types.sort((a, b) => body.indexOf(a).compareTo(body.indexOf(b)));
      final matches = parts.where((p) => p['type'] == types.first).toList();

      if (target?['type'] != types.first) {
        target = matches.length == 1 ? matches.single : null;
      }
    }
    if (edit &&
        (selected == null || text.contains('make')) &&
        !swap &&
        !add &&
        !drop &&
        ids.isEmpty &&
        !has(
          'it|this|that|switch|voltage|source|resistor|capacitor|inductor|led|current|diode|'
          'zener|potentiometer',
        )) {
      return null;
    }
    if (!add &&
        ids.isEmpty &&
        !has('it|this|that|selected') &&
        types.length == 1 &&
        !swap) {
      final matches = parts.where((c) => c['type'] == types.single).toList();

      if (target?['type'] != types.single) {
        target = matches.length == 1 ? matches.single : null;
      }
    }
    final parallel = has('parallel|across');
    final series = has('series|after|before');

    if (parallel && series) {
      return Proposal('Choose either series or parallel.');
    }
    if ((!add || parallel || series) &&
        target == null &&
        ids.isEmpty &&
        !has('this|it|that')) {
      return Proposal.follow('Which part? Reply with its ID, like R1.', text);
    }
    if ((!add || parallel || series) && target == null) {
      return Proposal('Tap the target part or name it, for example R1.');
    }
    final old = target?['id'] as String?;

    if (drop) {
      if (ids.isEmpty &&
          types.isEmpty &&
          !has('it|this|that|selected') &&
          !has('wire|terminal|connection|pin')) {
        return Proposal.follow('Which part should I remove?', 'remove');
      }
      if (ids.isEmpty && types.isEmpty && !has('it|this|that|selected')) {
        return Proposal(
          'Name the part to remove, or tap it and say “remove it”.',
        );
      }
      if (has('wire|connection|branch|pin|terminal|label') ||
          RegExp(r'\d').hasMatch(body) ||
          types.any((t) => t != target!['type'])) {
        return Proposal(
          'To delete a component, name just that part. Example: “remove R2”.',
        );
      }
      remove(target!);

      return finish(
        'Remove $old and its attached wires. No bypass added.',
        null,
        call,
      );
    }
    if (has('by|increase|decrease|reduce|raise|lower') && edit) {
      return Proposal('Give the final value, e.g. “change R1 to 10 kΩ”.');
    }
    if (types.length > 1 && target != null) types.remove(target['type']);

    if (types.length > 1) return Proposal('Which component type should I use?');
    final type = types.firstOrNull ?? (add ? null : target?['type'] as String?);

    if (type == null) {
      return Proposal(
        'Name the part to add, for example “add an LED after R1”.',
      );
    }
    if (!add &&
        type != target!['type'] &&
        !swap &&
        !RegExp(
          r'\b(?:into|to|with|make it)\s+(?:an?\s+)?' + type + r'\b',
        ).hasMatch(text)) {
      return Proposal('Try “replace $old with a ${componentNames[type]}”.');
    }
    num? value;

    try {
      value = readValue(type, body);
    } on FormatException catch (e) {
      return Proposal(e.message);
    }
    final same = !add && type == target!['type'];

    if (same && value == null) {
      if (swap) {
        return Proposal.follow(
          'Replace $old with which part?',
          'replace $old with',
        );
      }
      return Proposal.follow(
        'Give the new value for $old with its unit.',
        'change $old to',
      );
    }
    if (!add && !same && pinCount(type) != pinCount(target!['type'])) {
      return Proposal(
        'The pin counts differ. Place the new part and wire it manually.',
      );
    }
    if (!add && !same && pinCount(type) == 3) {
      return Proposal(
        'Three-pin parts need different bias or pin functions. Build a new stage or wire '
        'the pins individually.',
      );
    }
    final newId = same ? old! : fresh(type);
    final part = <String, dynamic>{
      'id': newId,
      'type': type,
      'label': newId,
      'value': value ?? componentDefaults[type],
      'rotation': target?['rotation'] ?? 0,
      if (type == 'potentiometer') 'setting': .5,
    };

    if (add) {
      if (parts.length >= 128) {
        return Proposal('This circuit already has 128 components.');
      }
      if (!parallel &&
          !series &&
          (ids.isNotEmpty || has('it|this|that|between|connected'))) {
        if (old == null) {
          return Proposal(
            'Name the part to connect to. Try “add a resistor across R1”.',
          );
        }
        return Proposal.follow(
          'Add ${componentNames[type]} in series or parallel with $old?',
          text,
        );
      }
      if ((parallel || series) &&
          (pinCount(type) != 2 || pinCount(target!['type']) != 2)) {
        return Proposal('Automatic wiring needs two-terminal parts.');
      }
      final pos = space(target, parallel);

      if (pos == null) return Proposal('Move some parts to make room.');
      part.addAll({'x': pos.$1, 'y': pos.$2});
      parts.add(part);

      if (parallel) {
        wire('$old:0', '$newId:0');
        wire('$old:1', '$newId:1');
      } else if (series) {
        final pin = has('before') ? 0 : 1;
        renamePin('$old:$pin', '$newId:$pin');
        wire('$old:$pin', '$newId:${1 - pin}');
      }
      final where = parallel
          ? 'across $old'
          : series
          ? 'in series with $old'
          : 'unwired · connect its pins in Build';
      return finish('Add $newId · ${componentValue(part)} $where', newId, call);
    }
    if (same) {
      final previous = componentValue(target);
      target['value'] = value;

      return finish('$old · $previous → ${componentValue(target)}', old, call);
    }
    part.addAll({'x': target!['x'], 'y': target['y']});
    parts[parts.indexOf(target)] = part;

    for (int i = 0; i < pinCount(type); i++) {
      renamePin('$old:$i', '$newId:$i');
    }
    return finish(
      'Replace $old with $newId · ${componentValue(part)}. Wiring retained.',
      newId,
      call,
    );
  }

  Future<Proposal> finish(String label, String? focus, Call call) async {
    if (wires.length > 512) {
      return Proposal('This edit exceeds the wire limit.');
    }
    final issue = inspectCircuit(project);

    if (issue != null) {
      return Proposal(
        '$label\n${issue.description}',
        project,
        false,
        false,
        focus,
      );
    }
    if (parts.isEmpty) return Proposal(label, project, false, false);

    try {
      final frame = (await call({
        'op': 'simulate',
        'project': project,
      }))['result'];
      final row = (frame['components'] as List)
          .where((r) => r['id'] == focus)
          .firstOrNull;
      if (row != null) {
        label +=
            '\n${engineering(row["voltage"], "V")}  ·  ${engineering(row["current"], "A")}';
      }
      return Proposal(label, project, false, true, focus);
    } catch (e) {
      return Proposal('Edit blocked by the DC check. $e');
    }
  }

}
