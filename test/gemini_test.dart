import 'dart:io';
import 'dart:typed_data';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:short_circuit/gemini.dart';
import 'package:short_circuit/inline_assist.dart';
import 'package:short_circuit/assistant.dart';
import 'package:short_circuit/project_view.dart';
import 'package:short_circuit_core/short_circuit_core.dart';

void main() {
  test('Interrupted photo retains only complete parts', () {
    final value = Gemini.readPhoto(
      '{"components":[{"type":"resistor","id":"R1","value":250,"nodes":["a","b"]},{"id":"R2"',
    );
    final draft = Gemini.photoDraft(value);
    expect(componentsOf(draft.project!).single['value'], 250);
    expect(draft.runAfter, isFalse);
  });
  final p = buildDesign('series', 12, [1000, 2000], 0);
  Data response() => {
    'kind': 'new',
    'message': 'Voltage divider',
    'checks': 'Confirm both resistances.',
    ...copyProject(p),
  };
  Future<Data> call(Data data) async => executeNative(data);
  Data envelope(Data d) => {
    'candidates': [
      {
        'content': {
          'parts': [
            {'text': jsonEncode(d)},
          ],
        },
      },
    ],
  };
  test(
    'HTTP 503 discovers alternate Flash model and resends identical image',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      addTearDown(() async {
        client.close(force: true);
        await server.close(force: true);
      });
      final calls = <String>[], bodies = <String>[];
      server.listen((req) async {
        calls.add(req.uri.path);
        expect(req.headers.value('x-goog-api-key'), 'test-key');
        if (req.method == 'GET') {
          req.response.write(
            jsonEncode({
              'models': [
                for (final n in [
                  'gemini-3-flash-image',
                  'gemini-3-flash',
                  'gemini-3-pro',
                ])
                  {
                    'name': 'models/$n',
                    'supportedGenerationMethods': ['generateContent'],
                  },
              ],
            }),
          );
        } else {
          bodies.add(await utf8.decoder.bind(req).join());
          if (bodies.length == 1) {
            req.response.statusCode = 503;
          } else {
            req.response.write(jsonEncode(envelope(response())));
          }
        }
        await req.response.close();
      });
      final ai = Gemini()..begin('test-key');
      final result = await HttpOverrides.runZoned(
        () =>
            ai.ask('scan', p, null, call, image: Uint8List.fromList([1, 2, 3])),
        createHttpClient: (_) => LocalClient(client, server.port),
      );
      expect(result.project, isNotNull);
      expect(calls.length, 3);
      expect(calls.last, endsWith('/gemini-3-flash:generateContent'));
      expect(bodies.last, bodies.first);
      expect(bodies.last, contains('AQID'));
    },
  );
  test('Consistent outage stops at three attempts', () async {
    int attempts = 0;
    final ai = Gemini(
      transport: (_, payload) async {
        attempts++;
        throw const GeminiBusy(503);
      },
    )..begin('test');
    await expectLater(
      ai.deliver({}, true, null, null),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('Photo kept'),
        ),
      ),
    );
    expect(attempts, 3);
  });
  test(
    'Image payload has no drawing or chat history. Native solver checks proposal',
    () async {
      final original = copyProject(p);
      final ai = Gemini(
        transport: (key, q) async {
          final body = jsonEncode(q);
          expect(body, contains('image/jpeg'));
          expect(body, contains('AQID'));
          expect(body, isNot(contains('secretRequest')));
          expect(body, isNot(contains('privateKey')));
          expect(body, isNot(contains('secretDrawing')));
          return envelope(response());
        },
      )..begin('privateKey');
      original['title'] = 'secretDrawing';
      ai.remember(original['id'], 'secretRequest', 'no');
      final a = await ai.ask(
        'import',
        original,
        null,
        call,
        image: Uint8List.fromList([1, 2, 3]),
      );
      expect(a.project!['id'], isNot(original['id']));
      expect(a.text, contains('4.0 mA'));
      expect(a.repaired, isFalse);
      expect(original['title'], 'secretDrawing');
    },
  );
  test(
    'Context includes actual readings, selection and scoped memory',
    () async {
      final ai = Gemini(
        transport: (key, q) async {
          final text = q['contents'][0]['parts'][0]['text'];
          final c = jsonDecode(text);
          expect(c['dc'], isNotEmpty);
          expect(c['selected'], 'R2');
          expect(c['history'], hasLength(6));
          expect(text, isNot(contains('directory')));
          return envelope({
            'kind': 'answer',
            'message': 'DC measurement',
            'checks': '',
          });
        },
      )..begin('privateKey');

      for (int i = 0; i < 8; i++) {
        ai.remember(p['id'], 'request $i', 'answer');
      }
      expect((await ai.ask('why?', p, 'R2', call)).project, isNull);
      ai.begin('');
      expect(ai.turns, isEmpty);
      await expectLater(ai.ask('why?', p, 'R2', call), throwsFormatException);
    },
  );
  test('Only direct assignments bypass the model', () {
    expect(directValueCommand('R3=500Ω'), 'change R3 to 500Ω');
    expect(directValueCommand('Set R 3 to 0.5 kΩ.'), 'change R3 to 0.5 kΩ');
    expect(directValueCommand('change it to 1MΩ'), 'change it to 1MΩ');

    for (final text in [
      'why change R3 to 500 ohm?',
      'do not set R3 to 500 ohm',
      'set R3 to 500 and R2 to 1000',
      'add a 500 ohm resistor',
    ]) {
      expect(directValueCommand(text), isNull);
    }
  });
  test(
    'Existing parts retain positions and labels while new layouts are validated',
    () async {
      final original = copyProject(p);
      componentsOf(original).first.addAll({'label': 'Input', 'y': 40.0});
      final d = response()..['kind'] = 'edit';

      for (final part in componentsOf(d)) {
        part.addAll({'x': 0, 'y': 0, 'rotation': 90});
      }
      final edited = await Gemini.decode(d, original, call, false);
      expect(componentsOf(edited.project!), componentsOf(original));
      d['kind'] = 'new';
      await expectLater(
        Gemini.decode(d, original, call, false),
        throwsFormatException,
      );
    },
  );
  test('Compressed photo positions and lowercase IDs survive review', () async {
    final d = response();

    for (final part in componentsOf(d)) {
      part['id'] = part['id'].toString().toLowerCase();
      part.addAll({'x': 5, 'y': 5});
    }
    Gemini.normalizePhoto(d);
    final a = await Gemini.decode(d, p, call, true);
    expect(a.project!['wires'], p['wires']);
    expect(a.text, contains('4.0 mA'));
  });
  test('Photo keeps a draft after a bad wire', () async {
    var calls = 0;
    final ai = Gemini(
      transport: (key, q) async {
        final d = response();
        if (++calls == 1) wiresOf(d).first['from'] = 'Z9:7';
        return envelope(d);
      },
    )..begin('test');
    final result = await ai.ask('scan', p, null, call, image: Uint8List(3));
    expect(calls, 1);
    expect(result.runAfter, isFalse);
    expect(wiresOf(result.project!).any((w) => w['from'] == 'Z9:7'), isFalse);
    expect(result.project, isNotNull);
  });
  test('Reject invalid or unsafe model proposals before applying', () async {
    for (final attack in <void Function(Data)>[
      (d) => d['kind'] = 'delete',
      (d) => d['kind'] = 'edit',
      (d) => d['components'][0]['type'] = 'unknown',
      (d) => d['components'][0]['id'] = '../file',
      (d) => d['components'][2]['value'] = -10,
      (d) => d['wires'][0]['from'] = 'Q9:7',
      (d) => d['wires'].removeLast(),
      (d) => d['wires'].add({'from': 'V1:1', 'to': 'V1:0'}),
      (d) => d['wires'].add(d['wires'][0]),
    ]) {
      final d = response();
      attack(d);
      await expectLater(Gemini.decode(d, p, call, true), throwsFormatException);
    }
  });
  test('No action on truncated or blocked replies', () async {
    final ai = Gemini(transport: (k, q) async => {'candidates': []})
      ..begin('privateKey');
    await expectLater(ai.ask('edit', p, null, call), throwsFormatException);
  });
}

// Exercise the actual HTTP code against a local stub with no external traffic.
class LocalClient implements HttpClient {
  LocalClient(this.inner, this.port);
  final HttpClient inner;

  @override
  set connectionTimeout(Duration? value) => inner.connectionTimeout = value;

  final int port;

  Uri target(Uri u) {
    expect(u.host, 'generativelanguage.googleapis.com');

    return u.replace(scheme: 'http', host: '127.0.0.1', port: port);
  }

  @override
  Future<HttpClientRequest> postUrl(Uri u) => inner.postUrl(target(u));

  @override
  Future<HttpClientRequest> getUrl(Uri u) => inner.getUrl(target(u));

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

}
