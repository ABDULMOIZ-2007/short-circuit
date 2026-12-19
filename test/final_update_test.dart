import 'package:flutter/services.dart';
import 'dart:io';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:short_circuit/assistant.dart';
import 'package:short_circuit/inline_assist.dart';
import 'package:short_circuit/lab.dart';
import 'package:short_circuit/gemini.dart';
import 'package:short_circuit/project_view.dart';
import 'package:short_circuit/scope.dart';
import 'package:short_circuit_core/short_circuit_core.dart';
import 'mobile_workbench_test.dart' show FlowBackend, mount, capture;

Data load(String name) =>
    jsonDecode(File('examples/$name.sc.json').readAsStringSync());

Future<Data> native(Data q) async => executeNative(q);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    WidgetController.hitTestWarningShouldBeFatal = true;

    for (final entry in {
      'SpaceGrotesk': 'assets/fonts/SpaceGrotesk.ttf',
      'SCMono': 'assets/fonts/JetBrainsMono-Regular.ttf',
    }.entries) {
      final font = File(entry.value);
      await (FontLoader(entry.key)..addFont(
            Future.value(ByteData.sublistView(font.readAsBytesSync())),
          ))
          .load();
    }
    final mono = File('C:/Windows/Fonts/consola.ttf');

    if (mono.existsSync()) {
      await (FontLoader('monospace')..addFont(
            Future.value(ByteData.sublistView(mono.readAsBytesSync())),
          ))
          .load();
    }
    final regular = File('C:/Windows/Fonts/segoeui.ttf');

    if (regular.existsSync()) {
      final loader = FontLoader(
        'Roboto',
      )..addFont(Future.value(ByteData.sublistView(regular.readAsBytesSync())));
      await loader.load();
    }
    final icons = File(
      'build/unit_test_assets/fonts/MaterialIcons-Regular.otf',
    );

    if (icons.existsSync()) {
      await (FontLoader('MaterialIcons')..addFont(
            Future.value(ByteData.sublistView(icons.readAsBytesSync())),
          ))
          .load();
    }
  });
  setUp(() {
    // Keep asset futures on the fake test clock instead of waiting on real IO.
    rootBundle.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', (message) async {
          final key = utf8.decode(
            message!.buffer.asUint8List(
              message.offsetInBytes,
              message.lengthInBytes,
            ),
          );
          final source = File(key);
          final file = source.existsSync()
              ? source
              : File('build/unit_test_assets/$key');
          return file.existsSync()
              ? ByteData.sublistView(file.readAsBytesSync())
              : null;
        });
  });

  test('All new projects solve with their actual output probes', () {
    for (final name in [
      'half',
      'bridge',
      'centre',
      'halfFilter',
      'bridgeFilter',
      'ce',
      'cc',
      'cb',
      'fixed',
      'feedback',
      'bias',
      'split',
      'posClip',
      'negClip',
      'posClamp',
      'negClamp',
    ]) {
      final p = load(name);
      final hz = componentsOf(
        p,
      ).fold<double>(0, (f, c) => math.max(f, (c['hz'] ?? 0).toDouble()));
      final d = executeNative({
        'op': hz == 0 ? 'simulate' : 'transient',
        'project': p,
        'steps': 900,
        'duration': (hz == 5000 ? 36 : 5) / (hz == 0 ? 1 : hz),
      })['result'];

      if (hz == 0) {
        expect(d['nodeVoltages']['Q1:0'], inInclusiveRange(-5, 12));
        continue;
      }
      final frames = (d['samples'] as List).cast<Data>();
      final output = Trace(p['output'], 'voltage', frames);
      final v = output.y.sublist(hz == 5000 ? 800 : 720);
      final high = v.reduce(math.max), low = v.reduce(math.min);
      expect(v.every((x) => x.isFinite), isTrue, reason: name);

      if (name == 'half' || name == 'bridge' || name == 'centre') {
        expect(high, greaterThan(8));
        expect(low, greaterThan(-.05));
      }
      if (name.contains('Filter')) expect(low, greaterThan(5));

      if (name == 'ce' || name == 'cb') expect(high - low, greaterThan(.02));

      if (name == 'cc') expect(high - low, inInclusiveRange(.016, .021));
    }
  });
  test(
    'AC photo retains label, frequency, phase, offset and connections',
    () async {
      final raw = load('ac')
        ..addAll({'kind': 'new', 'message': 'Sine divider', 'checks': ''});
      componentsOf(raw).first.addAll({
        'type': 'ac_voltage',
        'label': 'Vin',
        'hz': 50,
        'phase': 45,
        'offset': 1,
      });
      final draft = Gemini.photoDraft(raw);
      expect(componentsOf(draft.project!).first['label'], 'Vin');
      Gemini.normalizePhoto(raw);
      final result = await Gemini.decode(raw, load('divider'), native, true);
      final source = componentsOf(result.project!).first;
      expect(source['hz'], 50);
      expect(source['phase'], 45);
      expect(source['offset'], 1);
      expect(source['type'], 'voltage');
      expect(wiresOf(result.project!).length, wiresOf(raw).length);
    },
  );
  test('A sine wave has the expected frequency and phase', () {
    TraceStats signal(double phase) => TraceStats(
      List.generate(1001, (i) => math.sin(2 * math.pi * i / 100 + phase)),
      .00001,
    );
    final input = signal(0), out = signal(math.pi / 2);
    expect(input.frequency, closeTo(1000, .01));
    expect(input.rms, closeTo(math.sqrt(.5), .0001));
    expect(out.phasor(1000).$2 - input.phasor(1000).$2, closeTo(90, .001));
  });
  test('Offline sine conversion preserves wires and converts peak-to-peak', () {
    final original = load('divider');
    final next = editSine(
      'change V1 to AC 8 Vpp at 2 kHz',
      original,
      null,
    )!.project!;
    expect(componentsOf(next).first['hz'], 2000);
    expect(componentsOf(next).first['value'], 4);
    expect(wiresOf(next), wiresOf(original));
    expect(componentsOf(original).first['hz'], isNull);
  });
  testWidgets('AC voltmeter zoom and probe handles', (t) async {
    await t.pumpWidget(MaterialApp(home: Lab(load('ac'), native, false)));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.textContaining('AC RMS'), findsOneWidget);
    await t.drag(find.text('A').last, const Offset(30, 5));
    await t.pump();
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('Connect once, then drag ground beyond the old origin', (
    t,
  ) async {
    final backend = FlowBackend()..recovered = load('divider');
    wiresOf(backend.recovered!).clear();
    await mount(t, backend, const Size(390, 844));
    final v = t
        .widget<InteractiveViewer>(find.byType(InteractiveViewer))
        .transformationController!;
    final origin = t.getTopLeft(find.byKey(const ValueKey('circuit-viewport')));
    v.value = Matrix4.identity()
      ..translateByDouble(10, 100, 0, 1)
      ..scaleByDouble(.5, .5, .5, 1);
    await t.pump();
    CircuitPainter paint() =>
        t
                .widget<CustomPaint>(
                  find.byKey(const ValueKey('schematic-paint')),
                )
                .painter
            as CircuitPainter;
    await t.tapAt(origin + const Offset(130, 241));
    await t.pump(const Duration(milliseconds: 400));
    await t.tapAt(origin + const Offset(211, 190));
    await t.pumpAndSettle();
    expect(wiresOf(paint().project).length, 1);
    expect(paint().wireStart, isNull);
    await t.tapAt(origin + const Offset(340, 241));
    await t.pump(const Duration(milliseconds: 400));
    expect(wiresOf(paint().project).length, 1);
    await t.tapAt(origin + const Offset(210, 270));
    await t.pumpAndSettle();
    expect(paint().wireStart, isNull);
    v.value = Matrix4.identity()
      ..translateByDouble(185, 100, 0, 1)
      ..scaleByDouble(.5, .5, .5, 1);
    await t.pump();
    await t.dragFrom(origin + const Offset(305, 345), const Offset(-185, 0));
    await t.pumpAndSettle();
    expect(componentsOf(paint().project).last['x'], lessThan(0));
    await t.dragFrom(origin + const Offset(125, 340), const Offset(-50, 0));
    await t.pumpAndSettle();
    expect(componentsOf(paint().project).last['x'], lessThan(-180));
    await t.pumpWidget(const SizedBox.shrink());
  });
  test(
    'Picture rails, resistor labels and BJT terminal order survive a draft',
    () {
      final raw = load('split');
      final keys = {
        'V1': ['cc', '0'],
        'V2': ['ee', '0'],
        'R1': ['cc', 'b'],
        'R2': ['b', '0'],
        'R3': ['cc', 'c'],
        'Q1': ['c', 'e', 'b'],
        'R4': ['e', 'ee'],
        'G1': ['0'],
      };
      raw.remove('wires');

      for (final c in componentsOf(raw)) {
        c['nodes'] = keys[c['id']];
        if (['R3', 'R4'].contains(c['id'])) c['id'] = c['label'];
      }
      final p = Gemini.photoDraft(raw).project!;
      expect(componentsOf(p).where((c) => isRail(p, c)), hasLength(2));
      expect(
        componentsOf(p).map((c) => c['label']),
        containsAll(['RE', 'RC', '2N3904']),
      );
      final result = executeNative({'op': 'simulate', 'project': p})['result'];
      expect(result['nodeVoltages']['Q1:0'], closeTo(3.8566, .01));
      expect(result['nodeVoltages']['V2:0'], -5);
    },
  );

  for (final name in ['split', 'ce', 'bridge']) {
    testWidgets('$name opens on phone and runs', (t) async {
      final backend = FlowBackend()..recovered = load(name);
      await mount(
        t,
        backend,
        const Size(390, 844),
        animations: name != 'split',
      );
      await t.tap(find.byKey(const ValueKey('run-simulation')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 320));

      if (name != 'split') {
        await t.tap(find.byKey(const ValueKey('ac-pause')));
        await t.pumpAndSettle();
      }
      await capture(t, 'phone-$name');

      if (name != 'split') {
        await t.tap(find.byTooltip('Split waveform view'));
        await t.pumpAndSettle();
        await capture(t, 'split-$name');
        await t.tap(find.byKey(const ValueKey('nav-results')));
        await t.pumpAndSettle();
        final chart = find.byWidgetPredicate(
          (w) => w is CustomPaint && w.painter is ScopePainter,
        );
        await t.scrollUntilVisible(
          chart,
          160,
          scrollable: find.byType(Scrollable).first,
        );
        await t.pumpAndSettle();
        await t.ensureVisible(find.text('Cursor B'));
        await t.pumpAndSettle();
        await t.tap(find.text('Cursor B'));
        await t.pumpAndSettle();
        await t.tap(find.text('Cursor A'));
        await t.pumpAndSettle();
        await t.ensureVisible(find.byTooltip('Add trace'));
        await t.pumpAndSettle();
        await capture(t, 'plot-$name');
        await t.tap(find.byTooltip('Full screen'));
        await t.pumpAndSettle();
        await capture(t, 'scope-$name');
      }
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
    });
  }
}
