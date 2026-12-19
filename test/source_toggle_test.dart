import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:short_circuit/component_editor.dart';

void main() {
  for (final t in ['voltage', 'current']) {
    for (final hz in [null, 0, 5000]) {
      testWidgets('$t from $hz Hz to sine and apply', (tester) async {
        Map<String, dynamic>? result;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ComponentEditor(
                component: {
                  'id': 'V1',
                  'label': 'V1',
                  'type': t,
                  'value': 1,
                  'hz': ?hz,
                },
                onApply: (data) => result = data,
              ),
            ),
          ),
        );
        if (hz != 5000) {
          await tester.tap(find.text('AC sine'));
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull);
        final field = find.byKey(const ValueKey('hz'));
        await tester.ensureVisible(field);
        await tester.enterText(field, '1500');
        final apply = find.byKey(const ValueKey('apply-component'));
        await tester.ensureVisible(apply);
        await tester.pumpAndSettle();
        await tester.tap(apply);
        await tester.pumpAndSettle();
        expect(result?['hz'], 1500);
      });
    }
  }
}
