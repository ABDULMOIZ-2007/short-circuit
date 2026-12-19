import 'package:flutter_test/flutter_test.dart';
import 'package:short_circuit/assistant.dart';
import 'package:short_circuit/inline_assist.dart';
import 'package:short_circuit/project_view.dart';
import 'package:short_circuit_core/short_circuit_core.dart';

void main() {
  Future<Data> call(Data data) async => executeNative(data);
  final p = buildDesign('divider', 12, [1000, 2000], 0);
  double current(Data project, String id) {
    final f = executeNative({'op': 'simulate', 'project': project})['result'];

    return (f['components'] as List)
        .firstWhere((r) => r['id'] == id)['current']
        .toDouble();
  }

  test('Series insertion changes current without mutating original', () async {
    for (final s in [
      'add a 1k resistor after R1',
      'before R2 insert a 1 kΩ resistor',
      'put 1k in series with R1',
    ]) {
      final a = await ask(s, p, call);
      expect(a.project, isNotNull, reason: s + a.text);
      expect(current(a.project!, 'R3'), closeTo(.003, 1e-9));
      expect(current(p, 'R1'), closeTo(.004, 1e-9));
    }
  });
  test('Parallel insertion and deletion keep the shared nodes', () async {
    final a = await ask('add a 2k resistor across R2', p, call);
    expect(current(a.project!, 'R3'), closeTo(.003, 1e-9));
    final b = await ask('remove R2', a.project!, call);
    expect(current(b.project!, 'R3'), closeTo(.004, 1e-9));
  });
  test('Replace, change and remove using context', () async {
    final a = await ask('replace R2 with an LED', p, call);
    expect(a.focus, 'LED1', reason: a.text);
    expect(current(a.project!, 'LED1'), greaterThan(0));
    final b = await contextualAsk(
      'change it to 1.9 V',
      a.project!,
      a.focus,
      call,
    );
    expect(componentsOf(b.project!).last['value'], 1.9);
    final c = await contextualAsk('remove it', b.project!, b.focus, call);
    expect(c.runAfter, false);
    expect(
      wiresOf(c.project!).any((w) => w.toString().contains('LED1')),
      false,
    );
  });
  test('Unit conversion and unwired additions', () async {
    for (final s in ['add a 10 µF capacitor', 'place capacitor 10uf']) {
      final a = await ask(s, p, call);
      expect(a.runAfter, false, reason: a.text);
      expect(componentsOf(a.project!).last['value'], closeTo(.00001, 1e-12));
    }
    final a = await ask('change V1 to 9 volts', p, call);
    expect(current(a.project!, 'R1'), closeTo(.003, 1e-9));
  });
  test('Avoid destructive guesses', () async {
    for (final s in [
      "don't remove it",
      'delete R88',
      'remove R1 and R2',
      'change R1 to 3uF',
      'replace R1 with an NPN',
      'add R1',
      'add a resistor across R9',
      'remove the wire',
      'remove all resistors',
    ]) {
      final a = await contextualAsk(s, p, 'R1', call);
      expect(a.project, isNull, reason: s + a.text);
    }
  });
}
