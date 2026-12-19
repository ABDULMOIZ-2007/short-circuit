import 'project_view.dart';
import 'component_editor.dart' show validateComponentValue;

typedef CircuitData = Map<String, dynamic>;

class Finding {
  final String id, description;
  final bool confirm;
  final int? wire;
  final String? action;
  final CircuitData? repair;

  Finding(
    this.id,
    this.description, {
    this.wire,
    this.action,
    this.repair,
    this.confirm = false,
  });
}

// Only wires and ground symbols join ideal DC nodes. A resistor never joins nets.
Finding? inspectCircuit(CircuitData project) {
  final parts = componentsOf(project), wires = wiresOf(project);

  if (parts.isEmpty) return null;

  for (final c in parts) {
    if (c['value'] is! num) {
      return Finding(c['id'], 'Missing value. Edit this part before running.');
    }
    final message = validateComponentValue(
      c['type'],
      (c['value'] as num).toDouble(),
    );

    if (message != null) {
      return Finding(c['id'], "${c['id']} has an invalid value. $message");
    }
  }
  final parent = <String, String>{};
  String root(String pin) {
    while (parent.containsKey(pin)) {
      pin = parent[pin]!;
    }
    return pin;
  }

  void join(String a, String b) {
    final x = root(a), y = root(b);

    if (x != y) parent[x] = y;
  }

  final used = <String>{};

  for (final w in wires) {
    join(w['from'], w['to']);
    used.addAll([w['from'], w['to']]);
  }
  final grounds = parts.where((c) => c['type'] == 'ground').toList();

  for (final g in grounds) {
    join("${g['id']}:0", 'ground');
  }
  final sources = parts.where((c) => c['type'] == 'voltage').toList();
  final source = sources.length == 1 ? sources.single : null;
  final simple =
      source != null &&
      parts.every((c) => ['ground', 'voltage', 'resistor'].contains(c['type']));
  final loose = <String>[];

  for (final c in parts) {
    final String id = c['id'], type = c['type'];

    for (var i = 0; i < pinCount(type); i++) {
      if (!used.contains('$id:$i') &&
          type != 'ground' &&
          type != 'potentiometer') {
        loose.add('$id:$i');
      }
    }
  }
  Finding? indirect;

  for (final c in [
    ...sources,
    ...parts.where((c) => c['type'] == 'resistor'),
  ]) {
    final String id = c['id'];

    if (root('$id:0') != root('$id:1')) continue;
    final index = wires.indexWhere(
      (w) => {w['from'], w['to']}.containsAll(['$id:0', '$id:1']),
    );
    final problem = c['type'] == 'voltage'
        ? '$id is shorted. Both source pins share one node.'
        : '$id is bypassed. Both pins have the same voltage.';
    if (index < 0) {
      indirect ??= Finding(
        id,
        '$problem Trace the alternate wire path. Several connections could be responsible.',
      );
      continue;
    }
    final next = copyProject(project);
    wiresOf(next).removeAt(index);

    return Finding(
      id,
      problem,
      wire: index,
      action: 'Remove the wire across $id',
      repair: next,
    );
  }
  if (indirect != null) return indirect;

  if (grounds.isEmpty || !grounds.any((g) => used.contains("${g['id']}:0"))) {
    if (source == null || grounds.length > 1) {
      return Finding(
        grounds.firstOrNull?['id'] ?? '',
        'Missing ground reference. Choose a return node for ground.',
      );
    }
    final next = copyProject(project);
    final String sid = source['id'];
    final g = grounds.firstOrNull;
    var id = g?['id'] ?? 'G1';

    if (g == null) {
      for (var i = 2; parts.any((c) => c['id'] == id); i++) {
        id = 'G$i';
      }
      final x = source['x'] as num, y = source['y'] as num;
      final options = [
        for (final dy in [160, -160, 320, -320])
          for (final dx in [0, 180, -180]) (x + dx, y + dy),
      ];
      final pos = options
          .where(
            (v) => !parts.any(
              (c) => (c['x'] - v.$1).abs() < 125 && (c['y'] - v.$2).abs() < 125,
            ),
          )
          .firstOrNull;
      if (pos == null) {
        return Finding(
          sid,
          'Add ground at $sid:1. Move nearby parts to make space.',
        );
      }
      componentsOf(next).add({
        'id': id,
        'label': id,
        'type': 'ground',
        'value': 0,
        'x': pos.$1,
        'y': pos.$2,
        'rotation': 0,
      });
    }
    wiresOf(next).add({'from': '$sid:1', 'to': '$id:0'});

    return Finding(
      sid,
      'Missing ground reference at the supply.',
      action: 'Connect $id to $sid:1 (negative)',
      repair: next,
    );
  }
  if (loose.isNotEmpty) {
    final id = loose.first.split(':').first;
    final problem = 'Unconnected pins: ${loose.join(', ')}.';
    String? target;

    if (simple && loose.length == 2 && !loose.last.startsWith('$id:')) {
      target = loose.last;
    }
    if (simple &&
        loose.length == 1 &&
        root("${source['id']}:1") == root('ground') &&
        !loose.first.startsWith("${source['id']}:")) {
      final other = loose.first.endsWith(':0') ? '$id:1' : '$id:0';

      if (root(other) == root("${source['id']}:0")) {
        target = "${source['id']}:1";
      }
    }
    if (simple && loose.length == 1) {
      final sid = source['id'];

      if (loose.single == '$sid:1' && root('$sid:0') != root('ground')) {
        target =
            "${grounds.firstWhere((g) => used.contains("${g['id']}:0"))['id']}:0";
      }
      // A broken end of a single resistor chain can return to the reference.
      if (target == null && id != sid && root('$sid:1') == root('ground')) {
        final chain = <String, List<String>>{};
        for (final c in parts.where((x) => x['type'] == 'resistor')) {
          final a = root("${c['id']}:0"), b = root("${c['id']}:1");
          (chain[a] ??= []).add(b);
          (chain[b] ??= []).add(a);
        }
        if (chain.values.every((pins) => pins.length <= 2) &&
            chain[loose.first]?.length == 1 &&
            !chain.containsKey(root('ground')) &&
            chain[root('$sid:0')]?.length == 1) {
          target = '$sid:1';
        }
      }
    }
    if (target == null) {
      return Finding(id, '$problem Choose the intended connection manually.');
    }
    final next = copyProject(project);
    wiresOf(next).add({'from': loose.first, 'to': target});

    return Finding(
      id,
      problem,
      action: 'Connect ${loose.first} to $target',
      repair: next,
    );
  }
  if (!parts.any((c) => ['current', 'voltage'].contains(c['type']))) {
    return Finding('', 'No independent supply. Choose a source and its value.');
  }
  for (final c in parts) {
    final id = c['id'];

    if (['npn', 'pnp'].contains(c['type']) && root('$id:0') == root('$id:1')) {
      return Finding(
        id,
        '$id has collector and emitter on the same node. Check C, E and B before rewiring.',
      );
    }
    if (source != null &&
        (source['hz'] ?? 0) == 0 &&
        source['value'] > 0 &&
        c['type'] == 'led' &&
        parts.every(
          (p) => ['voltage', 'resistor', 'ground', 'led'].contains(p['type']),
        ) &&
        root('$id:0') == root("${source['id']}:1") &&
        root('$id:1') != root('$id:0')) {
      final next = copyProject(project);

      for (final w in wiresOf(next)) {
        for (final k in ['from', 'to']) {
          if (w[k] == '$id:0') {
            w[k] = '$id:1';
          } else if (w[k] == '$id:1') {
            w[k] = '$id:0';
          }
        }
      }
      final led = componentsOf(next).firstWhere((p) => p['id'] == id);
      led['rotation'] = ((led['rotation'] ?? 0) + 180) % 360;

      return Finding(
        id,
        '$id may be reversed. Its anode is on the negative supply.',
        action: 'Reverse $id',
        repair: next,
        confirm: true,
      );
    }
    if (c['type'] == 'switch' && c['value'] <= .5) {
      return Finding(
        c['id'],
        "${c['id']} is open. Close it manually if you intended this path to conduct.",
      );
    }
  }
  return null;
}
