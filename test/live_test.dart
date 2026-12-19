import 'package:flutter_test/flutter_test.dart';
import 'package:short_circuit/assistant.dart';
import 'package:short_circuit/inline_assist.dart';
import 'package:short_circuit/live.dart';
import 'package:short_circuit/project_view.dart';
import 'package:short_circuit_core/short_circuit_core.dart';

void main() {
  Future<Data> call(Data q) async => executeNative(q);
  Data bank() => buildDesign('parallel', 12, [6000, 2400, 1200], 0);
  Data review(Data p) =>
      executeNative({'op': 'review', 'project': p})['result'];
  test('Native exception inheritance and catch, then recover', () async {
    final p = bank();
    expect(review(p)['valid'], true);
    wiresOf(p).removeLast();
    final r = review(p);
    expect(r['exception'], 'OpenTerminal');
    expect(r['part'], 'R3');
    final fix = await planCommands('fix it', p, 'R3', call);
    expect(review(fix.project!)['valid'], true);
    expect(isBank(fix.project!), true);
    wiresOf(p).add({'from': 'V1:0', 'to': 'V1:1'});
    expect(review(p)['exception'], 'ShortedSource');
    expect(review(bank())['valid'], true);
  });
  test('Presentation commands produce actual branch currents', () async {
    final proposal = await planCommands(
      'Design a circuit using a 12V battery with three parallel branches drawing 2mA, 5mA and 10mA.',
      bank(),
      null,
      call,
    );
    expect(proposal.project, isNotNull, reason: proposal.text);
    final p = proposal.project!;
    expect(isBank(p), true);
    final change = await planCommands(
      'Make the second branch draw twice as much current',
      p,
      null,
      call,
    );
    expect(change.focus, 'R2', reason: change.text);
    final updated = review(change.project!)['frame']['components'] as List;
    expect(updated.first['current'].abs(), closeTo(.022, 1e-7));
    final back = await planCommands(
      'halve its current',
      change.project!,
      change.focus,
      call,
    );
    expect(componentsOf(back.project!)[3]['value'], 2400);
  });
  test('Batch uses pronouns and rolls back if one step fails', () async {
    final p = bank();
    final done = await planCommands(
      'set R1 to 3k and change R2 to 2k then double it',
      p,
      null,
      call,
    );
    expect(done.project, isNotNull, reason: done.text);
    expect(componentsOf(done.project!)[3]['value'], 4000);
    expect(
      (await planCommands(
        'set R1 to 1k then remove R99',
        p,
        null,
        call,
      )).project,
      isNull,
    );
    expect(componentsOf(p)[2]['value'], 6000);
  });
}
