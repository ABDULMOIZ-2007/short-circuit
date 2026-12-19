import 'package:flutter_test/flutter_test.dart';
import 'package:short_circuit/assistant.dart';
import 'package:short_circuit_core/short_circuit_core.dart';
import 'package:short_circuit/lab.dart';
import 'package:flutter/material.dart';

void main() {
  Future<Data> call(Data data) async => executeNative(data);
  final p = buildDesign('divider', 12, [1000, 2000], 0);
  test(
    'Assistant checks parallel and total currents against native simulation',
    () async {
      for (final each in [true, false]) {
        final d = await ask(
          '5 V two parallel branches 2 mA ${each ? "each" : "total"}',
          p,
          call,
        );
        final f = executeNative({
          'op': 'simulate',
          'project': d.project,
        })['result'];
        expect(
          f['components'][1]['current'],
          closeTo(each ? 0.002 : .001, 1e-9),
        );
        expect(
          f['components'][2]['current'],
          closeTo(each ? 0.002 : .001, 1e-9),
        );
      }
      expect(
        (await ask('5 V two parallel branches 2 mA', p, call)).project,
        isNull,
      );
    },
  );
  test('Generated circuits solve and edits leave original intact', () async {
    for (final s in [
      '12 V parallel 2 mA, 5 mA and 10 mA',
      '12 V to 5 V divider',
      '5 V RC, 10 kΩ, 1 s time constant',
      '9 V LED 2 V 15 mA',
      '5 V series 2 resistors at 1 mA',
      'Set R1 to 2.2 kΩ',
    ]) {
      final a = await ask(s, p, call);
      expect(a.project, isNotNull, reason: s + a.text);
    }
    expect(p['components'][2]['value'], 1000);
  });
  test('Changing one parallel current leaves the other branch alone', () async {
    final original = buildDesign('parallel', 5, [2500, 2500], 0);
    final proposal = await ask(
      'Double the current in branch two',
      original,
      call,
    );
    final frame = executeNative({
      'op': 'simulate',
      'project': proposal.project,
    })['result'];
    expect(frame['components'][1]['current'], closeTo(.002, 1e-10));
    expect(frame['components'][2]['current'], closeTo(.004, 1e-10));
    expect(original['components'][3]['value'], 2500);
  });
  test('Unloaded divider meets nominal 2 percent target', () async {
    final d = await ask('12 V to 5 V divider', p, call);
    final r = executeNative({'op': 'simulate', 'project': d.project})['result'];
    expect(r['nodeVoltages']['R2:0'], closeTo(5, .10));
  });
  test('Divider distribution stays within tolerance limits', () {
    final values =
        executeNative({
              'op': 'tolerance',
              'project': p,
              'a': 'R2:0',
              'b': 'G1:0',
              'fraction': .05,
            })['result']
            as List;
    expect(values.length, 1000);
    expect(values, everyElement(inInclusiveRange(7.72, 8.28)));
  });
  testWidgets('Preview and probe a generated design', (t) async {
    final design = await ask('5 V two parallel branches 2 mA each', p, call);
    await t.pumpWidget(MaterialApp(home: Lab(design.project!, call, false)));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('Voltmeter'), findsOneWidget);
  });

  testWidgets('Phone lab tools and hidden fault', (t) async {
    t.view.physicalSize = const Size(360, 760);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(MaterialApp(home: Lab(p, call, false, dayMode: true)));
    Future<void> step() async {
      await t.pump();
      await t.pump(const Duration(milliseconds: 350));
    }

    Future<void> tap(String name) async {
      final f = find.text(name);
      await t.ensureVisible(f);
      await step();
      await t.tap(f);
      await step();
    }

    await step();
    await tap('Scope');
    await tap('Capture 50.0 ms');
    expect(find.text('Cursor'), findsOneWidget);
    await tap('Share');
    expect(find.text('Scan circuit QR'), findsOneWidget);
    await tap('Faults');
    await tap('New hidden fault');
    await tap('Probe R2');
    expect(find.textContaining('A − B'), findsOneWidget);

    for (final n in [1, 2, 3]) {
      await tap('Choose R$n');
    }
    expect(find.textContaining('Correct.'), findsOneWidget);
  });
}
