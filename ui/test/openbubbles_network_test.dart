import "dart:convert";

import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/network.dart";
import "package:loom_ui_shell/src/features/openbubbles/data/mac_code.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel("dev.petalnet.loom/local_imessage");
  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test("OABS requires a Mac identity and never leaks bad input", () {
    final proto = [10, 8, 18, 6, 1, 2, 3, 4, 5, 6];
    String code(List<int> body) =>
        base64Encode([...ascii.encode("OABS"), 0, ...body]);
    check(macPrototype(code(proto))).equals(base64Encode(proto));
    for (final String bad in [
      "not a key",
      code([]),
      code([10, 2, 18, 0]),
      code([...proto, 128]),
      code([...proto, ...proto]),
    ]) {
      check(() => macPrototype(bad))
          .throws<FormatException>()
          .has((e) => e.source, "source")
          .isNull();
    }
  });

  test("routes are explicit and never inferred from display names", () {
    check(address("+14155550123")).equals("tel:+14155550123");
    check(address("test@example.org")).equals("mailto:test@example.org");
    for (final bad in [
      "5551234",
      "Display Name",
      "mailto:",
      "tel:+1",
      "a@b,c@d",
    ]) {
      check(address(bad)).isNull();
    }
  });

  testWidgets(
    "a local thread receives and sends using the correct Apple handle",
    (t) async {
      final network = OpenBubblesNetwork();
      addTearDown(network.dispose);
      const ({String peer, String sender}) route = (
        sender: "mailto:me@example.org",
        peer: "tel:+14155550123",
      );
      final sent = <Wire>[];
      final messages = <Wire>[
        {
          "id": "in",
          "mine": false,
          "sender": route.peer,
          "recipient": route.sender,
          "text": "Hello",
          "time": 1,
        },
      ];
      messenger.setMockMethodCallHandler(channel, (call) async {
        final command = jsonDecode(call.arguments as String) as Wire;
        if (command["type"] == "send") {
          sent.add(command);
          messages.add({
            ...command,
            "mine": true,
            "time": 2,
            "status": "submitted",
          });
        }
        if (command["type"] == "stop") return '{"stage":"stopped"}';
        return jsonEncode({
          "stage": "registered",
          "connected": true,
          "handles": [route.sender],
          "messages": messages,
        });
      });
      await network.request("restore");
      check(network.chats[route]!.length).equals(1);
      check(await network.send((sender: route.peer, peer: route.sender), "No"))
          .isFalse();
      check(await network.send(route, "Hello back")).isTrue();
      await t.pump(const Duration(seconds: 3));
      check(sent.length).equals(1);
      check(sent.single["recipient"]).equals(route.peer);
      check(sent.single["sender"]).equals(route.sender);
      check(network.chats[route]!.length).equals(2);
      await network.request("stop");
      check(network.chats).isEmpty();
      check(network.connected).isFalse();
    },
  );

  testWidgets("a lost response never resubmits the text", (t) async {
    final network = OpenBubblesNetwork();
    addTearDown(network.dispose);
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (calls++ == 0) return '{"connected":true,"handles":["mailto:a@b"]}';
      throw PlatformException(code: "worker_unavailable");
    });
    await network.request("restore");
    check(
      await network.send((
        sender: "mailto:a@b",
        peer: "tel:+14155550123",
      ), "Hello"),
    ).isFalse();
    await t.pump(const Duration(seconds: 30));
    check(calls).equals(2);
    check(network.error!).contains("unconfirmed");
  });
}
