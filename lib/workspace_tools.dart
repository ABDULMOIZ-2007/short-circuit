part of 'main.dart';

class _Connection extends StatefulWidget {
  final Gemini ai;

  const _Connection(this.ai);

  @override
  State<_Connection> createState() => _ConnectionState();

}

class _ConnectionState extends State<_Connection> {
  final keyInput = TextEditingController();

  @override
  void dispose() {
    keyInput.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ai = widget.ai;

    return AlertDialog(
      title: const Text('Assistant connection'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const ModelControl(),
          Text(
            ai.connected ? 'Gemini key in memory' : 'Gemini 3.5 Flash-Lite',
            style: technical(color: accent, size: 12),
          ),
          const SizedBox(height: 12),
          const Text(
            'Gemini sends your typed requests, selected circuit, readings and recent turns '
            'to Google. Images are sent only when you tap Send. Free-tier data may be used '
            'for training. Usage depends on your Google project quota and billing.',
          ),
          const SizedBox(height: 14),
          if (!ai.connected) ...[
            const Text(
              'Use your personal Gemini API key from Google AI Studio. It stays in memory '
              'until you disconnect or the app process ends.',
            ),
            const SelectableText(
              'aistudio.google.com/apikey',
              style: TextStyle(color: accent),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: keyInput,
              obscureText: true,
              enableSuggestions: false,
              autocorrect: false,
              decoration: const InputDecoration(labelText: 'Gemini API key'),
              onChanged: (_) => setState(() {}),
            ),
          ] else
            TextButton(
              onPressed: () {
                ai.begin('');
                Navigator.pop(context);
              },
              child: const Text('Forget key and chat'),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () {
            ai.enabled = false;
            Navigator.pop(context);
          },
          child: const Text('Use Qwen'),
        ),
        FilledButton(
          onPressed:
              !ai.connected &&
                  !RegExp(
                    r'^[a-zA-Z0-9_\-\.]{20,256}$',
                  ).hasMatch(keyInput.text.trim())
              ? null
              : () {
                  if (!ai.connected) ai.begin(keyInput.text);
                  ai.enabled = true;
                  Navigator.pop(context);
                },
          child: const Text('Use Gemini'),
        ),
      ],
    );
  }

}

extension _WorkbenchTools on _WorkbenchState {
  Future<void> connection() async {
    if (asking || busy) return;
    FocusScope.of(context).unfocus();
    await showDialog<void>(context: context, builder: (_) => _Connection(ai));

    if (mounted) {
      refreshDock(() {});
      await checkModel();
    }
  }

  Future<void> attach() async {
    if (asking || busy || preview != null) return;
    final method = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choose a schematic'),
              subtitle: const Text(
                'Use a clear, cropped diagram with legible values.',
              ),
              onTap: () => Navigator.pop(ctx, 'gallery'),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Take a photo'),
              onTap: () => Navigator.pop(ctx, 'camera'),
            ),
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Review the image before sending to Gemini. A valid simulation cannot '
                'guarantee the drawing matches your photo.',
              ),
            ),
          ],
        ),
      ),
    );

    if (!mounted || method == null) return;

    try {
      final bytes = await const MethodChannel(
        'short_circuit/image',
      ).invokeMethod<Uint8List>(method);

      if (bytes == null || !mounted) return;

      if (!assisting) showAssist();
      refreshDock(() {
        attachment = bytes;
        reply =
            'Image ready. Tap the thumbnail to inspect it. Send to Gemini to reconstruct '
            'the diagram.';
      });
    } catch (_) {
      if (mounted) {
        toast(
          'Unable to open the image. Check permissions or choose a saved screenshot.',
        );
      }
    }
  }

  void inspectImage() {
    final image = attachment ?? referencePhoto;

    if (image == null) return;
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog.fullscreen(
        backgroundColor: canvasDark,
        child: SafeArea(
          child: Column(
            children: [
              Row(
                children: [
                  const CloseButton(),
                  const Text('Original schematic'),
                  const Spacer(),
                  Text('Pinch to zoom', style: technical()),
                  const SizedBox(width: 16),
                ],
              ),
              Expanded(
                child: InteractiveViewer(
                  maxScale: 10,
                  child: Center(child: Image.memory(image)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> traceFault() async {
    final data = copyProject(project);

    try {
      final report = (await request({
        'op': 'review',
        'project': data,
      }))['result'];

      if (!mounted) return;

      if (report['valid'] == true) {
        toast('DC check passed.');
        return;
      }
      explainException(context, report);
    } catch (_) {
      if (mounted) toast('Cannot inspect this drawing.');
    }
  }

  void chat() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(ctx).height * .67,
          child: Column(
            children: [
              ListTile(
                title: const Text('Recent requests'),
                subtitle: const Text('This drawing · in memory'),
                trailing: TextButton(
                  onPressed: () {
                    ai.forget();
                    Navigator.pop(ctx);
                  },
                  child: const Text('Clear'),
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  children: [
                    if (ai.turns.isEmpty)
                      const Text('Your last six requests will appear here.'),
                    for (final t in ai.turns.reversed)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          t['request'],
                          style: const TextStyle(color: accent),
                        ),
                        subtitle: Text(t['answer']),
                        onTap: () {
                          question.text = t['request'];
                          Navigator.pop(ctx);
                        },
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<Proposal> local(String input) async {
    final s = input.trim().toLowerCase().replaceAll(RegExp(r'[?.!]+$'), '');

    if (RegExp(
          r'^(explain|describe)( this| the| my)?( circuit)?$',
        ).hasMatch(s) &&
        selected == null) {
      final finding = inspectCircuit(project);

      if (finding != null) return Proposal(finding.description);
      final data = (await request({
        'op': 'simulate',
        'project': project,
      }))['result'];
      final rows = data['components'] as List;

      return Proposal(
        [
          for (final c in rows)
            if (c['type'] != 'ground')
              '${c["id"]}   ${engineering(c["voltage"], "V")}   '
              '${engineering(c["current"], "A")}   ${c["state"] ?? ""}',
        ].join('\n'),
      );
    }
    if (s == 'disconnect r3' && isBank(project)) {
      final next = copyProject(project);
      wiresOf(next).removeWhere((w) => [w['from'], w['to']].contains('R3:1'));

      return Proposal(
        'Open the return on R3. Inspect the exception after applying.',
        next,
        false,
        false,
        'R3',
      );
    }
    final what = RegExp(
      r'^(?:what if |preview )(?:i |we )?(double|halve) (?:the )?(supply|voltage|[rv]\d+|it)$',
    ).firstMatch(s);

    if (what != null) {
      final target = what[2]!;
      final supplies = componentsOf(
        project,
      ).where((c) => c['type'] == 'voltage');
      final id = ['voltage', 'supply'].contains(target)
          ? (supplies.length == 1 ? supplies.first['id'] : null)
          : target == 'it'
          ? selected
          : target.toUpperCase();
      if (id == null) {
        return Proposal('Select a part or name it, for example V1.');
      }
      final part = componentsOf(
        project,
      ).where((p) => p['id'] == id).firstOrNull;

      if (part == null || !['voltage', 'resistor'].contains(part['type'])) {
        return Proposal('Choose a supply or resistor.');
      }
      final next = copyProject(project);
      final changed = componentsOf(next).firstWhere((p) => p['id'] == id);
      changed['value'] *= what[1] == 'double' ? 2 : .5;
      Future<num> amps(Data p) async {
        final rows =
            (await request({
                  'op': 'simulate',
                  'project': p,
                }))['result']['components']
                as List;
        return (rows.firstWhere((r) => r['id'] == id)['current'] as num).abs();
      }

      final before = await amps(project), after = await amps(next);

      return Proposal(
        '$id   ${componentValue(part)} → ${componentValue(changed)}\nCurrent   '
        '${engineering(before, "A")} → ${engineering(after, "A")}',
        next,
        false,
        true,
        id,
      );
    }
    return planCommands(input, copyProject(project), selected, request);
  }

  Widget quickActions() {
    final fault = inspectCircuit(project);
    final bank = isBank(project);
    final q = componentsOf(project).where((c) => c['id'] == 'Q1').firstOrNull;
    final sw = componentsOf(project).where((c) => c['id'] == 'S1').firstOrNull;
    final actions = <String, String>{
      if (fault != null) 'C++ trace': 'trace',
      if (fault != null && q != null && fault.action == null)
        'Fix it': 'fix it',
      if (sw != null)
        if (sw['value'] == 1) 'Open S1': 'open S1' else 'Close S1': 'close S1',
      if (q != null) 'Read Q1': 'read Q1',
      if (q != null)
        'Break base':
            'disconnect Q1 base from ${q["type"] == "npn" ? "R2:1" : "R2:0"}',
      if (bank) 'Double branch 2': 'double current in branch 2',
      if (bank && fault == null) 'Disconnect R3': 'disconnect R3',
      if (!bank) '3 branches': '12 V parallel 2 mA, 5 mA and 10 mA',
      'NPN LED': 'build a 5 V NPN LED switch',
      'PNP LED': 'build a 5 V PNP LED switch',
      'What if ×2?': 'what if I double the supply?',
      'Explain': 'explain this circuit',
      'DC bias': 'build a 12 V NPN common emitter 2mA beta 150',
    };

    return SizedBox(
      height: 38,
      child: ListView(
        key: ValueKey(fault?.id ?? "normal"),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          for (final a in actions.entries)
            Padding(
              padding: const EdgeInsets.only(right: 7),
              child: ActionChip(
                visualDensity: VisualDensity.compact,
                backgroundColor: panel,
                side: const BorderSide(color: edge),
                label: Text(a.key, style: const TextStyle(fontSize: 12)),
                onPressed: asking || busy
                    ? null
                    : () => a.value == 'trace'
                          ? traceFault()
                          : sendQuestion(a.value, quick: true),
              ),
            ),
        ],
      ),
    );
  }

}

class _ValueSweep extends StatefulWidget {
  final Data project, part;
  final Future<Data> Function(Data) solve;

  const _ValueSweep(this.project, this.part, this.solve);

  @override
  State<_ValueSweep> createState() => _ValueSweepState();

}

class _ValueSweepState extends State<_ValueSweep> {
  double factor = 1;
  int ticket = 0;
  String reading = 'Checking DC…';
  Data? checked;
  Timer? delay;

  @override
  void initState() {
    super.initState();
    update(1);
  }

  @override
  void dispose() {
    delay?.cancel();
    super.dispose();
  }

  void update(double v) {
    final turn = ++ticket;
    delay?.cancel();
    setState(() {
      factor = v;
      checked = null;
      reading = 'Checking DC…';
    });
    delay = Timer(const Duration(milliseconds: 65), () async {
      final p = copyProject(widget.project);
      final c = componentsOf(p).firstWhere((e) => e['id'] == widget.part['id']);
      c['value'] *= v;

      try {
        final r = (await widget.solve({
          'op': 'review',
          'project': p,
        }))['result'];
        if (!mounted || ticket != turn) return;
        if (r['valid'] != true) throw const FormatException();
        final row = (r['frame']['components'] as List).firstWhere(
          (e) => e['id'] == c['id'],
        );
        setState(() {
          checked = p;
          reading =
              '${engineering(row["voltage"], "V")}   /   '
              '${engineering((row["current"] as num).abs(), "A")}   /   '
              '${engineering(row["power"], "W")}';
        });
      } catch (_) {
        if (mounted && turn == ticket) {
          setState(() => reading = 'No DC solution. Check wiring or range.');
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final part = widget.part;
    final changed = {...part, 'value': part['value'] * factor};

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(22, 0, 22, 22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'WHAT IF    /    ${part["id"]}    /    DC',
              style: technical(color: accent),
            ),
            const SizedBox(height: 16),
            Text(
              '${componentValue(part)}  →  ${componentValue(changed)}',
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
            ),
            Slider(
              min: .1,
              max: 2,
              divisions: 38,
              value: factor,
              onChanged: update,
            ),
            Text(reading, style: technical(size: 13, color: softWhite)),
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: checked == null
                      ? null
                      : () => Navigator.pop(context, checked),
                  child: const Text('Apply & run'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

}
