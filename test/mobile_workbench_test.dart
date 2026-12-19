import 'dart:convert';
import 'package:short_circuit/gemini.dart';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:short_circuit/component_library.dart';
import 'package:short_circuit/current_flow.dart';
import 'package:short_circuit_core/short_circuit_core.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:short_circuit/main.dart';
import 'package:short_circuit/project_view.dart';

// This double checks UI contracts only. Native numbers are tested separately.
class FakeBackend {
  final requests = <Map<String, dynamic>>[];
  final saved = <String, Map<String, dynamic>>{};
  Map<String, dynamic>? recovered;

  Future<Map<String, dynamic>> call(Map<String, dynamic> request) async {
    requests.add(jsonDecode(jsonEncode(request)) as Map<String, dynamic>);

    switch (request['op']) {
      case 'restore':
        return {'ok': true, 'project': recovered, 'dirty': recovered != null};
      case 'checkpoint':
        return {'ok': true};
      case 'save':
        final p = copyProject(request['project'] as Map<String, dynamic>);
        saved[p['id'] as String] = p;
        return {'ok': true};
      case 'list':
        return {
          'ok': true,
          'projects': saved.values
              .map((p) => {'id': p['id'], 'title': p['title']})
              .toList(),
        };
      case 'load':
        return {'ok': true, 'project': copyProject(saved[request['id']]!)};
      case 'simulate':
        return {
          'ok': true,
          'result': {
            'dissipatedPower': .048,
            'powerBalance': 0,
            'components': [
              {
                'id': 'R2',
                'label': 'R2',
                'voltage': 8,
                'current': .004,
                'power': .032,
              },
            ],
            'nets': [
              {'name': 'N1', 'voltage': 12},
              {'name': 'N2', 'voltage': 8},
            ],
          },
        };
      default:
        throw StateError('Unexpected UI request ${request['op']}');
    }
  }

}

class FlowBackend extends FakeBackend {
  @override
  Future<Map<String, dynamic>> call(Map<String, dynamic> request) async {
    if (request['op'] == 'simulate' || request['op'] == 'transient') {
      requests.add(copyProject(request));

      return executeNative(request);
    }
    return super.call(request);
  }

}

Future<void> mount(
  WidgetTester tester,
  FakeBackend backend,
  Size size, {
  Gemini? assistant,
  double scale = 1,
  bool animations = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    RepaintBoundary(
      key: const ValueKey('qa-capture'),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: shortCircuitTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            disableAnimations: !animations,
          ),
          child: child!,
        ),
        home: Workbench(
          assistant: assistant,
          nativeRequest: backend.call,
          projectDirectory: '/fake-mobile-projects',
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.pump();
}

Future<void> capture(WidgetTester tester, String name) async {
  void repaint(RenderObject object) {
    object.markNeedsPaint();
    object.visitChildren(repaint);
  }

  debugDisableShadows = false;
  repaint(tester.binding.renderViews.first);
  await tester.pump();

  try {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('qa-capture')),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final folder = Directory('build/test-output')
        ..createSync(recursive: true);
      File(
        '${folder.path}/$name.png',
      ).writeAsBytesSync(bytes!.buffer.asUint8List());
      image.dispose();
    });
  } finally {
    debugDisableShadows = true;
    repaint(tester.binding.renderViews.first);
    await tester.pump();
  }
}

Future<void> addPart(WidgetTester tester, String type, String query) async {
  await tester.tap(find.byTooltip('Add component'));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const ValueKey('component-search')), query);
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(ValueKey('part-$type')));
  await tester.pumpAndSettle();
}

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

  for (final size in [
    const Size(320, 640),
    const Size(390, 844),
    const Size(780, 390),
  ]) {
    testWidgets('Phone layout fits ${size.width} by ${size.height}', (
      tester,
    ) async {
      await mount(tester, FakeBackend(), size);
      final viewport = tester.getSize(
        find.byKey(const ValueKey('circuit-viewport')),
      );
      expect(viewport.height / size.height, greaterThan(.74));
      expect(viewport.width, size.width);
      final viewer = tester.widget<InteractiveViewer>(
        find.byType(InteractiveViewer),
      );
      expect(viewer.constrained, isFalse);
      final schematic =
          tester
                  .widgetList<CustomPaint>(find.byType(CustomPaint))
                  .firstWhere((c) => c.painter is CircuitPainter)
                  .painter
              as CircuitPainter;
      expect(
        schematic.viewScale,
        closeTo(
          viewer.transformationController!.value.getMaxScaleOnAxis(),
          .001,
        ),
      );

      if (size.width < 500) {
        expect(
          viewer.transformationController!.value.getMaxScaleOnAxis(),
          lessThan(.8),
        );
      }
      expect(worldWidth, greaterThan(4000));
      await capture(
        tester,
        'workspace-${size.width.toInt()}x${size.height.toInt()}',
      );
      expect(find.byKey(const ValueKey('run-simulation')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
  testWidgets('Large text fits a narrow phone', (tester) async {
    await mount(tester, FakeBackend(), const Size(320, 720), scale: 1.4);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('Explicit Apply changes SI value and recovery payload', (
    tester,
  ) async {
    final backend = FakeBackend();
    await mount(tester, backend, const Size(390, 844));
    await tester.tap(find.byTooltip('Add component'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('part-capacitor')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edit-selection')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('component-value')),
      '22u',
    );
    await tester.tap(find.byKey(const ValueKey('apply-component')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    final checkpoint = backend.requests.lastWhere(
      (r) => r['op'] == 'checkpoint',
    );
    final capacitor = componentsOf(
      checkpoint['project'] as Map<String, dynamic>,
    ).firstWhere((c) => c['type'] == 'capacitor');
    expect(capacitor['value'], closeTo(22e-6, 1e-12));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('Invalid resistance stays in the editor with an error', (
    tester,
  ) async {
    await mount(tester, FakeBackend(), const Size(390, 844));
    await tester.tap(find.byTooltip('Add component'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('part-resistor')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edit-selection')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('component-value')), '0');
    await tester.tap(find.byKey(const ValueKey('apply-component')));
    await tester.pumpAndSettle();
    expect(find.text('Use 1 micro-ohm to 1 tera-ohm.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('Run opens readable result cards', (tester) async {
    final backend = FakeBackend();
    await mount(tester, backend, const Size(390, 844));
    await tester.tap(find.byKey(const ValueKey('run-simulation')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('circuit-viewport')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('nav-results')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('COMPONENT READINGS'), 100);
    await tester.pumpAndSettle();
    expect(find.text('COMPONENT READINGS'), findsOneWidget);
    await capture(tester, 'analysis-dc');
    await tester.scrollUntilVisible(find.text(engineering(8, 'V')).first, 100);
    expect(find.text(engineering(8, 'V')), findsWidgets);
    expect(backend.requests.any((r) => r['op'] == 'simulate'), isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('Named save appears on the shelf and loads again', (
    tester,
  ) async {
    final backend = FakeBackend();
    await mount(tester, backend, const Size(390, 844));
    await tester.tap(find.byTooltip('Save project'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Moiz mobile lab');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Projects'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Moiz mobile lab'), 150);
    await tester.tap(find.text('Moiz mobile lab'));
    await tester.pumpAndSettle();
    expect(backend.requests.any((r) => r['op'] == 'load'), isTrue);
    expect(find.text('Moiz mobile lab'), findsWidgets);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('An unfinished workspace is recovered at startup', (
    tester,
  ) async {
    final backend = FakeBackend()
      ..recovered = {
        'schema': 1,
        'id': 'unfinished',
        'title': 'Unfinished circuit',
        'components': [],
        'wires': [],
      };
    await mount(tester, backend, const Size(390, 844));
    expect(find.text('Unfinished circuit'), findsWidgets);
    expect(find.text('Draft · recovery enabled'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('Search filters all 13 available component models', (
    tester,
  ) async {
    await mount(tester, FakeBackend(), const Size(390, 844));
    await tester.tap(find.byTooltip('Add component'));
    await tester.pumpAndSettle();
    expect(find.byType(ComponentLibrary), findsOneWidget);
    await capture(tester, 'component-library');

    for (final type in componentNames.keys) {
      await tester.enterText(
        find.byKey(const ValueKey('component-search')),
        componentNames[type]!,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('part-$type')), findsOneWidget);
    }
    await tester.enterText(
      find.byKey(const ValueKey('component-search')),
      'no-such-part',
    );
    await tester.pumpAndSettle();
    expect(find.text('No matching components'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('Potentiometer editing retains the third terminal and wiper', (
    tester,
  ) async {
    final backend = FakeBackend();
    await mount(tester, backend, const Size(390, 844));
    await addPart(tester, 'potentiometer', 'potentiometer');
    await tester.tap(find.byKey(const ValueKey('edit-selection')));
    await tester.pumpAndSettle();
    await capture(tester, 'potentiometer-editor');
    final slider = tester.widget<Slider>(find.byType(Slider));
    slider.onChanged!(.25);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('apply-component')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    final p =
        backend.requests.lastWhere((r) => r['op'] == 'checkpoint')['project']
            as Map<String, dynamic>;
    final pot = componentsOf(p).firstWhere((c) => c['type'] == 'potentiometer');
    expect(pot['setting'], .25);
    expect(pinCount('potentiometer'), 3);
    expect(
      (pinPosition(pot, 2) - pinPosition(pot, 0)).distance,
      greaterThan(40),
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('Two-finger pinch zooms while Select is active', (tester) async {
    await mount(tester, FakeBackend(), const Size(390, 844));
    final controller = tester
        .widget<InteractiveViewer>(find.byType(InteractiveViewer))
        .transformationController!;
    final before = controller.value.getMaxScaleOnAxis();
    final center = tester.getCenter(
      find.byKey(const ValueKey('circuit-viewport')),
    );
    final one = await tester.startGesture(
      center + const Offset(-30, 30),
      pointer: 1,
    );
    final two = await tester.startGesture(
      center + const Offset(30, 30),
      pointer: 2,
    );
    await tester.pump();
    await one.moveBy(const Offset(-50, 0));
    await two.moveBy(const Offset(50, 0));
    await tester.pump();
    await one.up();
    await two.up();
    await tester.pumpAndSettle();
    expect(controller.value.getMaxScaleOnAxis(), greaterThan(before * 1.4));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('Projects contains the new starter circuits', (tester) async {
    await mount(tester, FakeBackend(), const Size(390, 844));
    await tester.tap(find.byKey(const ValueKey('nav-projects')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    await capture(tester, 'projects');
    expect(
      find.byWidgetPredicate(
        (w) =>
            w is Semantics &&
            (w.properties.label ?? '').contains(
              'Voltage divider schematic preview',
            ),
      ),
      findsOneWidget,
    );
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('example-npn')),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.ensureVisible(find.byKey(const ValueKey('example-npn')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('example-npn')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('circuit-viewport')), findsOneWidget);
    expect(find.text('NPN transistor'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('Three-terminal parts wire the selected pin when zoomed out', (
    tester,
  ) async {
    final backend = FakeBackend()
      ..recovered = {
        'schema': 1,
        'id': 'pin-test',
        'title': 'Third-pin wiring',
        'components': [
          {
            'id': 'RV1',
            'label': 'RV1',
            'type': 'potentiometer',
            'value': 10000,
            'setting': .5,
            'x': 120,
            'y': 400,
            'rotation': 0,
          },
          {
            'id': 'G1',
            'label': 'GND',
            'type': 'ground',
            'value': 0,
            'x': 520,
            'y': 400,
            'rotation': 0,
          },
        ],
        'wires': <dynamic>[],
      };
    await mount(tester, backend, const Size(390, 844));
    final viewer = tester.widget<InteractiveViewer>(
      find.byType(InteractiveViewer),
    );
    viewer.transformationController!.value = Matrix4.identity()
      ..translateByDouble(30, 0, 0, 1)
      ..scaleByDouble(.25, .25, .25, 1);
    await tester.pump();
    final origin = tester.getTopLeft(
      find.byKey(const ValueKey('circuit-viewport')),
    );
    await tester.tapAt(origin + const Offset(60, 112));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    await tester.tapAt(origin + const Offset(160, 100));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    final p =
        backend.requests.lastWhere((r) => r['op'] == 'checkpoint')['project']
            as Map<String, dynamic>;
    expect(wiresOf(p).single, {'from': 'RV1:2', 'to': 'G1:0'});
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
    'Native current markers move, pause, and stop away from the editor',
    (tester) async {
      final backend = FlowBackend();
      await mount(tester, backend, const Size(390, 844), animations: true);
      await tester.tap(find.byKey(const ValueKey('run-simulation')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      CurrentFlowPainter flow() =>
          tester
                  .widget<CustomPaint>(
                    find.byKey(const ValueKey('schematic-paint')),
                  )
                  .foregroundPainter!
              as CurrentFlowPainter;
      expect(flow().result['wires'], isNotEmpty);
      final clock = flow().clock as AnimationController;
      expect(clock.isAnimating, isTrue);
      await capture(tester, 'flow-frame-a');
      final first = clock.value;
      await tester.pump(const Duration(milliseconds: 300));
      expect(clock.value, greaterThan(first));
      await capture(tester, 'flow-frame-b');
      expect(
        File('build/test-output/flow-frame-a.png').readAsBytesSync(),
        isNot(
          orderedEquals(
            File('build/test-output/flow-frame-b.png').readAsBytesSync(),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('toggle-current-flow')));
      await tester.pump();
      final paused = clock.value;
      await tester.pump(const Duration(seconds: 1));
      expect(clock.value, paused);
      expect(clock.isAnimating, isFalse);
      await tester.pumpAndSettle();
      clock.value = 0;
      await tester.pump();
      await capture(tester, 'flow-loop-start');
      clock.value = 1;
      await tester.pump();
      await capture(tester, 'flow-loop-end');
      expect(
        File('build/test-output/flow-loop-start.png').readAsBytesSync(),
        orderedEquals(
          File('build/test-output/flow-loop-end.png').readAsBytesSync(),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('toggle-current-flow')));
      await tester.pump();
      expect(clock.isAnimating, isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(clock.isAnimating, isFalse);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(clock.isAnimating, isTrue);
      await tester.tap(find.byKey(const ValueKey('nav-results')));
      await tester.pumpAndSettle();
      expect(clock.isAnimating, isFalse);
      expect(backend.requests.where((r) => r['op'] == 'simulate').length, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets('Reduced motion keeps current arrows still', (tester) async {
    await mount(tester, FlowBackend(), const Size(390, 844));
    await tester.tap(find.byKey(const ValueKey('run-simulation')));
    await tester.pumpAndSettle();
    final flow =
        tester
                .widget<CustomPaint>(
                  find.byKey(const ValueKey('schematic-paint')),
                )
                .foregroundPainter!
            as CurrentFlowPainter;
    expect((flow.clock as AnimationController).isAnimating, isFalse);
    expect(flow.result['wires'], isNotEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('An open switch does not start a current animation', (
    tester,
  ) async {
    final backend = FlowBackend()
      ..recovered =
          jsonDecode(File('examples/switch.sc.json').readAsStringSync())
              as Map<String, dynamic>;
    await mount(tester, backend, const Size(390, 844), animations: true);
    await tester.tap(find.byKey(const ValueKey('run-simulation')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final flow =
        tester
                .widget<CustomPaint>(
                  find.byKey(const ValueKey('schematic-paint')),
                )
                .foregroundPainter!
            as CurrentFlowPainter;
    expect((flow.clock as AnimationController).isAnimating, isFalse);
    expect(
      (flow.result['wires'] as List).every(
        (w) => !CurrentFlowPainter.carriesCurrent(w['current']),
      ),
      isTrue,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
    'Playback speed changes timing without overriding reduced motion',
    (tester) async {
      await mount(tester, FlowBackend(), const Size(390, 844));
      await tester.tap(find.byKey(const ValueKey('run-simulation')));
      await tester.pumpAndSettle();
      final flow =
          tester
                  .widget<CustomPaint>(
                    find.byKey(const ValueKey('schematic-paint')),
                  )
                  .foregroundPainter!
              as CurrentFlowPainter;
      final clock = flow.clock as AnimationController;
      await tester.tap(find.byKey(const ValueKey('flow-speed')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('2×').last);
      await tester.pumpAndSettle();
      expect(clock.duration, const Duration(seconds: 5));
      expect(clock.isAnimating, isFalse);
      await tester.tap(find.byKey(const ValueKey('flow-speed')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('0.5×').last);
      await tester.pumpAndSettle();
      expect(clock.duration, const Duration(seconds: 20));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets('RC analysis keeps its voltage and current waveform visible', (
    tester,
  ) async {
    final backend = FlowBackend()
      ..recovered =
          jsonDecode(File('examples/rc.sc.json').readAsStringSync())
              as Map<String, dynamic>;
    await mount(tester, backend, const Size(390, 844));
    await tester.tap(find.byKey(const ValueKey('nav-results')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Transient'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('run-simulation')));
    await tester.pumpAndSettle();
    final chart = find.byWidgetPredicate(
      (w) => w is CustomPaint && w.painter is ResultChart,
    );
    await tester.scrollUntilVisible(
      chart,
      140,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    ResultChart plot() =>
        tester.widget<CustomPaint>(chart).painter! as ResultChart;
    expect(plot().samples.length, 201);
    expect(plot().component, 'C1');
    expect(plot().metric, 'voltage');
    final last = plot().samples.last['components'] as List;
    expect(
      last.firstWhere((c) => c['id'] == 'C1')['voltage'],
      greaterThan(4.9),
    );
    await tester.ensureVisible(chart);
    await tester.pumpAndSettle();
    await tester.drag(chart, const Offset(48, 0));
    await tester.pumpAndSettle();
    expect(plot().cursor, isNotNull);
    await capture(tester, 'analysis-transient');
    await tester.ensureVisible(find.text('Current').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Current').last);
    await tester.pumpAndSettle();
    expect(plot().metric, 'current');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  CircuitPainter drawing(WidgetTester t) =>
      t
              .widget<CustomPaint>(
                find.byKey(const ValueKey('schematic-paint')),
              )
              .painter!
          as CircuitPainter;
  testWidgets(
    'Inline assistant previews the selected part, applies and undoes',
    (t) async {
      await mount(t, FlowBackend(), const Size(390, 844));
      await t.tap(find.byKey(const ValueKey('assist-status')));
      await t.pumpAndSettle();
      final scene = t.renderObject<RenderBox>(
        find.byKey(const ValueKey('schematic-paint')),
      );
      await t.tapAt(scene.localToGlobal(const Offset(450, 180)));
      await t.pumpAndSettle();
      expect(find.text('Read'), findsOneWidget);
      await t.tap(find.text('Read'));
      await t.pumpAndSettle();
      expect(find.textContaining('4.0 mA'), findsOneWidget);
      await t.enterText(find.byType(TextField), 'double it');
      await t.testTextInput.receiveAction(TextInputAction.send);
      await t.pumpAndSettle();
      expect(find.text('PREVIEW'), findsOneWidget);
      expect(find.textContaining('4.0 mA → 3.0 mA'), findsOneWidget);
      expect(componentsOf(drawing(t).project)[1]['value'], 2000);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(componentsOf(drawing(t).project)[1]['value'], 1000);
      await t.enterText(find.byType(TextField), 'double it');
      await t.tap(find.byTooltip('Send request'));
      await t.pumpAndSettle();
      await t.tap(find.text('Apply & run'));
      await t.pumpAndSettle();
      expect(componentsOf(drawing(t).project)[1]['value'], 2000);
      await t.tap(find.text('Undo'));
      await t.pumpAndSettle();
      expect(componentsOf(drawing(t).project)[1]['value'], 1000);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets('Short highlighted and fixed in place on a narrow phone', (
    t,
  ) async {
    final b = FlowBackend()
      ..recovered = jsonDecode(
        File('examples/divider.sc.json').readAsStringSync(),
      );
    wiresOf(b.recovered!).add({'from': 'V1:0', 'to': 'V1:1'});
    await mount(t, b, const Size(320, 640));
    await t.tap(find.byKey(const ValueKey('run-simulation')));
    await t.pumpAndSettle();
    expect(drawing(t).faultId, 'V1');
    await capture(t, 'inline-repair');
    await t.tap(find.text('Fix it'));
    await t.pumpAndSettle();
    expect(drawing(t).faultId, isNull);
    expect(drawing(t).result, isNotNull);
    await t.tap(find.text('Undo'));
    await t.pumpAndSettle();
    expect(drawing(t).faultId, 'V1');
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Complete an edit in two messages and undo it', (t) async {
    await mount(t, FlowBackend(), const Size(390, 844));
    await t.tap(find.byKey(const ValueKey('assist-status')));
    await t.pumpAndSettle();
    Future<void> send(String words) async {
      await t.enterText(find.byType(TextField), words);
      await t.testTextInput.receiveAction(TextInputAction.send);
      await t.pumpAndSettle();
    }

    await send('add a 2k resistor to R2');
    expect(find.textContaining('series or parallel'), findsOneWidget);
    await send('parallel');
    expect(componentsOf(drawing(t).project), hasLength(5));
    await t.tap(find.text('Apply & run'));
    await t.pumpAndSettle();
    expect(drawing(t).selected, 'R3');
    await send('change it');
    await send('3.3k');
    expect(componentsOf(drawing(t).project).last['value'], 3300);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    await send('remove it');
    await t.tap(find.text('Apply & run'));
    await t.pumpAndSettle();
    expect(componentsOf(drawing(t).project), hasLength(4));
    await t.tap(find.text('Undo'));
    await t.pumpAndSettle();
    expect(componentsOf(drawing(t).project), hasLength(5));
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'Two voltage sources, three resistors and a grounded shared rail',
    (t) async {
      final channel = const MethodChannel('short_circuit/image');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final file = File('assets/brand/icon-192.png');
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => file.readAsBytesSync(),
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final p =
          jsonDecode(File('examples/junction.sc.json').readAsStringSync())
              as Map<String, dynamic>;
      final netlist = copyProject(p);
      netlist.remove('wires');
      final nets = {
        'V1': ['left', '0'],
        'R1': ['left', 'junction'],
        'R2': ['junction', '0'],
        'R3': ['junction', 'right'],
        'V2': ['right', 'GND'],
        'G1': ['0'],
      };

      for (final part in componentsOf(netlist)) {
        part['nodes'] = nets[part['id']];
      }
      String? sent;
      final fake = Gemini(
        transport: (key, body) async {
          if (sent == null) {
            sent = jsonEncode(body);
            throw const GeminiBusy(503);
          }
          expect(jsonEncode(body), sent);
          expect(jsonEncode(body['generationConfig']), contains('nodes'));
          return {
            'candidates': [
              {
                'content': {
                  'parts': [
                    {
                      'text': jsonEncode({
                        ...netlist,
                        'kind': 'new',
                        'message': 'Two DC sources',
                        'checks': 'Check polarity',
                      }),
                    },
                  ],
                },
              },
            ],
          };
        },
      )..begin('test');
      await mount(t, StageBackend(), const Size(390, 844), assistant: fake);
      await t.tap(find.byTooltip('Attach schematic'));
      await t.pumpAndSettle();
      await t.tap(find.text('Choose a schematic'));
      await t.pumpAndSettle();
      await t.tap(find.text('Scan circuit'));
      await t.pump();
      expect(find.textContaining('retry 1 of 2'), findsOneWidget);
      await t.pump(const Duration(seconds: 1));
      await t.pumpAndSettle();
      expect(find.text('PREVIEW'), findsOneWidget);
      await t.tap(find.byType(Checkbox));
      await t.pumpAndSettle();
      await t.tap(find.text('Apply & run'));
      await t.pumpAndSettle();

      for (final frame in [
        drawing(t).result!,
        executeNative({'op': 'simulate', 'project': p})['result'],
      ]) {
        final rows = frame['components'] as List;
        dynamic row(String id) => rows.singleWhere((r) => r['id'] == id);
        expect(row('R2')['voltage'], closeTo(8, 1e-7));
        for (final e in {'R1': 1, 'R2': 2 / 3, 'R3': 1 / 3}.entries) {
          expect(row(e.key)['current'], closeTo(e.value, 1e-7));
        }
      }
      await t.pumpWidget(const SizedBox.shrink());
      await mount(t, StageBackend()..recovered = p, const Size(390, 844));
      await t.tap(find.byKey(const ValueKey('run-simulation')));
      await t.pumpAndSettle();
      await capture(t, 'two-source');
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final empty in [false, true]) {
    testWidgets('Photo editor preserves reference, empty=$empty', (t) async {
      final fake = Gemini(
        transport: (k, b) async {
          if (empty) throw const FormatException('No service.');
          return {
            'candidates': [
              {
                'content': {
                  'parts': [
                    {
                      'text': jsonEncode({
                        'kind': 'new',
                        'message': 'Draft',
                        'checks': 'Check the load',
                        'components': [
                          {
                            'type': 'voltage',
                            'id': 'V1',
                            'value': 5,
                            'x': 100,
                            'y': 300,
                            'rotation': 90,
                            'nodes': ['a', '?'],
                          },
                          {
                            'type': 'resistor',
                            'id': 'R1',
                            'value': -1,
                            'x': 460,
                            'y': 150,
                            'nodes': ['a', '?'],
                          },
                          {'type': 'unsupported', 'id': 'X1'},
                          {
                            'type': 'resistor',
                            'id': 'R1',
                            'value': '2k',
                            'x': 770,
                            'y': 300,
                            'rotation': 90,
                            'nodes': ['?', '0'],
                          },
                        ],
                      }),
                    },
                  ],
                },
              },
            ],
          };
        },
      )..begin('test');
      const channel = MethodChannel('short_circuit/image');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => File('assets/brand/icon-192.png').readAsBytesSync(),
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await mount(t, StageBackend(), const Size(360, 780), assistant: fake);
      await t.tap(find.byTooltip('Attach schematic'));
      await t.pumpAndSettle();
      await t.tap(find.text('Choose a schematic'));
      await t.pumpAndSettle();
      await t.tap(find.text('Scan circuit'));
      await t.pumpAndSettle();

      if (!empty) {
        expect(find.textContaining('Default values: R1'), findsOneWidget);
        await capture(t, 'photo-draft');
      }
      await t.tap(find.text(empty ? 'Draw manually with photo' : 'Edit draft'));
      await t.pumpAndSettle();
      final p = drawing(t).project;
      expect(componentsOf(p).length, empty ? 0 : 3);
      expect(wiresOf(p).length, empty ? 0 : 1);
      expect(drawing(t).result, isNull);

      if (!empty) {
        expect(componentsOf(p).last['id'], 'R2');
        expect(componentsOf(p).last['value'], 2000);
      }
      await t.tap(find.text('Photo'));
      await t.pumpAndSettle();
      expect(find.text('Original schematic'), findsOneWidget);
      await t.pumpWidget(const SizedBox.shrink());
    });
  }
  testWidgets(
    'Import image requires review, uses real C++ then applies and undoes',
    (t) async {
      final fake = Gemini(
        transport: (key, body) async {
          expect(
            body['contents'][0]['parts'][1]['inlineData']['mimeType'],
            'image/jpeg',
          );
          final data = jsonDecode(
            File('examples/led.sc.json').readAsStringSync(),
          );
          return {
            'candidates': [
              {
                'content': {
                  'parts': [
                    {
                      'text': jsonEncode({
                        ...data,
                        'kind': 'new',
                        'message': 'LED circuit',
                        'checks': 'Check LED polarity.',
                      }),
                    },
                  ],
                },
              },
            ],
          };
        },
      )..begin('testing');
      const channel = MethodChannel('short_circuit/image');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => File('assets/brand/icon-192.png').readAsBytesSync(),
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await mount(t, StageBackend(), const Size(390, 844), assistant: fake);
      await t.tap(find.byTooltip('Attach schematic'));
      await t.pumpAndSettle();
      await t.tap(find.text('Choose a schematic'));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Send request'));
      await t.pumpAndSettle();
      expect(find.text('PREVIEW'), findsOneWidget);
      expect(find.text('Edit draft'), findsOneWidget);
      await t.tap(find.byType(Checkbox));
      await t.pumpAndSettle();
      await t.tap(find.text('Apply & run'));
      await t.pumpAndSettle();
      expect(drawing(t).project['title'], 'Imported schematic');
      await t.tap(find.text('Undo'));
      await t.pumpAndSettle();
      expect(drawing(t).project['title'], 'Voltage divider');
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Integrated what-if sweep updates only a copy', (t) async {
    await mount(t, StageBackend(), const Size(390, 844));
    final scene = t.renderObject<RenderBox>(
      find.byKey(const ValueKey('schematic-paint')),
    );
    await t.tapAt(scene.localToGlobal(const Offset(450, 180)));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('What if'));
    await t.pumpAndSettle();
    await t.drag(find.byType(Slider), const Offset(60, 0));
    await t.pumpAndSettle();
    expect(componentsOf(drawing(t).project)[1]['value'], 1000);
    await capture(t, 'what-if');
    await t.tap(find.text('Apply & run'));
    await t.pumpAndSettle();
    expect(componentsOf(drawing(t).project)[1]['value'], greaterThan(1000));
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('Gemini on: edit only R3 in a parallel divider, run and undo', (
    t,
  ) async {
    var calls = 0;
    final ai = Gemini(
      transport: (key, body) async {
        calls++;
        throw StateError('Simple edits must stay on the device');
      },
    )..begin('testing');
    final p =
        jsonDecode(File('examples/divider.sc.json').readAsStringSync())
            as Map<String, dynamic>;
    componentsOf(p).add({
      'id': 'R3',
      'label': 'R3',
      'type': 'resistor',
      'value': 2000,
      'x': 450,
      'y': 40,
      'rotation': 0,
    });
    wiresOf(p).addAll([
      {'from': 'R1:0', 'to': 'R3:0'},
      {'from': 'R1:1', 'to': 'R3:1'},
    ]);
    await mount(
      t,
      StageBackend()..recovered = p,
      const Size(390, 844),
      assistant: ai,
    );
    expect(ai.enabled, isTrue);
    final before = copyProject(drawing(t).project);
    final expected = copyProject(before);
    componentsOf(expected).singleWhere((p) => p['id'] == 'R3')['value'] = 500;
    await t.tap(find.byKey(const ValueKey('assist-status')));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'change R3 to 500 ohm');
    await t.testTextInput.receiveAction(TextInputAction.send);
    await t.pumpAndSettle();
    expect(calls, 0);
    expect(drawing(t).project, expected);
    await t.tap(find.text('Apply & run'));
    await t.pumpAndSettle();
    expect(drawing(t).project, expected);
    final rows = drawing(t).result!['components'] as List;
    num amps(String id) =>
        (rows.singleWhere((p) => p['id'] == id)['current'] as num).abs();
    expect(amps('V1'), closeTo(.005142857, 1e-8));
    expect(amps('R3'), closeTo(.003428571, 1e-8));
    await t.tap(find.text('Undo'));
    await t.pumpAndSettle();
    expect(drawing(t).project, before);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('AC divider restores a live waveform and opens probe view', (
    t,
  ) async {
    final p =
        jsonDecode(File('examples/ac.sc.json').readAsStringSync())
            as Map<String, dynamic>;
    await mount(
      t,
      FlowBackend()..recovered = p,
      const Size(390, 844),
      animations: true,
    );
    await t.tap(find.byKey(const ValueKey('run-simulation')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 420));
    final first = drawing(t).result!['components'][0]['voltage'];
    await t.pump(const Duration(milliseconds: 300));
    expect(drawing(t).result!['components'][0]['voltage'], isNot(first));
    expect(drawing(t).showAmps, isTrue);
    await t.tap(find.byKey(const ValueKey('ac-pause')));
    await t.pumpAndSettle();
    final frozen = drawing(t).result;
    await t.pump(const Duration(milliseconds: 100));
    expect(drawing(t).result, frozen);

    expect(
      find
          .byType(CustomPaint)
          .evaluate()
          .any((e) => (e.widget as CustomPaint).painter is ScopeStrip),
      isTrue,
    );
    await capture(t, 'ac-workspace');
    await t.tap(find.byKey(const ValueKey('nav-results')));
    await t.pumpAndSettle();
    expect(
      find
          .byType(CustomPaint)
          .evaluate()
          .any((e) => (e.widget as CustomPaint).painter is ResultChart),
      isTrue,
    );
    await capture(t, 'ac-results');
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('Inline prompt and setup on a small screen', (t) async {
    await mount(t, StageBackend(), const Size(320, 640));
    await t.tap(find.text('Qwen'));
    await t.pumpAndSettle();
    expect(find.text('Gemini API key'), findsOneWidget);
    await t.tap(find.text('Use Qwen'));
    await t.pumpAndSettle();
    await t.tap(find.text('Ask Short Circuit…'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'what if I double the supply?');
    await t.testTextInput.receiveAction(TextInputAction.send);
    await t.pumpAndSettle();
    expect(find.textContaining('8.0 mA'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(componentsOf(drawing(t).project)[0]['value'], 12);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('Live build animates on a narrow display', (t) async {
    await mount(t, StageBackend(), const Size(320, 640), animations: true);
    await t.tap(find.byTooltip('Fullscreen'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
    await t.ensureVisible(find.text('3 branches'));
    await t.pump();
    await t.tap(find.text('3 branches'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 750));
    await capture(t, 'stage-motion');
    await t.pump(const Duration(seconds: 3));
    expect(find.textContaining('17.0 mA'), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('PNP live wiring demo runs and recovers', (t) async {
    await mount(t, StageBackend(), const Size(390, 844));
    await t.tap(find.byTooltip('Fullscreen'));
    await t.pumpAndSettle();
    Future<void> send(String words) async {
      await t.enterText(find.byType(TextField), words);
      await t.testTextInput.receiveAction(TextInputAction.send);
      await t.pumpAndSettle();

      for (final label in ['Apply & run', 'Apply']) {
        if (find.text(label).evaluate().isNotEmpty) {
          await t.tap(find.text(label));
          await t.pumpAndSettle();
          break;
        }
      }
    }

    await send('Build a 5 V PNP LED switch');
    await send('read Q1');
    expect(find.textContaining('Saturation'), findsOneWidget);
    await capture(t, 'pnp-on');
    await send('open S1');
    await send('read Q1');
    expect(find.textContaining('Cutoff'), findsOneWidget);
    await send('close S1');
    await send('disconnect Q1 base from R2:0');
    expect(find.textContaining('Check wiring'), findsOneWidget);
    await send('fix it');
    await send('read Q1');
    expect(find.textContaining('Saturation'), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('Present, change a branch, catch and repair a fault', (t) async {
    await mount(t, StageBackend(), const Size(390, 844));
    await t.tap(find.byTooltip('Fullscreen'));
    await t.pumpAndSettle();
    await t.tap(find.text('3 branches'));
    await t.pumpAndSettle();
    expect(find.textContaining('17.0 mA'), findsOneWidget);
    await capture(t, 'stage-start');
    await t.tap(find.text('Double branch 2'));
    await t.pumpAndSettle();
    expect(find.text('R2   10.0 mA'), findsOneWidget);
    await t.ensureVisible(find.text('Disconnect R3'));
    await t.pump();
    await t.tap(find.text('Disconnect R3'));
    await t.pumpAndSettle();
    expect(find.textContaining('Check wiring'), findsOneWidget);
    await capture(t, 'stage-fault');
    await t.tap(find.text('C++ trace'));
    await t.pumpAndSettle();
    expect(find.textContaining('CircuitFault& fault'), findsOneWidget);
    await capture(t, 'stage-trace');
    await t.tap(find.text('Back to circuit'));
    await t.pumpAndSettle();
    await t.tap(find.text('Fix it'));
    await t.pumpAndSettle();
    expect(find.textContaining('Check wiring'), findsNothing);
    await t.tap(find.byTooltip('Exit fullscreen'));
    await t.pumpAndSettle();
    expect(componentsOf(drawing(t).project), hasLength(5));
    await t.pumpWidget(const SizedBox.shrink());
  });
}

class StageBackend extends FakeBackend {
  @override
  Future<Map<String, dynamic>> call(Map<String, dynamic> q) async {
    if (['review', 'simulate', 'design'].contains(q['op'])) {
      return executeNative(q);
    }
    return super.call(q);
  }

}
