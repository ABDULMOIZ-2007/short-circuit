import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'package:ffi/ffi.dart';
import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/material.dart';
import 'project_view.dart';

const violet = Color(0xffb19aff);
const modelBytes = 1107409472;
const modelUrl =
    'https://huggingface.co/unsloth/Qwen3-1.7B-GGUF/resolve/d7f544eead698dbd1f15126ef60b45a1e1933222/Qwen3-1.7B-Q4_K_M.gguf';

Future<File> modelFile() async =>
    File('${(await getApplicationSupportDirectory()).path}/qwen3-1.7b-q4.gguf');

String generateQwen(String path, String prompt) {
  final lib = DynamicLibrary.open('libqwen.so');
  final run = lib
      .lookupFunction<
        Int32 Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Uint8>, Int32),
        int Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Uint8>, int)
      >('sc_generate');
  final file = path.toNativeUtf8(),
      input = prompt.toNativeUtf8(),
      output = calloc<Uint8>(8192);
  try {
    final n = run(file, input, output, 8192);

    if (n < 0) {
      throw FormatException(
        n == -2
            ? 'Shorten the request or use a smaller circuit.'
            : 'Qwen could not finish. Try a shorter request.',
      );
    }
    return utf8.decode(output.asTypedList(n)).trim();
  } finally {
    malloc.free(file);
    malloc.free(input);
    calloc.free(output);
  }
}

Future<String?> askQwen(
  String text,
  Map<String, dynamic> project,
  String? selected,
  List history,
) async {
  if (!Platform.isAndroid) return null;
  final file = await modelFile();

  if (!await file.exists() || await file.length() != modelBytes) return null;
  final path = file.path;
  final context = jsonEncode({
    'parts': [
      for (final c in componentsOf(project)) [c['id'], c['type'], c['value']],
    ],
    'wires': wiresOf(project),
    'selected': selected,
    'previous': history.lastOrNull,
    'request': text,
  }).replaceAll('<|', '');
  final prompt =
      '<|im_start|>system\n'
      'You are a circuit tutor. Explain questions in 2 short sentences. For edits '
      'output ONLY one command starting with CMD: using the requested IDs and '
      'units, like CMD: change R2 to 470 ohm or CMD: add a 1k resistor across R1 or'
      ' CMD: build 2 parallel branches at 5V 2mA each or CMD: fix it. Do not claim '
      'edits or measurements. Ask if unclear. /no_think<|im_end|>\n'
      '<|im_start|>user\n'
      '$context<|im_end|>\n'
      '<|im_start|>assistant\n'
      '<think>\n'
      '\n'
      '</think>\n'
      '\n';
  return Isolate.run(() => generateQwen(path, prompt));
}

class ModelControl extends StatefulWidget {
  const ModelControl({super.key});

  @override
  State<ModelControl> createState() => _ModelControlState();

}

class _ModelControlState extends State<ModelControl> {
  bool installed = false, loading = false;
  String note = 'Optional · 1.11 GB · Basic edits work without a download.';
  double progress = 0;
  HttpClient? client;

  @override
  void initState() {
    super.initState();
    check();
  }

  Future<void> check() async {
    if (!Platform.isAndroid) return;
    final file = await modelFile();
    final ok = await file.exists() && await file.length() == modelBytes;

    if (mounted) setState(() => installed = ok);
  }

  @override
  void dispose() {
    client?.close(force: true);
    super.dispose();
  }

  Future<void> toggle() async {
    setState(() {
      loading = true;
      progress = 0;
      note = installed
          ? 'Removing…'
          : 'Keep this window open while downloading.';
    });
    File? incomplete;

    try {
      final file = await modelFile();

      if (installed) {
        await Isolate.run(() => generateQwen('', ''));
        await file.delete();
        installed = false;
        note = 'Download removed.';
      } else {
        final temp = File('${file.path}.partial');
        incomplete = temp;
        client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
        final response = await (await client!.getUrl(
          Uri.parse(modelUrl),
        )).close();
        if (response.statusCode != 200) throw const FormatException();
        int received = 0;
        final stream = response.timeout(const Duration(seconds: 45)).map((
          data,
        ) {
          received += data.length;
          if (received > modelBytes || !mounted) throw const FormatException();
          if (received / modelBytes - progress > .005) {
            setState(() => progress = received / modelBytes);
          }
          return data;
        });
        await stream.pipe(temp.openWrite());
        if (mounted) {
          setState(() {
            progress = 1;
            note = 'Checking model integrity…';
          });
        }
        if (received != modelBytes ||
            (await sha256.bind(temp.openRead()).first).toString() !=
                'b139949c5bd74937ad8ed8c8cf3d9ffb1e99c866c823204dc42c0d91fa181897') {
          throw const FormatException();
        }
        await temp.rename(file.path);
        installed = true;
      }
    } catch (_) {
      try {
        if (incomplete != null && await incomplete.exists()) {
          await incomplete.delete();
        }
      } on FileSystemException {
        /* Retry overwrites the partial file. */
      }
      note = 'Could not finish. Check storage and Wi-Fi, then retry.';
    } finally {
      client?.close(force: true);

      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !loading,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Qwen 3  ·  Offline',
          style: TextStyle(fontWeight: FontWeight.bold, color: violet),
        ),
        Text(
          installed && !loading ? '1.7B · Verified on this device' : note,
          style: const TextStyle(fontSize: 12),
        ),
        if (loading) LinearProgressIndicator(value: progress, color: violet),
        TextButton(
          onPressed: loading ? () => client?.close(force: true) : toggle,
          child: Text(
            loading
                ? 'Cancel  ${(progress * 100).round()}%'
                : installed
                ? 'Remove model'
                : 'Download Qwen',
          ),
        ),
        const Divider(),
      ],
    ),
  );

}
