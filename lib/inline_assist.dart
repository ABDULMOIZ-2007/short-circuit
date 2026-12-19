import 'qwen.dart';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'assistant.dart';
import 'diagnosis.dart';
import 'project_view.dart';
import 'design_system.dart';

// Only route complete, single-value assignments to the on-device editor.
// Questions, extra constraints and multi-step requests stay with Gemini.
String? directValueCommand(String raw) {
  final match = RegExp(
    r'^(?:please\s+)?(?:(?:change|set|adjust|update|modify|make)\s+)?'
    r'(?:(?:the\s+)?value\s+of\s+)?'
    r'((?:led|rv|zd|[rvclisgdq])\s*\d+|it|this|that)'
    r'(?:\s*=\s*|\s+to\s+|\s+)'
    r'(-?\d*\.?\d+\s*(?:[pnuµμmk]?(?:ohms?|Ω|volts?|amps?|[vafh])|k|m|(?:kilo|meg)\s*ohms?)?)'
    r'(?:\s+please)?[.!]?$',
    caseSensitive: false,
  ).firstMatch(raw.trim());

  if (match == null) return null;
  final target = match[1]!.replaceAll(RegExp(r'\s+'), '');

  return 'change $target to ${match[2]!.trim()}';
}

// Resolve "it" against the part the user actually tapped.
Future<Proposal> contextualAsk(
  String text,
  Data project,
  String? selected,
  Call call,
) async {
  final s = text.trim().toLowerCase();
  final edited = await CircuitEdit(project, selected, text).parse(call);

  if (edited != null) return edited;

  if (s.contains('make it work')) return ask(text, project, call);
  final ids = RegExp(r'\b[a-z]+\d+\b')
      .allMatches(s)
      .map((m) => m[0]!.toUpperCase())
      .where((x) => componentsOf(project).any((c) => c['id'] == x))
      .toSet();
  final id = ids.isEmpty ? selected : ids.first;

  if (id != null &&
      RegExp(r'\b(?:read|current|power|voltage)\b').hasMatch(s) &&
      RegExp(r'\b[a-z]+[0-9]+\b').hasMatch(s) &&
      ids.isEmpty) {
    return Proposal(
      'That part is not in this circuit. Tap a component to read it.',
    );
  }
  if (id != null && ids.length <= 1) {
    final part = componentsOf(project).where((c) => c['id'] == id).firstOrNull;

    if (part != null) {
      if (RegExp(
        r'^(?:please )?(?:double|halve|set|change|make) (?:it|this|that|this one)\b',
      ).hasMatch(s)) {
        if (!['resistor', 'voltage'].contains(part['type'])) {
          return Proposal(
            'Select a resistor or voltage source to change its value.',
          );
        }
        final change = await ask(
          s.replaceFirst(RegExp(r'\b(?:this one|it|this|that)\b'), id),
          project,
          call,
        );
        if (change.project == null) return change;
        Future<num?> current(Data p) async {
          final frame = await call({'op': 'simulate', 'project': p});
          final rows = frame['result']['components'] as List;
          return rows.where((r) => r['id'] == id).firstOrNull?['current']
              as num?;
        }

        final before = await current(project),
            after = await current(change.project!);
        if (before == null || after == null) return change;
        return Proposal(
          '${change.text}\nCurrent  ${engineering(before, "A")} → ${engineering(after, "A")}',
          change.project,
        );
      }
      if (RegExp(
            r'\b(read|current|voltage|power|measure|readings?|explain|inspect)\b',
          ).hasMatch(s) &&
          !RegExp(
            r'\b(fix|change|double|halve|set|why|fault|wrong|no|not|parallel|series)\b|'
            r'\d\s*(?:ma|v|a)\b',
          ).hasMatch(s)) {
        if (part['type'] == 'ground') {
          return Proposal('$id is the 0 V reference.');
        }
        final data = await call({'op': 'simulate', 'project': project});
        final row = (data['result']['components'] as List)
            .where((r) => r['id'] == id)
            .firstOrNull;
        if (row != null && row['collectorCurrent'] != null) {
          return Proposal(
            '$id · ${row["state"]} · VBE ${engineering(row["vbe"], "V")}\nIC '
            '${engineering(row["collectorCurrent"], "A")} · IB '
            '${engineering(row["baseCurrent"], "A")}',
          );
        }
        if (row != null) {
          return Proposal(
            '$id   ·   ${componentValue(part)}\n${engineering(row["voltage"], "V")}    /   '
            ' ${engineering(row["current"], "A")}    /    ${engineering(row["power"], "W")}',
          );
        }
      }
    }
  }
  return ask(text, project, call);
}

class AssistDock extends StatelessWidget {
  final bool online, accepted, installed;
  final VoidCallback editPhoto, configure, attach, chat, removeImage, inspect;
  final ValueChanged<bool> confirm;
  final Uint8List? image;
  final TextEditingController input;
  final String? selected;
  final String reply;
  final Finding? finding;
  final bool pending, preview, canUndo, runAfter;
  final VoidCallback close, lab, apply, cancel, undo;
  final ValueChanged<String> send;

  const AssistDock({
    super.key,
    required this.input,
    required this.online,
    this.installed = false,
    required this.attach,
    required this.chat,
    required this.configure,
    required this.editPhoto,
    required this.inspect,
    required this.image,
    required this.removeImage,
    required this.accepted,
    required this.confirm,
    required this.selected,
    required this.reply,
    required this.finding,
    required this.pending,
    required this.preview,
    required this.runAfter,
    required this.canUndo,
    required this.close,
    required this.lab,
    required this.apply,
    required this.cancel,
    required this.undo,
    required this.send,
  });

  @override
  Widget build(BuildContext context) {
    final f = finding;
    final color = preview
        ? accent
        : f != null
        ? const Color(0xffff756d)
        : violet;
    final title = preview
        ? 'PREVIEW'
        : f != null
        ? 'CHECK  /  ${f.id}'
        : selected == null
        ? online
              ? 'GEMINI  /  ONLINE'
              : installed
              ? 'QWEN  /  OFFLINE'
              : 'QWEN  /  SETUP'
        : 'ASK  /  $selected';
    final body = reply.isNotEmpty
        ? reply
        : f == null
        ? (selected == null
              ? 'Tap a part to inspect it or describe a circuit.'
              : 'Ask about $selected or change its value.')
        : [f.description, if (f.action != null) f.action!].join(' ');
    Widget action(String label, VoidCallback callback) => TextButton(
      style: TextButton.styleFrom(
        foregroundColor: color,
        visualDensity: VisualDensity.compact,
        minimumSize: const Size(40, 38),
        padding: const EdgeInsets.symmetric(horizontal: 7),
      ),
      onPressed:
          pending || label.startsWith("Apply") && image != null && !accepted
          ? null
          : callback,
      child: Text(label),
    );

    return Material(
      color: surfaceDeep,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
          border: Border.all(color: color.withValues(alpha: .2)),
        ),
        padding: const EdgeInsets.fromLTRB(14, 2, 10, 8),
        child: LayoutBuilder(
          builder: (context, box) {
            final compact = box.maxHeight < 122;
            final field = TextField(
              controller: input,
              enabled: !pending,
              maxLength: 1200,
              style: const TextStyle(fontSize: 14, color: softWhite),
              textInputAction: TextInputAction.send,
              onSubmitted: send,
              decoration: InputDecoration(
                counterText: '',
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 12,
                ),
                hintText: f?.action != null
                    ? 'Type “fix it”'
                    : image != null
                    ? 'Reconstruct diagram'
                    : online
                    ? 'Ask Gemini…'
                    : 'Ask Short Circuit…',
                hintStyle: const TextStyle(fontSize: 13, color: muted),
                prefixIcon: IconButton(
                  tooltip: 'Attach image',
                  onPressed: pending ? null : attach,
                  icon: const Icon(
                    Icons.add_photo_alternate_outlined,
                    size: 20,
                    color: accent,
                  ),
                ),
                suffixIcon: IconButton(
                  tooltip: 'Send request',
                  onPressed: pending ? null : () => send(input.text),
                  icon: const Icon(Icons.arrow_upward_rounded, color: accent),
                ),
              ),
            );
            return SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (compact && !preview) field,
                  Row(
                    children: [
                      Icon(
                        preview
                            ? Icons.visibility_outlined
                            : f == null
                            ? Icons.auto_awesome
                            : Icons.warning_amber_rounded,
                        size: 17,
                        color: color,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          title,
                          overflow: TextOverflow.ellipsis,
                          style: technical(size: 10, color: color),
                        ),
                      ),
                      if (!preview) ...[
                        action(online ? 'Gemini' : 'Qwen', configure),
                        IconButton(
                          tooltip: 'Conversation history',
                          onPressed: pending ? null : chat,
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.history, size: 18),
                        ),
                      ],
                      if (preview) ...[
                        action('Cancel', cancel),
                        if (image != null && !accepted && runAfter)
                          action('Edit draft', editPhoto)
                        else if (image == null || runAfter)
                          action(runAfter ? 'Apply & run' : 'Apply', apply),
                      ] else if (f?.action != null)
                        action('Fix it', () => send('fix it'))
                      else if (canUndo)
                        action('Undo', undo)
                      else if (selected != null)
                        action('Read', () => send('measure this'))
                      else
                        action('Lab', lab),
                      IconButton(
                        tooltip: 'Close assistant',
                        visualDensity: VisualDensity.compact,
                        onPressed: close,
                        icon: const Icon(Icons.close, size: 18, color: muted),
                      ),
                    ],
                  ),
                  if (image != null)
                    Row(
                      children: [
                        InkWell(
                          onTap: inspect,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(7),
                            child: Image.memory(
                              image!,
                              width: 62,
                              height: 48,
                              fit: BoxFit.cover,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (preview && !runAfter)
                          Expanded(
                            child: FilledButton(
                              onPressed: editPhoto,
                              child: const Text('Edit draft'),
                            ),
                          )
                        else if (preview)
                          Expanded(
                            child: CheckboxListTile(
                              contentPadding: EdgeInsets.zero,
                              visualDensity: VisualDensity.compact,
                              title: const Text(
                                'I checked the values and wiring',
                                style: TextStyle(fontSize: 12),
                              ),
                              value: accepted,
                              onChanged: (v) => confirm(v ?? false),
                            ),
                          )
                        else ...[
                          Expanded(
                            child: FilledButton(
                              onPressed: pending
                                  ? null
                                  : () => send(input.text),
                              child: Text(
                                pending ? 'Reading…' : 'Scan circuit',
                              ),
                            ),
                          ),
                          IconButton(
                            onPressed: pending ? null : removeImage,
                            tooltip: 'Remove attachment',
                            icon: const Icon(Icons.delete_outline),
                          ),
                        ],
                      ],
                    ),
                  if (image != null &&
                      !preview &&
                      !pending &&
                      reply.isNotEmpty &&
                      !reply.startsWith('Image ready'))
                    Align(
                      alignment: Alignment.centerLeft,
                      child: action('Draw manually with photo', editPhoto),
                    ),
                  if (pending)
                    const LinearProgressIndicator(minHeight: 2, color: accent),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: preview ? 104 : 65),
                    child: SingleChildScrollView(
                      child: Text(
                        pending && reply.isEmpty
                            ? (online
                                  ? "Checking your request…"
                                  : "Checking locally…")
                            : body,
                        style: const TextStyle(
                          fontSize: 13,
                          height: 1.4,
                          color: softWhite,
                        ),
                      ),
                    ),
                  ),
                  if (!compact && !preview) ...[
                    const SizedBox(height: 8),
                    field,
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }

}

// Chain edits on a private copy. One failed step discards the entire batch.
Future<Proposal> planCommands(
  String raw,
  Data original,
  String? focus,
  Call call,
) async {
  var text = raw
      .replaceAllMapped(
        RegExp(r'(\d)\s*M(?:Ω|ohms?|\b)'),
        (m) => '${m[1]}megohm',
      )
      .trim()
      .toLowerCase()
      .replaceAllMapped(
        RegExp(r'\b(first|second|third|fourth|fifth|sixth) branch\b'),
        (m) =>
            'branch ${['', 'first', 'second', 'third', 'fourth', 'fifth', 'sixth'].indexOf(m[1]!)}',
      )
      .replaceAllMapped(
        RegExp(
          r'\b([rvcl]) (one|two|three|four|five|six|\d+)\b(?!\s*(?:ma|v|a)\b)',
        ),
        (m) =>
            '${m[1]}${int.tryParse(m[2]!) ?? ['', 'one', 'two', 'three', 'four', 'five', 'six'].indexOf(m[2]!)}',
      )
      .replaceAll('milli amps', 'ma')
      .replaceAll('milliamperes', 'ma')
      .replaceAll('kilo ohms', 'kohm');
  if (RegExp(r'\b(?:twice|double|halve|half)\b').hasMatch(text) &&
      text.contains('branch') &&
      !text.contains('current')) {
    text += ' current';
  }
  if (focus != null &&
      RegExp(r'^(?:double|halve) (?:its|the) current$').hasMatch(text)) {
    text = '${text.split(' ').first} current through $focus';
  }
  if (RegExp(r'\b(?:make|design|build|create)\b').hasMatch(text) &&
      text.contains('parallel') &&
      text.contains('branch') &&
      !text.contains('twice')) {
    text = text.replaceAll(RegExp(r'\b(?:make|design|build|create)\b'), '');
  }
  if (text.contains('branch') && text.contains('twice')) {
    text = text.replaceFirst('make ', '');
  }
  final steps = text.split(
    RegExp(
      r'(?:;|,?\s+(?:and then|then|and)|,)\s*(?=(?:connect|wire|link|join|disconnect|'
      r'reconnect|unlink|add|insert|replace|remove|change|set|double|halve|delete|swap|fix|'
      r'open|close)\b)',
    ),
  );

  if (steps.length > 6) return Proposal('Try up to six edits together.');

  if (steps.length > 1 &&
      RegExp(r"\b(?:never|not|dont|don't|don’t|without)\b").hasMatch(text)) {
    return Proposal('Nothing changed. List only the edits you want.');
  }
  var p = copyProject(original);
  final notes = <String>[];
  Proposal? last;

  for (final step in steps) {
    final match = RegExp(r'\b(?:branch\s*|r)(\d+)\b').firstMatch(step);
    final branch = match == null ? null : 'R${match[1]}';
    final answer = await contextualAsk(step, p, focus, call);

    if (answer.project == null) {
      if (steps.length == 1) return answer;

      return Proposal(
        'Nothing applied. Step ${notes.length + 1}: ${answer.text}',
      );
    }
    p = answer.project!;
    focus = answer.focus ?? branch ?? focus;

    if (!componentsOf(p).any((c) => c['id'] == focus)) focus = null;
    notes.add(answer.text.split('\n').first);
    last = answer;
  }
  return Proposal(
    steps.length == 1 ? last!.text : notes.join('\n'),
    p,
    steps.length == 1 && last!.repaired,
    last!.runAfter,
    focus,
  );
}

// A complete, single-source edit can run even when the network is down.
Proposal? editSine(String command, Data original, String? selected) {
  final text = command.trim().toLowerCase();

  if (!RegExp(
        r'^(please\s+)?(change|convert|set|make|turn|replace|add|put|insert)\b',
      ).hasMatch(text) ||
      RegExp(
        r'\?|\b(if|without|unless|except|connect|parallel|series|resistor|diode|led|'
        r'capacitor|amplifier|rectifier|ground|remove|disconnect|then)\b',
      ).hasMatch(text)) {
    return null;
  }
  final names = RegExp(r'\b[a-z]+\d+\b').allMatches(text).toList();

  if (names.length > 1) return null;
  final p = copyProject(original), parts = componentsOf(p);
  final adding =
      RegExp(r'\b(add|insert|put)\b').hasMatch(text) && names.isEmpty;
  final sources = parts.where(
    (c) => ['voltage', 'current'].contains(c['type']),
  );
  final key = names.firstOrNull?[0]?.toUpperCase() ?? selected;
  var c = sources.where((s) => s['id'] == key).firstOrNull;

  if (c == null && names.isEmpty && sources.length == 1) c = sources.single;

  if (adding) {
    if (parts.length >= 128) return null;
    final current = text.contains('current');
    final prefix = current ? 'I' : 'V';
    var i = 1;
    while (parts.any((p) => p['id'] == '$prefix$i')) {
      i++;
    }
    final label = '$prefix$i';
    final x =
        parts.fold<double>(
          100,
          (v, p) => v > p['x'] ? v : (p['x'] as num).toDouble(),
        ) +
        192;
    c = {
      'id': label,
      'label': label,
      'type': current ? 'current' : 'voltage',
      'rotation': 90,
      'x': x,
      'y': parts.firstOrNull?['y'] ?? 300,
      'value': current ? 0.001 : 5.0,
    };
    parts.add(c);
  }
  if (c == null ||
      c['rail'] == true ||
      text.contains('current') && c['type'] != 'current') {
    return null;
  }
  final f = RegExp(r'([\d.]+)\s*(k?)hz\b').firstMatch(text);
  final peak = RegExp(
    r'(?<![a-z])([\d.]+)\s*(m|u|µ)?(v|a)(pp|rms|olts?|mps?)?\b',
  ).firstMatch(text);
  final angle = RegExp(
    r'(?:phase(?: of)?\s*|phase to\s*)(-?[\d.]+)',
  ).firstMatch(text);

  if (text.contains('offset') ||
      text.contains('phase') && angle == null ||
      text.contains('mhz')) {
    return null;
  }
  final hz = f == null
      ? ((c['hz'] ?? 0) > 0 ? c['hz'] : 1000.0)
      : (double.tryParse(f[1]!) ?? 0) * (f[2] == 'k' ? 1000 : 1);
  if (hz <= 0 || hz > 1e6) {
    return Proposal('Choose a positive frequency up to 1 MHz.');
  }
  if (peak != null) {
    if ((peak[3] == 'a') != (c['type'] == 'current')) return null;
    final scale = peak[2] == 'm'
        ? 1e-3
        : peak[2] != null
        ? 1e-6
        : 1.0;
    final value =
        (double.tryParse(peak[1]!) ?? double.nan) *
        scale *
        (peak[4] == 'pp'
            ? 0.5
            : text.contains('rms')
            ? 1.41421356237
            : 1);
    if (!value.isFinite || value > 1e6) return null;
    c['value'] = value;
  }
  if (angle != null) {
    final phase = double.tryParse(angle[1]!);

    if (phase == null || phase.abs() > 360) return null;
    c['phase'] = phase;
  }
  c['hz'] = hz;

  return Proposal(
    "${c['id']} · ${componentValue(c)} peak. "
    "${adding ? 'Wire both terminals before running.' : 'Check the waveform in Results.'}",
    p,
    false,
    !adding,
    c['id'],
  );
}
