import "dart:convert";
import "dart:math";

import "package:checks/checks.dart";
import "package:crypto/crypto.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/network.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel("dev.petalnet.loom/local_imessage");
  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  /// The worker, with [file] behind any source.
  List<String> serve(List<int> file, {String? digest, int chunk = 36 * 1024}) {
    final ops = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      final cmd = jsonDecode(call.arguments! as String) as Wire;
      ops.add(cmd["op"]! as String);
      final int at = cmd["offset"] as int? ?? 0;
      return jsonEncode({
        "ticket": cmd["ticket"],
        "state": cmd["op"] == "media_start" ? "complete" : "chunk",
        "length": file.length,
        "sha256": digest ?? "${sha256.convert(file)}",
        "offset": at,
        "data": base64Encode(file.sublist(at, min(at + chunk, file.length))),
      });
    });
    return ops;
  }

  test("only the worker's own files are asked of it", () async {
    final List<String> ops = serve([1]);
    for (final source in [
      "mxc://example.org/file",
      "loom-imessage:short",
      "loom-imessage:../${"a" * 29}",
      "loom-other:${"a" * 32}",
    ]) {
      await check(OpenBubblesNetwork.mediaBytes(source)).throws<StateError>();
    }
    check(ops).isEmpty();
  });

  test("the core gets a file whole, however many parts it comes in", () async {
    final List<int> file = List.generate(90001, (i) => i % 251);
    final List<String> ops = serve(file);
    final network = OpenBubblesNetwork();
    addTearDown(network.dispose);
    // What is saved can be read without a connection.
    final ({Wire answer, Uint8List file})? said = await network.ask({
      "type": "file",
      "source": "loom-imessage:${"a" * 32}",
    }, Uint8List(0));
    check(said!.answer).isEmpty();
    check(said.file).deepEquals(file);
    check(ops).deepEquals([
      "media_start",
      "media_chunk",
      "media_chunk",
      "media_chunk",
      "media_release",
    ]);
  });

  test(
    "local downloads verify the digest and release a corrupt transfer",
    () async {
      final source = "loom-imessage:${"a" * 32}";
      final List<String> ops = serve([0], digest: "bad");
      await check(OpenBubblesNetwork.mediaBytes(source)).throws<StateError>();
      check(ops).deepEquals(["media_start", "media_chunk", "media_release"]);
    },
  );
}
