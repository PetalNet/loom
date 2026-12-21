import "dart:convert";

import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/message_parts.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/chat_visuals.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/network.dart";
import "package:loom_ui_shell/src/features/openbubbles/presentation/local_page.dart";
import "package:loom_ui_shell/style.dart";

const Direct route = (
  sender: "mailto:me@example.org",
  peer: "tel:+14155550123",
);
const channel = MethodChannel("dev.petalnet.loom/local_imessage");

class _Chat {
  final network = OpenBubblesNetwork();
  final calls = <Wire>[];
  String scope = "account-a";
  String? code;
  bool unavailable = false;
  final rows = <Wire>[
    for (final mine in [true, false])
      {
        "id": mine ? "one" : "two",
        "sender": mine ? route.sender : route.peer,
        "recipient": mine ? route.peer : route.sender,
        "mine": mine,
        "text": mine ? "Mine" : "Theirs",
        "status": mine ? "submitted" : "received",
        "actionable": true,
        "time": DateTime.now().millisecondsSinceEpoch,
      },
  ];

  Future<void> open(WidgetTester t) async {
    const alerts = MethodChannel("dev.petalnet.loom/imessage_alerts");
    final messenger = t.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(
        alerts,
        (_) async => {
          "background": false,
          "enabled": true,
          "permission": false,
          "preview": "private",
        },
      );
    addTearDown(() => messenger.setMockMethodCallHandler(alerts, null));
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      network.dispose();
    });
    messenger.setMockMethodCallHandler(channel, (call) async {
      final request = jsonDecode(call.arguments! as String) as Wire;
      if (request["type"] != "poll" && request["type"] != "restore") {
        calls.add(request);
      }
      if (request["type"] == "clearHistory" && code == null) rows.clear();
      return jsonEncode({
        "stage": "registered",
        "connected": true,
        "handles": [route.sender],
        "messages": rows,
        "historyScope": scope,
        "errorCode": code,
        "historyUnavailable": unavailable,
      });
    });
    await network.request("restore");
    await t.pumpWidget(
      ProviderScope(
        overrides: [openBubblesProvider.overrideWithValue(network)],
        child: MaterialApp(
          home: DirectPage(sender: route.sender, peer: route.peer),
        ),
      ),
    );
    await t.pumpAndSettle();
  }
}

void main() {
  Future<void> menu(WidgetTester t, String text) async {
    await t.longPress(find.text(text));
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, String text) async {
    await t.tap(find.text(text));
    await t.pumpAndSettle();
  }

  testWidgets("restored history is never presented as an uncertain send", (
    t,
  ) async {
    final chat = _Chat();
    chat.rows.first.addAll({
      "restored": true,
      "status": "historical",
      "actionable": false,
    });
    await chat.open(t);
    check(find.textContaining("Unconfirmed")).findsNothing();
    await tap(t, "Mine");
    check(find.textContaining("History")).findsOne();
    await menu(t, "Mine");
    check(find.text("Edit")).findsNothing();
    check(chat.calls).isEmpty();
  });

  testWidgets(
    "iMessage uses Loom's chat controls and reveals timestamps on tap",
    (t) async {
      final chat = _Chat();
      await chat.open(t);
      check(find.byType(DayDivider)).findsOne();
      check(find.byType(SwipeToReply)).findsExactly(2);
      check(find.byTooltip("Chat settings")).findsOne();
      check(find.byTooltip("Chat info")).findsOne();
      check(find.text("Message")).findsOne();
      check(find.textContaining("Submitted")).findsNothing();
      await tap(t, "Mine");
      await t.pump(const Duration(milliseconds: 400));
      check(find.textContaining("Submitted")).findsOne();
      check(chat.calls).isEmpty();
    },
  );

  testWidgets(
    "reply targets the selected incoming message and original route",
    (t) async {
      final chat = _Chat();
      await chat.open(t);
      await menu(t, "Theirs");
      check(find.text("Edit")).findsNothing();
      check(find.text("Undo send")).findsNothing();
      await tap(t, "Reply");
      check(find.text("Replying to")).findsOne();
      await t.enterText(find.byType(TextField), "Reply body");
      await t.pump();
      await t.tap(find.byTooltip("Send iMessage"));
      await t.pumpAndSettle();
      final call = chat.calls.single;
      check(call["type"]).equals("send");
      check(call["sender"]).equals(route.sender);
      check(call["recipient"]).equals(route.peer);
      check(call["replyTo"]).equals("two");
      check(call["text"]).equals("Reply body");
      check(find.text("Replying to")).findsNothing();
    },
  );

  testWidgets(
    "holding a shared tapback shows both people without changing it",
    (t) async {
      final chat = _Chat();
      chat.rows.last["reactions"] = {
        route.sender: "heart",
        route.peer: "heart",
      };
      await chat.open(t);
      await menu(t, "❤️");
      check(find.text("You")).findsOne();
      check(find.text(route.peer)).findsOne();
      check(find.text("Reply")).findsNothing();
      check(chat.calls).isEmpty();
    },
  );

  testWidgets("holding a restored tapback shows only that emoji’s sender", (
    t,
  ) async {
    final chat = _Chat();
    chat.rows.last["actionable"] = false;
    chat.rows.last["reactions"] = {route.sender: "heart", route.peer: "like"};
    await chat.open(t);
    await menu(t, "👍");
    check(find.text(route.peer)).findsOne();
    check(find.text("You")).findsNothing();
    check(chat.calls).isEmpty();
  });

  testWidgets(
    "double tap adds love once without re-toggling on a stale snapshot",
    (t) async {
      final chat = _Chat();
      await chat.open(t);
      for (var pair = 0; pair < 2; pair++) {
        await t.tap(find.text("Theirs"));
        await t.pump(const Duration(milliseconds: 80));
        await t.tap(find.text("Theirs"));
        await t.pumpAndSettle();
      }
      check(chat.calls.single["reaction"]).equals("heart");
      check(chat.calls.single["enable"]).equals(true);
    },
  );

  testWidgets(
    "double tap offers choices before replacing an existing tapback",
    (t) async {
      final chat = _Chat();
      chat.rows.last["reactions"] = {route.sender: "like"};
      await chat.open(t);
      await t.tap(find.text("Theirs"));
      await t.pump(const Duration(milliseconds: 80));
      await t.tap(find.text("Theirs"));
      await t.pumpAndSettle();
      check(find.byTooltip("Remove like")).findsOne();
      check(chat.calls).isEmpty();
    },
  );

  testWidgets(
    "tapback toggles by own handle and uncertain changes never retry",
    (t) async {
      final chat = _Chat();
      chat.rows.last["reactions"] = {route.sender: "heart"};
      await chat.open(t);
      await menu(t, "Theirs");
      chat.code = "send_uncertain";
      await t.tap(find.byTooltip("Remove heart"));
      await t.pumpAndSettle();
      final call = chat.calls.single;
      check(call["type"]).equals("reaction");
      check(call["targetId"]).equals("two");
      check(call["reaction"]).equals("heart");
      check(call["enable"]).equals(false);
      check(find.textContaining("unconfirmed")).findsOne();
      await t.pump(const Duration(seconds: 10));
      check(chat.calls).length.equals(1);
    },
  );

  testWidgets("edit preserves the composer, and unsend requires confirmation", (
    t,
  ) async {
    final chat = _Chat();
    await chat.open(t);
    await t.enterText(find.byType(TextField), "Unrelated draft");
    await menu(t, "Mine");
    await tap(t, "Edit");
    await t.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      "Revised",
    );
    await t.pump();
    await tap(t, "Save edit");
    check(chat.calls.single["text"]).equals("Revised");
    check(chat.calls.single["targetId"]).equals("one");
    check(find.text("Unrelated draft")).findsOne();
    await menu(t, "Mine");
    await tap(t, "Undo send");
    await tap(t, "Cancel");
    check(chat.calls).length.equals(1);
    await menu(t, "Mine");
    await tap(t, "Undo send");
    await tap(t, "Unsend");
    check(chat.calls.last["type"]).equals("unsend");
    check(chat.calls.last["id"]).not((it) => it.equals(chat.calls.first["id"]));
    check(chat.calls.last["targetId"]).equals("one");
  });

  testWidgets(
    "account switch and history clear remove old messages only on success",
    (t) async {
      final chat = _Chat();
      await chat.open(t);
      chat.rows.removeLast();
      await chat.network.request("poll");
      check(canRespond(chat.network.chats[route]?["two"])).isFalse();
      chat
        ..code = "history_unavailable"
        ..unavailable = true;
      await chat.network.request("clearHistory");
      await t.pump();
      check(chat.network.chats[route]!).length.equals(2);
      check(find.textContaining("Live history unavailable")).findsOne();
      chat
        ..code = null
        ..unavailable = false;
      await chat.network.request("clearHistory");
      check(chat.network.chats).isEmpty();
      chat.scope = "account-b";
      await chat.network.request("poll");
      await t.pump();
      check(find.textContaining("connection changed")).findsOne();
    },
  );
}
