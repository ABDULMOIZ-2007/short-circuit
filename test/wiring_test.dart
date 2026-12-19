import 'package:flutter_test/flutter_test.dart';
import 'package:short_circuit/assistant.dart';
import 'package:short_circuit/inline_assist.dart';
import 'package:short_circuit/project_view.dart';
import 'package:short_circuit_core/short_circuit_core.dart';

void main() {
  Future<Data> call(Data q) async => executeNative(q);
  final original = buildDesign('parallel', 5, [1000, 2200], 0);
  Future<Proposal> run(String s, [Data? p]) =>
      planCommands(s, p ?? original, null, call);
  Data q(Data p) =>
      (executeNative({
                'op': 'review',
                'project': p,
              })['result']['frame']['components']
              as List)
          .firstWhere((r) => r['id'] == 'Q1');
  for (final type in ['npn', 'pnp']) {
    for (final v in [3.3, 5, 9, 12, 24]) {
      test('$type $v bias and switch', () async {
        final stage = await run(
          'build a $v V $type common emitter 2mA beta 150',
        );
        expect(stage.project, isNotNull, reason: stage.text);
        expect(q(stage.project!)['state'], 'Active');
        final sw = await run('make a $type LED switch at ${v}V 5 mA');
        expect(sw.project, isNotNull, reason: sw.text);
        expect(q(sw.project!)['state'], 'Saturation');
        final off = await run('open S1', sw.project);
        expect(off.project, isNotNull, reason: off.text);
        expect(q(off.project!)['state'], 'Cutoff');
        final read = await run('read Q1', sw.project);
        expect(read.text, contains('VBE'));
      });
    }
    test('$type pin editing and rollback', () async {
      final p = transistorStage(type, 5, 100, 5, true, true);
      final before = copyProject(p);
      final rail = type == 'npn' ? 'ground' : 'V1+';
      final base = type == 'npn' ? 'R2:1' : 'R2:0';
      final cut = await run(
        'disconnect Q1 emitter from $rail then disconnect base of Q1 from $base',
        p,
      );
      expect(cut.project, isNotNull, reason: cut.text);
      expect(cut.runAfter, false);
      final fix = await run(
        'wire Q1.E to $rail and connect $base to Q1 base',
        cut.project,
      );
      expect(fix.project, isNotNull, reason: fix.text);
      expect(fix.runAfter, true);
      expect(q(fix.project!)['state'], 'Saturation');
      expect((await run('connect Q1 collector to $rail', p)).project, isNull);
      expect((await run('connect Q1 to R1', p)).project, isNull);
      expect(
        (await run(
          'disconnect Q1 emitter from $rail then connect Q1 to R99',
          p,
        )).project,
        isNull,
      );
      expect(p, before);
    });
  }
  test('node checks', () async {
    for (final s in [
      'connect R1:0 to R2:1',
      'connect V1+ to ground',
      'wire R2:0 to V1+',
      'connect R1:2 to ground',
      'do not build a pnp switch',
      'build npn and pnp switch',
      'build 0V npn switch',
    ]) {
      expect((await run(s)).project, isNull, reason: s);
    }
    expect(componentsOf(original), hasLength(4));
  });

  test('repair and auto wire only matching layouts', () async {
    final p = transistorStage('pnp', 9, 120, 8, true, true);
    wiresOf(p).removeAt(2);
    final fix = await run('fix it', p);
    expect(fix.repaired, true, reason: fix.text);
    expect(q(fix.project!)['state'], 'Saturation');
    wiresOf(p).clear();
    final auto = await run('wire everything', p);
    expect(q(auto.project!)['state'], 'Saturation');
    expect(wiresOf(p), isEmpty);
    wiresOf(p).add({'from': 'Q1:1', 'to': 'G1:0'});
    expect((await run('auto wire', p)).project, isNull);
  });
}
