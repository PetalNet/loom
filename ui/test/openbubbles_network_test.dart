import "dart:async";
import "dart:convert";

import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/network.dart";
import "package:loom_ui_shell/src/features/openbubbles/data/mac_code.dart";

import "imessage_fake.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel("dev.petalnet.loom/local_imessage");

  testWidgets("restoration uses saved credentials and never replays a send", (
    t,
  ) async {
    final network = OpenBubblesNetwork();
    addTearDown(network.dispose);
    final calls = <String>[];
    final TestDefaultBinaryMessenger messenger =
        t.binding.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    messenger.setMockMethodCallHandler(channel, (call) async {
      final action = jsonDecode(call.arguments as String) as Wire;
      final op = action["type"]! as String;
      calls.add(op);
      return switch (op) {
        "stop" => '{"stage":"stopped"}',
        "restore" => '{"stage":"registered","connected":true}',
        _ => '{"stage":"needs_login"}',
      };
    });
    check(network.needsAttention).isFalse();
    await network.request("restore");
    await network.request("poll");
    check(network.needsAttention).isTrue();
    await network.reconnect();
    check(network.connected).isTrue();
    check(network.needsAttention).isFalse();
    check(calls).deepEquals(["restore", "poll", "stop", "restore"]);
    await network.request("stop");
    check(network.needsAttention).isFalse();
  });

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

  testWidgets("a connection stays until it is stopped", (t) async {
    final phone = ApplePhone();
    final network = OpenBubblesNetwork();
    addTearDown(network.dispose);
    await network.request("restore");
    check(network.connected).isTrue();
    check(network.handles).deepEquals([robin.sender]);
    check(network.historyScope).equals(login);
    phone.asked.clear();
    await t.pump(const Duration(seconds: 5));
    check(phone.asked).deepEquals(["poll", "poll"]);
    phone.connected = false;
    await network.request("stop");
    check(network.connected).isFalse();
    check(network.historyScope).isNull();
    phone.asked.clear();
    await t.pump(const Duration(seconds: 30));
    check(phone.asked).isEmpty();
  });

  testWidgets("a lost answer never resubmits what was asked", (t) async {
    final phone = ApplePhone();
    final network = OpenBubblesNetwork();
    addTearDown(network.dispose);
    await network.request("restore");
    phone
      ..gone = true
      ..requests.clear();
    check(await network.ask(_question("send"), Uint8List(0))).isNull();
    check(network.error!).contains("unconfirmed");
    check(network.connected).isFalse();
    await t.pump(const Duration(seconds: 30));
    check(phone.requests).length.equals(1);
  });

  for (final type in ["send", "reaction", "edit", "unsend"]) {
    testWidgets("$type waits for a poll and goes out once (#447)", (t) async {
      final phone = ApplePhone();
      final network = OpenBubblesNetwork();
      addTearDown(network.dispose);
      await network.request("restore");
      final poll = Completer<void>();
      phone.requests.clear();
      final TestDefaultBinaryMessenger messenger =
          t.binding.defaultBinaryMessenger;
      final List<String> asked = [];
      messenger.setMockMethodCallHandler(channel, (call) async {
        final cmd = jsonDecode(call.arguments! as String) as Wire;
        asked.add(cmd["type"]! as String);
        if (cmd["type"] == "poll") await poll.future;
        return jsonEncode({
          "stage": "registered",
          "connected": true,
          "historyScope": login,
          "handles": [robin.sender],
          "messages": <Wire>[],
        });
      });
      await t.pump(const Duration(seconds: 2));
      check(network.busy).isTrue();
      // The poll that comes round shows nowhere.
      check(network.working).isFalse();
      final Future<Object?> answer = network.ask(_question(type), Uint8List(0));
      await t.pump();
      check(asked).deepEquals(["poll"]);
      poll.complete();
      check(await answer).isNotNull();
      await t.pump(const Duration(seconds: 10));
      check(asked.where((a) => a != "poll")).deepEquals([type]);
    });
  }

  testWidgets("signing out drops what waits, and a late answer", (t) async {
    final phone = ApplePhone();
    final network = OpenBubblesNetwork();
    addTearDown(network.dispose);
    await network.request("restore");
    phone.requests.clear();
    final gate = Completer<void>();
    phone.hold = gate.future;
    final Future<({Wire answer, Uint8List file})?> first = network.ask(
      _question("send", "One"),
      Uint8List(0),
    );
    final Future<({Wire answer, Uint8List file})?> second = network.ask(
      _question("send", "Two"),
      Uint8List(0),
    );
    await t.pump();
    final Future<void> gone = network.signOut();
    // The worker never lets the first one go in time.
    await t.pump(const Duration(milliseconds: 1000));
    final ({Wire answer, Uint8List file})? third = await network.ask(
      _question("send", "Three"),
      Uint8List(0),
    );
    check(third!.answer["errorCode"]).equals("offline");
    await t.pump(const Duration(milliseconds: 1500));
    await gone;
    check(network.stage).equals("stopped");
    gate.complete();
    // Nobody knows whether the first one went.
    check(await first).isNull();
    check((await second)!.answer["errorCode"]).equals("offline");
    await t.pump(const Duration(seconds: 30));
    check(phone.requests.map((r) => r["text"])).deepEquals(["One"]);
    check(network.stage).equals("stopped");
    check(network.connected).isFalse();
    check(network.historyScope).isNull();
    check(network.error).isNull();
  });
}

/// What the core asks to have done to the chat with Robin.
Wire _question(String type, [String text = "Hello"]) => {
  "type": type,
  "id": "ask-1",
  "login": login,
  "sender": robin.sender,
  "recipient": robin.peer,
  "text": text,
};
