import "dart:async";
import "dart:convert";

import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/contacts.dart";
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
  group("a sent message (#447)", () {
    const ({String peer, String sender}) route = (
      sender: "mailto:me@example.org",
      peer: "tel:+14155550123",
    );

    /// A worker whose answer to each send waits in [held] until completed.
    /// [reject] names sends by text that it turns away.
    Future<OpenBubblesNetwork> worker(
      List<Wire> sent,
      List<Completer<void>> held, {
      Completer<void>? poll,
      Set<String> reject = const {},
      int Function()? stamp,
    }) async {
      final network = OpenBubblesNetwork();
      addTearDown(network.dispose);
      final messages = <Wire>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        final command = jsonDecode(call.arguments as String) as Wire;
        String? code;
        if (command["type"] == "poll" && poll != null && !poll.isCompleted) {
          await poll.future;
        }
        if (command["type"] == "send") {
          sent.add(command);
          final gate = Completer<void>();
          held.add(gate);
          await gate.future;
          if (reject.contains(command["text"])) {
            code = "invalid_send";
          } else {
            messages.add({
              ...command,
              "mine": true,
              "time": stamp?.call() ?? 5,
              "status": "submitted",
            });
          }
        }
        return jsonEncode({
          "stage": "registered",
          "connected": true,
          "handles": [route.sender],
          "messages": messages,
          "errorCode": ?code,
        });
      });
      await network.request("restore");
      return network;
    }

    testWidgets("is in the chat at once, then takes the worker's row", (
      t,
    ) async {
      final sent = <Wire>[];
      final held = <Completer<void>>[];
      final OpenBubblesNetwork network = await worker(sent, held);
      var told = 0;
      network.addListener(() => told++);
      final Future<bool> answer = network.send(route, "On my way");
      // Before the worker has said anything.
      final Wire echo = network.chats[route]!.values.single;
      check(echo["text"]).equals("On my way");
      check(echo["status"]).equals("sending");
      check(echo["mine"]).equals(true);
      check(told).isGreaterThan(0);
      await t.pump();
      check(sent.single["id"]).equals(echo["id"]);
      held.single.complete();
      check(await answer).isTrue();
      // The same message, not a second one.
      final Wire row = network.chats[route]!.values.single;
      check(row["id"]).equals(echo["id"]);
      check(row["status"]).equals("submitted");
    });

    testWidgets("waits its turn behind a poll and behind another send", (
      t,
    ) async {
      final sent = <Wire>[];
      final held = <Completer<void>>[];
      final poll = Completer<void>();
      final OpenBubblesNetwork network = await worker(sent, held, poll: poll);
      // The poll that follows connecting is now in flight.
      await t.pump(const Duration(seconds: 2));
      check(network.busy).isTrue();
      final Future<bool> first = network.send(route, "One");
      final Future<bool> second = network.send(route, "Two");
      check(network.chats[route]!.values.map((r) => r["text"]))
          .deepEquals(["One", "Two"]);
      await t.pump();
      check(sent).isEmpty();
      poll.complete();
      await t.pump();
      check(sent.map((c) => c["text"])).deepEquals(["One"]);
      held[0].complete();
      check(await first).isTrue();
      await t.pump();
      check(sent.map((c) => c["text"])).deepEquals(["One", "Two"]);
      held[1].complete();
      check(await second).isTrue();
      check(network.chats[route]!.values.map((r) => r["status"]))
          .deepEquals(["submitted", "submitted"]);
    });

    testWidgets("keeps the place it was tapped out in while sends drain", (
      t,
    ) async {
      final sent = <Wire>[];
      final held = <Completer<void>>[];
      // The worker stamps each message as it is handed over, long after a
      // later one was tapped out.
      final OpenBubblesNetwork network = await worker(
        sent,
        held,
        stamp: () => DateTime.now().millisecondsSinceEpoch + 60000,
      );
      List<Object?> order() => [
        for (final e in localEvents(
          "@me:example.org",
          "room",
          route,
          network.chats[route]!,
        ))
          e.body,
      ];
      final List<Future<bool>> answers = [
        for (final text in ["One", "Two", "Three"]) network.send(route, text),
      ];
      final List<Object?> tapped = [
        for (final row in network.chats[route]!.values) row["time"],
      ];
      check(order()).deepEquals(["One", "Two", "Three"]);
      for (var i = 0; i < 3; i++) {
        await t.pump();
        held[i].complete();
        check(await answers[i]).isTrue();
        check(order()).deepEquals(["One", "Two", "Three"]);
      }
      check(network.chats[route]!.values.map((r) => r["status"]))
          .deepEquals(["submitted", "submitted", "submitted"]);
      // A later poll brings the worker's rows again; they still do not move.
      await network.request("poll");
      check(order()).deepEquals(["One", "Two", "Three"]);
      check(network.chats[route]!.values.map((r) => r["time"]))
          .deepEquals(tapped);
    });

    testWidgets("leaves the chat again when the worker turns it away", (
      t,
    ) async {
      final sent = <Wire>[];
      final held = <Completer<void>>[];
      final OpenBubblesNetwork network = await worker(
        sent,
        held,
        reject: {"Nope"},
      );
      final Future<bool> answer = network.send(route, "Nope");
      check(network.chats[route]!.length).equals(1);
      await t.pump();
      held.single.complete();
      check(await answer).isFalse();
      check(network.chats[route]!).isEmpty();
      check(network.error).isNotNull();
    });

    testWidgets("is not shown when iMessage is not connected", (t) async {
      final network = OpenBubblesNetwork();
      addTearDown(network.dispose);
      var calls = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls++;
        return '{"stage":"stopped"}';
      });
      check(await network.send(route, "Hello")).isFalse();
      check(network.chats[route]).isNull();
      check(calls).equals(0);
    });
  });
}
