import "dart:async";
import "dart:convert";
import "dart:typed_data" show BytesBuilder;

import "package:checks/checks.dart";
import "package:crypto/crypto.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/media/application/source_resolver.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/contacts.dart";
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

  group("a file on its way", () {
    const ({String peer, String sender}) route = (
      sender: "mailto:me@example.org",
      peer: "tel:+14155550123",
    );
    late OpenBubblesNetwork network;

    /// What the worker was asked, in order: each copied file by its first
    /// byte, and each send by its words.
    late List<String> asked;

    /// Holds the worker's answer to each file until completed.
    late List<Completer<void>> held;
    String? code;
    var stagingFails = false;

    /// The worker's own source for every file.
    final workers = "loom-imessage:${"w" * 32}";
    late List<String?> opened;

    Future<void> connect(WidgetTester t) async {
      network = OpenBubblesNetwork();
      addTearDown(network.dispose);
      asked = [];
      held = [];
      opened = [];
      code = null;
      stagingFails = false;
      const alerts = MethodChannel("dev.petalnet.loom/imessage_alerts");
      messenger.setMockMethodCallHandler(
        alerts,
        (_) async => {"background": false},
      );
      addTearDown(() => messenger.setMockMethodCallHandler(alerts, null));
      final rows = <Wire>[];
      // The worker keeps one incoming file; another one replaces it.
      String? ticket;
      messenger.setMockMethodCallHandler(channel, (call) async {
        final cmd = jsonDecode(call.arguments! as String) as Wire;
        if (cmd["type"] == "blob") {
          if (cmd["op"] != "stage") {
            opened.add(cmd["source"] as String?);
            throw StateError("not in this test");
          }
          if (stagingFails) throw StateError("no room");
          final Uint8List data = base64Decode(cmd["data"]! as String);
          if (cmd["offset"] == 0) {
            ticket = cmd["ticket"] as String?;
            asked.add("copy ${data.first}");
          }
          return jsonEncode({"offset": (cmd["offset"]! as int) + data.length});
        }
        String? refused;
        if (cmd["type"] == "sendMedia") {
          asked.add("send ${cmd["caption"]}");
          check(ticket).equals(cmd["id"] as String?);
          final gate = Completer<void>();
          held.add(gate);
          await gate.future;
          refused = code;
          if (refused == null) {
            rows.add({
              "id": cmd["id"],
              "sender": route.sender,
              "recipient": route.peer,
              "mine": true,
              "time": 5,
              "text": cmd["caption"],
              "status": "submitted",
              "media": {
                "source": workers,
                "filename": cmd["name"],
                "mimetype": cmd["mime"],
              },
            });
          }
        } else if (cmd["type"] == "send") {
          asked.add("send ${cmd["text"]}");
        }
        return jsonEncode({
          "stage": "registered",
          "connected": true,
          "historyScope": "a" * 32,
          "handles": [route.sender],
          "messages": rows,
          "errorCode": ?refused,
        });
      });
      await network.request("restore");
    }

    Future<bool> photo(int byte, String caption) => network.sendMedia(
      route,
      Uint8List(40000)..[0] = byte,
      name: "$byte.jpg",
      mime: "image/jpeg",
      caption: caption,
    );
    List<Event> shown() =>
        localEvents("@me:example", "room", route, network.chats[route] ?? {});

    testWidgets("shows at once and keeps its place and picture once sent", (
      t,
    ) async {
      await connect(t);
      final Future<bool> first = photo(1, "one");
      final Future<bool> second = photo(2, "two");
      final Future<bool> text = network.send(route, "three");
      check(shown().map((e) => (e.kind, e.body, e.delivery))).deepEquals([
        ("image", "one", Delivery.queued),
        ("image", "two", Delivery.queued),
        ("text", "three", Delivery.queued),
      ]);
      final String source = shown().first.media!.source;
      check((await OpenBubblesNetwork.mediaBytes(source)).first).equals(1);

      // The second isn't copied over the first while that one uploads.
      await t.pump();
      check(asked).deepEquals(["copy 1", "send one"]);
      held[0].complete();
      check(await first).isTrue();
      await t.pump();
      check(asked).deepEquals(["copy 1", "send one", "copy 2", "send two"]);
      held[1].complete();
      check(await second).isTrue();
      check(await text).isTrue();
      check(asked.last).equals("send three");

      check(shown().map((e) => e.body)).deepEquals(["one", "two", "three"]);
      check(shown().first.delivery).equals(Delivery.sent);
      // The photo on screen doesn't change, and opens from the worker now.
      check(shown().first.media!.source).equals(source);
      await check(OpenBubblesNetwork.mediaBytes(source))
          .throws<PlatformException>();
      check(opened.first).equals(workers);
    });

    testWidgets("leaves the chat when it can't go, and the next still goes", (
      t,
    ) async {
      await connect(t);
      code = "invalid_media";
      final Future<bool> refused = photo(1, "refused");
      final Future<bool> text = network.send(route, "after");
      await t.pump();
      held.single.complete();
      check(await refused).isFalse();
      check(await text).isTrue();
      check(shown().map((e) => e.body)).deepEquals(["after"]);

      stagingFails = true;
      check(await photo(2, "stuck")).isFalse();
      check(network.error).equals("Couldn’t prepare the iMessage attachment.");
      check(shown().map((e) => e.body)).deepEquals(["after"]);
    });
  });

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
