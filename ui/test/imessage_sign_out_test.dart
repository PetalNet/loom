import "dart:convert";

import "package:checks/checks.dart";
import "package:flutter/foundation.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/network.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const bridge = MethodChannel("dev.petalnet.loom/local_imessage");
  const alerts = MethodChannel("dev.petalnet.loom/imessage_alerts");
  const history = MethodChannel("dev.petalnet.loom/openbubbles_history");
  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() {
    for (final channel in [bridge, alerts, history]) {
      messenger.setMockMethodCallHandler(channel, null);
    }
  });

  const ({String peer, String sender}) route = (
    sender: "mailto:me@example.org",
    peer: "tel:+14155550123",
  );

  /// A connected phone with one saved chat. Returns what the phone was asked.
  List<String> phone({bool erases = true}) {
    final calls = <String>[];
    messenger
      ..setMockMethodCallHandler(alerts, (call) async {
        calls.add("alerts.${call.method}");
        return <String, Object?>{"background": false};
      })
      ..setMockMethodCallHandler(history, (call) async {
        calls.add("history.${call.method}");
        return null;
      })
      ..setMockMethodCallHandler(bridge, (call) async {
        if (call.method == "setBackground") return false;
        if (call.method == "signOut") {
          calls.add("signOut");
          if (!erases) throw PlatformException(code: "erase_failed");
          return true;
        }
        calls.add(
          (jsonDecode(call.arguments as String) as Wire)["type"]! as String,
        );
        return jsonEncode({
          "stage": "registered",
          "connected": true,
          "historyScope": "1" * 32,
          "handles": [route.sender],
          "messages": [
            {
              "id": "in",
              "mine": false,
              "sender": route.peer,
              "recipient": route.sender,
              "text": "Hello",
              "time": 1,
            },
          ],
        });
      });
    return calls;
  }

  testWidgets("signing out erases iMessage from the phone", (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final List<String> calls = phone();
    final network = OpenBubblesNetwork();
    addTearDown(network.dispose);
    await network.request("restore");
    check(network.connected).isTrue();
    check(network.chats[route]!.length).equals(1);
    calls.clear();

    await network.signOut();

    // Delivery is paused, then the phone erases the login, then the
    // imported history goes. No stop or send reaches the old worker.
    check(calls)
        .deepEquals(["alerts.alertsConfigure", "signOut", "history.clear"]);
    check(network.connected).isFalse();
    check(network.chats).isEmpty();
    check(network.handles).isEmpty();
    check(network.historyScope).isNull();
    check(network.backup).isNull();
    check(network.error).isNull();
    check(network.stage).equals("stopped");

    // Nothing polls or reconnects for the signed-out login.
    calls.clear();
    await network.resumeBackground();
    await t.pump(const Duration(seconds: 30));
    check(calls).isEmpty();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets("a failed erase is reported so sign-out can be retried", (
    t,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final List<String> calls = phone(erases: false);
    final network = OpenBubblesNetwork();
    addTearDown(network.dispose);
    await check(network.signOut()).throws<PlatformException>();
    check(calls).not((it) => it.contains("history.clear"));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets("a device without local iMessage has nothing to sign out", (
    t,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final List<String> calls = phone();
    final network = OpenBubblesNetwork();
    addTearDown(network.dispose);
    await network.signOut();
    check(calls).isEmpty();
    debugDefaultTargetPlatformOverride = null;
  });
}
