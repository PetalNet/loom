import "dart:convert";
import "dart:typed_data" show BytesBuilder;

import "package:checks/checks.dart";
import "package:crypto/crypto.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/media/application/source_resolver.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/network.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";

class _Session extends Fake implements LoomSession;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel("dev.petalnet.loom/local_imessage");
  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test("local media never falls through to Matrix", () async {
    final session = _Session();
    registerLocalMedia("loom-test", (source, {cancellation}) async => [42]);
    check((await session.resolveMediaBytes(source: "loom-test:sample")).single)
        .equals(42);
    await check(session.resolveMediaBytes(source: "loom-missing:sample"))
        .throws<StateError>();
  });

  testWidgets(
    "local attachment staging chunks input and commits the chosen route once",
    (t) async {
      final network = OpenBubblesNetwork();
      const alerts = MethodChannel("dev.petalnet.loom/imessage_alerts");
      messenger.setMockMethodCallHandler(
        alerts,
        (_) async => {"background": false},
      );
      addTearDown(() => messenger.setMockMethodCallHandler(alerts, null));
      const ({String peer, String sender}) route = (
        sender: "mailto:me@example.org",
        peer: "tel:+14155550123",
      );
      final sent = <Wire>[];
      final staged = BytesBuilder();
      final bytes = Uint8List(90001)..last = 1;
      messenger.setMockMethodCallHandler(channel, (call) async {
        final raw = call.arguments! as String;
        check(raw.length < 65536).isTrue();
        final cmd = jsonDecode(raw) as Wire;
        if (cmd["op"] == "stage") {
          check(cmd["offset"]).equals(staged.length);
          staged.add(base64Decode(cmd["data"]! as String));
          return jsonEncode({"offset": staged.length});
        }
        if (cmd["type"] == "sendMedia") sent.add(cmd);
        return jsonEncode({
          "stage": "registered",
          "connected": true,
          "historyScope": "a" * 32,
          "handles": [route.sender],
          "messages": <Wire>[],
        });
      });
      await network.request("restore");
      check(
        await network.sendMedia(
          route,
          bytes,
          name: "photo.jpg",
          mime: "image/jpeg",
          caption: "hey",
        ),
      ).isTrue();
      check(sent.single["sender"]).equals(route.sender);
      check(sent.single["recipient"]).equals(route.peer);
      check(sent.single["caption"]).equals("hey");
      check(sent.single["sha256"])
          .equals(sha256.convert(staged.toBytes()).toString());
      network.dispose();
    },
  );

  test(
    "local downloads verify the digest and release a corrupt transfer",
    () async {
      final source = "loom-imessage:${"a" * 32}";
      final ops = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        final cmd = jsonDecode(call.arguments! as String) as Wire;
        ops.add(cmd["op"]! as String);
        return jsonEncode({
          "ticket": cmd["ticket"],
          "state": cmd["op"] == "media_start" ? "complete" : "chunk",
          "length": 1,
          "sha256": "bad",
          "offset": 0,
          "data": "AA==",
        });
      });
      await check(OpenBubblesNetwork.mediaBytes(source)).throws<StateError>();
      check(ops).deepEquals(["media_start", "media_chunk", "media_release"]);
    },
  );
}
