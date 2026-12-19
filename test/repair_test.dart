import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:short_circuit/assistant.dart';
import 'package:short_circuit/diagnosis.dart';
import 'package:short_circuit/main.dart';
import 'package:short_circuit/project_view.dart';
import 'package:short_circuit_core/short_circuit_core.dart';

void main() {
  Future<Data> call(Data q) async => executeNative(q);
  Data circuit() => buildDesign('parallel', 5, [2500, 2500], 0);
  Data shorted() {
    final p = circuit();
    wiresOf(p).add({'from': 'V1:1', 'to': 'V1:0'});

    return p;
  }

  test('Short is located, then removed only on request', () async {
    final p = shorted();
    expect(inspectCircuit(p)!.wire, 5);

    for (final s in [
      "what's wrong with this",
      "don't fix it",
      "how do I fix it?",
      "fix R2",
      "never repair this",
      "is my circuit correct?",
    ]) {
      expect((await ask(s, p, call)).project, isNull, reason: s);
    }
    for (final s in [
      'fix it',
      'can you please repair this circuit',
      'this fault please resolve',
      'fixit',
    ]) {
      final a = await ask(s, p, call);
      expect(a.repaired, isTrue, reason: a.text);
      expect(inspectCircuit(a.project!), isNull);
      expect(wiresOf(p), hasLength(6));
    }
  });
  test('Return, bypass and missing ground repairs solve', () async {
    final open = circuit(),
        bypass = circuit(),
        ground = circuit(),
        gap = circuit();
    wiresOf(open).removeLast();
    wiresOf(bypass).removeLast();
    wiresOf(bypass).add({'from': 'R2:1', 'to': 'R2:0'});
    wiresOf(ground).removeAt(0);
    wiresOf(ground).firstWhere((w) => w['to'] == 'G1:0')['to'] = 'V1:1';
    componentsOf(ground).removeAt(1);
    wiresOf(gap).removeAt(1);
    final source = circuit(),
        chain = buildDesign('series', 5, [500, 500], 0),
        shunt = circuit();
    wiresOf(source).removeAt(0);
    wiresOf(chain).removeLast();
    wiresOf(shunt).add({'from': 'R1:0', 'to': 'R1:1'});

    for (final p in [open, ground, source, chain, shunt]) {
      final a = await ask('fix it', p, call);
      expect(a.repaired, isTrue, reason: a.text);
    }
    expect(inspectCircuit(bypass)!.id, 'R2');
    expect((await ask('fix it', bypass, call)).project, isNull);
    expect((await ask('fix it', gap, call)).project, isNull);
  });
  test(
    'Ambiguous faults and failed verification leave the original alone',
    () async {
      final p = circuit();
      wiresOf(p).clear();
      expect((await ask('fix it', p, call)).project, isNull);
      expect(
        (await ask(
          'fix it',
          shorted(),
          (q) async => throw StateError('no solution'),
        )).project,
        isNull,
      );
      expect((await ask('fix it', circuit(), call)).project, isNull);
    },
  );
  test('Different word orders, unit names and typos', () async {
    for (final s in [
      '2 mA each on 3 parallel branches from 5V',
      'from five volts, three paralel branches each two milliamps',
      'parallel branches 3 each 2ma source 5v',
    ]) {
      final a = await ask(s, circuit(), call);
      expect(a.project, isNotNull, reason: s + a.text);
      expect(componentsOf(a.project!), hasLength(5), reason: s);
      expect(componentsOf(a.project!).last['value'], 2500);
    }
    for (final s in [
      '2.2 kΩ please set R1',
      'R1 to 2.2k change please',
      'make resistor one 2.2 kiloohms',
    ]) {
      final a = await ask(s, circuit(), call);
      expect(a.project, isNotNull, reason: s + a.text);
      expect(componentsOf(a.project!)[2]['value'], 2200);
    }
  });
  testWidgets('Inspect a failed simulation and return a corrected circuit', (
    t,
  ) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      MaterialApp(
        theme: shortCircuitTheme(),
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Workbench(
            projectDirectory: 'test',
            nativeRequest: (q) async {
              if (q['op'] == 'restore') {
                return {'project': shorted(), 'dirty': true};
              }
              if (q['op'] == 'checkpoint') return {'ok': true};
              return call(q);
            },
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('assist-status')));
    await t.pumpAndSettle();
    expect(find.textContaining('V1 is shorted'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'fix it');
    await t.tap(find.byTooltip('Send request'));
    await t.pumpAndSettle();
    final painter =
        t
                .widget<CustomPaint>(
                  find.byKey(const ValueKey('schematic-paint')),
                )
                .painter
            as CircuitPainter;
    expect(inspectCircuit(painter.project), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
