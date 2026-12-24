import "dart:async";
import "dart:io";
import "dart:isolate";

import "package:crypto/crypto.dart";

import "../domain/speech.dart";

typedef ModelFile = ({String name, int bytes, String sha256});
typedef SpeechModel = ({String id, String base, List<ModelFile> files});

/// Kroko's English streaming Zipformer (CC BY-SA), as converted by the
/// sherpa-onnx project. The address names an exact revision, and every file
/// is checked against its hash before it is used.
const SpeechModel speechModel = (
  id: "kroko-en-2025-08-06",
  base: "https://huggingface.co/csukuangfj/sherpa-onnx-streaming-zipformer-en-kroko-2025-08-06/resolve/572aaf4e2e0c603c3fc2a574d096e755a178faa1",
  files: [
    (
      name: "tokens.txt",
      bytes: 6310,
      sha256:
          "396dbeb5f4858875690716084f54e90d339679d0ba3e6b5b584f3d7589254d2d",
    ),
    (
      name: "joiner.onnx",
      bytes: 336817,
      sha256:
          "d406f616736350e2a7df3e39398b78eb2fc1a2ca6973a19d3853fa3227e25b52",
    ),
    (
      name: "decoder.onnx",
      bytes: 617488,
      sha256:
          "455ba38466fce8d5a57e7db68a323b684079ca4d9e1dd93a740d9b2429aae3b1",
    ),
    (
      name: "encoder.onnx",
      bytes: 70092599,
      sha256:
          "d4881c57449d581e0770fd53fa66c2fdc6cd167d92ece7c715e603defc96d9d4",
    ),
  ],
);

/// A model fetched once into [folder]. A file has its final name only after
/// its hash matched, so files that are there are good.
class DownloadedModel implements ModelFiles {
  const new(this.model, this.folder);
  final SpeechModel model;
  final Future<String> Function() folder;

  @override
  int get totalBytes => model.files.fold(0, (n, f) => n + f.bytes);

  @override
  Future<bool> present() async {
    final String path = await folder();
    for (final ModelFile f in model.files) {
      final file = File("$path/${f.name}");
      if (!file.existsSync() || file.lengthSync() != f.bytes) return false;
    }
    return true;
  }

  /// Fetches and hashes on another isolate, away from the UI.
  @override
  Stream<int> download() {
    Isolate? worker;
    final port = ReceivePort();
    late final StreamController<int> out;
    void stop() {
      worker?.kill(priority: Isolate.immediate);
      port.close();
    }

    out = StreamController<int>(
      onListen: () async {
        port.listen((message) {
          if (message is int) {
            out.add(message);
          } else {
            if (message != null) {
              out.addError(const HttpException("Model download failed"));
            }
            stop();
            unawaited(out.close());
          }
        });
        try {
          final String path = await folder();
          worker = await Isolate.spawn(_fetch, (
            model,
            path,
            port.sendPort,
          ), onError: port.sendPort);
          if (out.isClosed || !out.hasListener) stop();
        } on Object catch (e, stack) {
          out.addError(e, stack);
          stop();
          unawaited(out.close());
        }
      },
      onCancel: stop,
    );
    return out.stream;
  }

  @override
  Future<void> remove() async {
    final dir = Directory(await folder());
    if (dir.existsSync()) await dir.delete(recursive: true);
  }
}

/// Sends the bytes on the device so far, then null when all is well.
Future<void> _fetch((SpeechModel, String, SendPort) args) async {
  final (model, path, port) = args;
  await Directory(path).create(recursive: true);
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 20)
    ..userAgent = "Loom";
  var before = 0;
  for (final ModelFile f in model.files) {
    final target = File("$path/${f.name}");
    if (target.existsSync() && target.lengthSync() == f.bytes) {
      port.send(before += f.bytes);
      continue;
    }
    final part = File("$path/${f.name}.part");
    int have = part.existsSync() ? part.lengthSync() : 0;
    if (have > f.bytes) {
      part.deleteSync();
      have = 0;
    }
    if (have < f.bytes) {
      final HttpClientRequest request = await client.getUrl(
        Uri.parse("${model.base}/${f.name}"),
      );
      if (have > 0) request.headers.set("range", "bytes=$have-");
      final HttpClientResponse response = await request.close();
      if (response.statusCode == HttpStatus.ok) {
        have = 0;
      } else if (response.statusCode != HttpStatus.partialContent) {
        throw HttpException("HTTP ${response.statusCode}");
      }
      final RandomAccessFile out = part.openSync(
        mode: have == 0 ? FileMode.writeOnly : FileMode.writeOnlyAppend,
      );
      try {
        var told = have;
        await for (final List<int> chunk in response.timeout(
          const Duration(seconds: 30),
        )) {
          have += chunk.length;
          if (have > f.bytes) throw const HttpException("Too long");
          out.writeFromSync(chunk);
          if (have - told > 250000) port.send(before + (told = have));
        }
      } finally {
        out.closeSync();
      }
    }
    final Digest hash = await sha256.bind(part.openRead()).first;
    if ("$hash" != f.sha256) {
      // Start this file over next time rather than resume bad bytes.
      part.deleteSync();
      throw const HttpException("Checksum mismatch");
    }
    part.renameSync(target.path);
    port.send(before += f.bytes);
  }
  client.close();
  port.send(null);
}
