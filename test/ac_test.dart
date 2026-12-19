import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:short_circuit_core/short_circuit_core.dart';
import 'package:short_circuit/project_view.dart';

void main() {
  for (final type in ['voltage', 'current']) {
    test('$type sine, phase, offset and DC point', () {
      final p =
          jsonDecode(File('examples/divider.sc.json').readAsStringSync())
              as Map<String, dynamic>;
      final v = componentsOf(p).first;
      v.addAll({
        'type': type,
        'hz': 1000,
        'value': 2.0,
        'offset': 1.0,
        'phase': 90.0,
      });
      final field = type == 'voltage' ? 'voltage' : 'current';
      final dc = executeNative({'op': 'simulate', 'project': p})['result'];
      expect(dc['components'][0][field], closeTo(1, 1e-6));
      final frame = executeNative({
        'op': 'transient',
        'project': p,
        'duration': .001,
        'steps': 100,
      })['result'];
      final samples = frame['samples'];
      expect(
        frame[type == 'voltage' ? 'rmsV' : 'rmsA'],
        closeTo(1.732050807568877, 1e-6),
      );
      expect(
        frame['meanPower'],
        closeTo(type == 'voltage' ? 0.001 : 9000, 1e-6),
      );

      for (final x in {0: 3, 25: 1, 50: -1, 75: 1, 100: 3}.entries) {
        expect(samples[x.key]['components'][0][field], closeTo(x.value, 1e-6));
      }
      expect(
        () => executeNative({
          'op': 'transient',
          'project': p,
          'duration': 1,
          'steps': 100,
        }),
        throwsStateError,
      );
    });
  }
}
