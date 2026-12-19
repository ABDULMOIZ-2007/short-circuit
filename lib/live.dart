import 'dart:math' as math;
import 'package:flutter/material.dart';

import 'assistant.dart';

import 'current_flow.dart';
import 'project_view.dart';
import 'design_system.dart';

part 'stage_painter.dart';

const _blue = Color(0xff76cdff),
    _gold = Color(0xffffc571),
    _red = Color(0xffff826f);

void explainException(BuildContext context, Data e) {
  final name = e['exception'];
  final typed = name == 'OpenTerminal' || name == 'ShortedSource';
  showModalBottomSheet<void>(
    context: context,
    backgroundColor: surfaceDeep,
    builder: (context) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'C++   /   AssistantReview::inspect',
              style: technical(color: accent),
            ),
            const SizedBox(height: 14),
            Text(
              name,
              style: const TextStyle(
                fontSize: 24,
                color: _red,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              typed
                  ? 'try {\n  Circuit circuit(project);\n  checkPins(circuit);\n  // Solve '
                    'only after validation\n} catch (const CircuitFault& fault) {\n  '
                    'report["part"] = fault.part();\n  report["message"] = fault.what();\n}'
                  : 'catch (const std::exception& error)',
              style: technical(size: 12, color: softWhite),
            ),
            const SizedBox(height: 18),
            Text(
              typed
                  ? 'The engine threw $name for ${e["part"]}. The catch block handles it '
                    'through the base class CircuitFault. The overridden name() identifies '
                    'the fault.'
                  : 'The solver reported a problem before returning readings.',
            ),
            const SizedBox(height: 12),
            Text(e['message'], style: const TextStyle(color: _red)),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Back to circuit'),
            ),
          ],
        ),
      ),
    ),
  );
}
