import "dart:async";
import "dart:convert";

import "package:checks/checks.dart";
import "package:flutter/foundation.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/media/data/media_drafts.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/contacts.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/network.dart";
import "package:loom_ui_shell/src/features/openbubbles/data/mac_code.dart";
import "package:loom_ui_shell/src/features/openbubbles/data/store.dart";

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

  group("a change made while the connection is busy (#447)", () {
    const ({String peer, String sender}) route = (
      sender: "mailto:me@example.org",
      peer: "tel:+14155550123",
    );

    /// A worker with one message from each side, whose answers to polls,
    /// sends and changes wait while [holding].
    late OpenBubblesNetwork network;
    late List<String> asked;
    late List<Completer<void>> held;
    late List<Wire> rows;
    late String scope;
    late Set<String> holding;
    late String? code;

    /// Whether the worker answers a change as soon as it is handed over, and
    /// leaves its message pending until Apple confirms it.
    late bool defers;

    Map<String, Object?> row(String id, {required bool mine}) => {
      "id": id,
      "mine": mine,
      "sender": mine ? route.sender : route.peer,
      "recipient": mine ? route.peer : route.sender,
      "text": id,
      "time": DateTime.now().millisecondsSinceEpoch,
      "status": mine ? "submitted" : "received",
      "actionable": true,
    };

    setUp(() {
      asked = [];
      held = [];
      rows = [row("mine", mine: true), row("theirs", mine: false)];
      scope = "a" * 32;
      holding = {};
      code = null;
      defers = false;
    });

    /// Apple confirms what is pending on the first message.
    void confirm([Wire change = const {}]) =>
        rows.first = {...rows.first, ...change}..remove("pendingAction");

    Future<void> connect() async {
      // The queue of drafts is shared, and each test has a clock of its own.
      MediaDrafts.reset();
      HistoryStore.reset();
      network = OpenBubblesNetwork();
      addTearDown(network.dispose);
      const alerts = MethodChannel("dev.petalnet.loom/imessage_alerts");
      const history = MethodChannel("dev.petalnet.loom/openbubbles_history");
      for (final other in [alerts, history]) {
        messenger.setMockMethodCallHandler(
          other,
          (_) async => other == alerts ? {"background": false} : null,
        );
        addTearDown(() => messenger.setMockMethodCallHandler(other, null));
      }
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == "signOut") return true;
        if (call.method != "request") return false;
        final cmd = jsonDecode(call.arguments as String) as Wire;
        final type = cmd["type"]! as String;
        if (const {"send", "reaction", "edit", "unsend"}.contains(type)) {
          asked.add("$type ${cmd["text"] ?? cmd["reaction"] ?? ""}".trim());
        }
        if (holding.contains(type)) {
          final gate = Completer<void>();
          held.add(gate);
          await gate.future;
        }
        if (defers && cmd["targetId"] == "mine") {
          rows.first = {...rows.first, "pendingAction": type};
        }
        if (type == "send" && code == null) {
          rows.add({...row(cmd["id"]! as String, mine: true), ...cmd});
        }
        if (type == "stop") return '{"stage":"stopped"}';
        return jsonEncode({
          "stage": "registered",
          "connected": true,
          "historyScope": scope,
          "handles": [route.sender],
          "messages": rows,
          if (type != "poll") "errorCode": ?code,
        });
      });
      await network.request("restore");
    }

    /// Lets the poll that follows connecting reach the worker and stay there.
    Future<void> holdPoll(WidgetTester t) async {
      holding.add("poll");
      await t.pump(const Duration(seconds: 2));
      check(network.busy).isTrue();
      check(held).length.equals(1);
    }

    for (final (String action, String request) in [
      ("reaction", "reaction heart"),
      ("edit", "edit Revised"),
      ("unsend", "unsend"),
    ]) {
      testWidgets("$action waits for a poll and goes out once", (t) async {
        await connect();
        await holdPoll(t);
        final Future<bool> answer = network.changeMessage(
          route,
          "mine",
          action,
          text: action == "edit" ? "Revised" : null,
          reaction: action == "reaction" ? "heart" : null,
        );
        await t.pump();
        check(asked).isEmpty();
        holding.clear();
        held.single.complete();
        check(await answer).isTrue();
        await t.pump(const Duration(seconds: 10));
        check(asked).deepEquals([request]);
      });
    }

    testWidgets("goes out in the order it was tapped among sends", (t) async {
      await connect();
      holding.add("send");
      final Future<bool> first = network.send(route, "One");
      final Future<bool> tapback = network.changeMessage(
        route,
        "theirs",
        "reaction",
        reaction: "like",
      );
      final Future<bool> second = network.send(route, "Two");
      await t.pump();
      check(asked).deepEquals(["send One"]);
      holding.clear();
      held.single.complete();
      check(await Future.wait([first, tapback, second]))
          .deepEquals([true, true, true]);
      check(asked).deepEquals(["send One", "reaction like", "send Two"]);
    });

    testWidgets("is dropped if its message can no longer be changed", (
      t,
    ) async {
      await connect();
      await holdPoll(t);
      final Future<bool> tapback = network.changeMessage(
        route,
        "mine",
        "reaction",
        reaction: "heart",
      );
      final Future<bool> edit = network.changeMessage(
        route,
        "mine",
        "edit",
        text: "Revised",
      );
      final Future<bool> reply = network.send(route, "Yes", replyTo: "mine");
      rows.first = {...rows.first, "unsent": true};
      holding.clear();
      held.single.complete();
      check(await Future.wait([tapback, edit, reply]))
          .deepEquals([false, false, false]);
      check(asked).isEmpty();
      check(network.error).isNull();
    });

    testWidgets("is dropped once the time to edit has passed", (t) async {
      await connect();
      await holdPoll(t);
      final Future<bool> edit = network.changeMessage(
        route,
        "mine",
        "edit",
        text: "Revised",
      );
      rows.first = {
        ...rows.first,
        "time": DateTime.now()
            .subtract(const Duration(minutes: 16))
            .millisecondsSinceEpoch,
      };
      holding.clear();
      held.single.complete();
      check(await edit).isFalse();
      check(asked).isEmpty();
    });

    testWidgets("is not sent again when it is already as asked", (t) async {
      await connect();
      await holdPoll(t);
      final Future<bool> tapback = network.changeMessage(
        route,
        "theirs",
        "reaction",
        reaction: "heart",
      );
      // Another device added the same tapback meanwhile.
      rows.last = {
        ...rows.last,
        "reactions": {route.sender: "heart"},
      };
      holding.clear();
      held.single.complete();
      check(await tapback).isTrue();
      check(asked).isEmpty();
    });

    testWidgets("waits for the change before it to be confirmed", (t) async {
      await connect();
      defers = true;
      final Future<bool> tapback = network.changeMessage(
        route,
        "mine",
        "reaction",
        reaction: "heart",
      );
      final Future<bool> edit = network.changeMessage(
        route,
        "mine",
        "edit",
        text: "Revised",
      );
      final Future<bool> reply = network.send(route, "Yes", replyTo: "mine");
      check(await tapback).isTrue();
      check(canRespond(network.chats[route]!["mine"])).isFalse();
      // Polls that bring no news change nothing.
      await t.pump(const Duration(seconds: 5));
      check(asked).deepEquals(["reaction heart"]);
      // Nor is one tapped now turned away.
      final Future<bool> late = network.changeMessage(
        route,
        "mine",
        "reaction",
        reaction: "heart",
      );
      confirm({
        "reactions": {route.sender: "heart"},
      });
      await t.pump(const Duration(seconds: 2));
      check(await edit).isTrue();
      check(asked).deepEquals(["reaction heart", "edit Revised"]);
      confirm({"text": "Revised"});
      await t.pump(const Duration(seconds: 2));
      check(await reply).isTrue();
      // It asked for what the first one did, so there was nothing to send.
      check(await late).isTrue();
      await t.pump(const Duration(seconds: 10));
      check(asked).deepEquals(["reaction heart", "edit Revised", "send Yes"]);
    });

    testWidgets("is refused when the change before it stays uncertain", (
      t,
    ) async {
      await connect();
      defers = true;
      final Future<List<bool>> both = Future.wait([
        network.changeMessage(route, "mine", "reaction", reaction: "heart"),
        network.changeMessage(route, "mine", "edit", text: "Revised"),
      ]);
      await t.pump();
      confirm({"actionError": "send_uncertain", "actionable": false});
      await t.pump(const Duration(seconds: 2));
      check(await both).deepEquals([true, false]);
      check(asked).deepEquals(["reaction heart"]);
    });

    testWidgets("holds nothing up for good behind one never confirmed", (
      t,
    ) async {
      await connect();
      defers = true;
      final Future<List<bool>> all = Future.wait([
        network.changeMessage(route, "mine", "reaction", reaction: "heart"),
        network.changeMessage(route, "mine", "edit", text: "Revised"),
        network.send(route, "Still there?"),
      ]);
      await t.pump(const Duration(seconds: 15));
      check(asked).deepEquals(["reaction heart"]);
      await t.pump(const Duration(seconds: 10));
      check(await all).deepEquals([true, false, true]);
      check(asked).deepEquals(["reaction heart", "send Still there?"]);
    });

    testWidgets("never reaches another account", (t) async {
      await connect();
      await holdPoll(t);
      final Future<bool> tapback = network.changeMessage(
        route,
        "theirs",
        "reaction",
        reaction: "heart",
      );
      scope = "b" * 32;
      holding.clear();
      held.single.complete();
      check(await tapback).isFalse();
      check(asked).isEmpty();
    });

    testWidgets("a text waiting behind a send never reaches another account", (
      t,
    ) async {
      await connect();
      holding.add("send");
      final Future<bool> first = network.send(route, "One");
      final Future<bool> second = network.send(route, "Two");
      await t.pump();
      scope = "b" * 32;
      held.single.complete();
      check(await first).isTrue();
      check(await second).isFalse();
      check(asked).deepEquals(["send One"]);
      check(network.chats[route]!.values.map((r) => r["text"]))
          .not((it) => it.contains("Two"));
      check(network.error).isNull();
    });

    testWidgets("signing out drops what waits, and a late answer", (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await connect();
      holding.add("send");
      final Future<bool> first = network.send(route, "One");
      final Future<bool> second = network.send(route, "Two");
      await t.pump();
      check(asked).deepEquals(["send One"]);
      final Future<void> gone = network.signOut();
      // The worker never lets the first one go in time.
      await t.pump(const Duration(milliseconds: 1000));
      check(await network.send(route, "Three")).isFalse();
      await t.pump(const Duration(milliseconds: 1500));
      await gone;
      check(network.stage).equals("stopped");
      held.single.complete();
      check(await first).isFalse();
      check(await second).isFalse();
      await t.pump(const Duration(seconds: 30));
      check(asked).deepEquals(["send One"]);
      check(network.stage).equals("stopped");
      check(network.connected).isFalse();
      check(network.chats).isEmpty();
      check(network.historyScope).isNull();
      check(network.error).isNull();
      debugDefaultTargetPlatformOverride = null;
    });
  });
}
