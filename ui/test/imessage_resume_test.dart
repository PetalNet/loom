import "dart:convert";

import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter/widgets.dart" show AppLifecycleState;
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/alerts.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/network.dart";

void main() {
  for (final running in [true, false]) {
    testWidgets(
      "hidden iMessage polling hands off only to an active service ($running)",
      (t) async {
        const alerts = MethodChannel("dev.petalnet.loom/imessage_alerts");
        const bridge = MethodChannel("dev.petalnet.loom/local_imessage");
        final TestDefaultBinaryMessenger messenger =
            t.binding.defaultBinaryMessenger;
        final network = OpenBubblesNetwork();
        var polls = 0;
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        addTearDown(() {
          network.dispose();
          t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
          messenger
            ..setMockMethodCallHandler(alerts, null)
            ..setMockMethodCallHandler(bridge, null);
        });
        messenger
          ..setMockMethodCallHandler(
            alerts,
            (_) async => {"background": running},
          )
          ..setMockMethodCallHandler(bridge, (call) async {
            if (call.method == "backgroundRunning") return running;
            final command = jsonDecode(call.arguments! as String) as Wire;
            if (command["type"] == "poll") polls++;
            return jsonEncode({
              "connected": true,
              "historyScope": "test",
              "backgroundRunning": running,
            });
          });
        await network.request("restore");
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        for (var i = 0; i < 5; i++) {
          await t.pump(const Duration(seconds: 2));
        }
        check(polls).equals(running ? 0 : 5);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await network.resumeBackground();
        await t.pump(const Duration(seconds: 2));
        check(polls).equals(running ? 2 : 6);
      },
    );
  }

  testWidgets(
    "registration starts delivery without alert permission, pausing preserves the switch",
    (t) async {
      const alerts = MethodChannel("dev.petalnet.loom/imessage_alerts");
      const bridge = MethodChannel("dev.petalnet.loom/local_imessage");
      final TestDefaultBinaryMessenger messenger =
          t.binding.defaultBinaryMessenger;
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final network = OpenBubblesNetwork();
      var globalEnabled = false;
      var enabled = true;
      var paused = false;
      var running = false;
      var starts = 0;
      var live = false;
      addTearDown(() {
        network.dispose();
        for (final channel in [alerts, bridge]) {
          messenger.setMockMethodCallHandler(channel, null);
        }
      });
      messenger
        ..setMockMethodCallHandler(alerts, (call) async {
          if (call.method == "alertsConfigure") {
            final args = call.arguments! as Map;
            if (args["connectedScope"] == "test") paused = false;
            if (args["pause"] == true) paused = true;
            if (args["background"] case final bool value) enabled = value;
          }
          return {
            "globalEnabled": globalEnabled,
            "background": enabled && !paused,
            "permission": false,
          };
        })
        ..setMockMethodCallHandler(bridge, (call) async {
          if (call.method == "backgroundRunning") return running;
          if (call.method == "setBackground") {
            if (call.arguments == true) starts++;
            return running = call.arguments == true;
          }
          final command = jsonDecode(call.arguments! as String) as Wire;
          if (command["type"] == "stop") live = false;
          if (command["type"] == "restore") live = true;
          return jsonEncode({
            "connected": live,
            if (live) "historyScope": "test",
          });
        });
      await network.request("configure");
      check(starts).equals(0);
      await network.request("restore");
      check(network.connected).isTrue();
      check(network.error).isNull();
      check(starts).equals(0);
      check((await iMessageAlertSettings()).background).isTrue();
      check(await iMessageBackgroundEnabled()).isFalse();
      globalEnabled = true;
      final Future<bool> poll = network.request("poll");
      await network.resumeBackground();
      await poll;
      await t.pump();
      check(starts).equals(1);
      check(running).isTrue();
      await network.request("stop");
      await pauseIMessageBackground();
      check(running).isFalse();
      await network.request("restore");
      check(running).isTrue();
      await changeIMessageBackground(false);
      await network.request("stop");
      await pauseIMessageBackground();
      await network.request("restore");
      check(running).isFalse();
      check(starts).equals(2);
      await network.request("stop");
    },
  );
  testWidgets(
    "only eligible registrations resume, reattach first and respect stop",
    (t) async {
      const alerts = MethodChannel("dev.petalnet.loom/imessage_alerts");
      const bridge = MethodChannel("dev.petalnet.loom/local_imessage");
      final TestDefaultBinaryMessenger messenger =
          t.binding.defaultBinaryMessenger;
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final network = OpenBubblesNetwork();
      final requests = <String>[];
      var optIn = false;
      var globalEnabled = false;
      var active = false;
      var running = false;
      addTearDown(() {
        network.dispose();
        for (final channel in [alerts, bridge]) {
          messenger.setMockMethodCallHandler(channel, null);
        }
      });
      messenger
        ..setMockMethodCallHandler(
          alerts,
          (call) async => {"background": optIn, "globalEnabled": globalEnabled},
        )
        ..setMockMethodCallHandler(bridge, (call) async {
          if (call.method == "backgroundRunning") return running;
          if (call.method == "setBackground") {
            return running = call.arguments == true;
          }
          final command = jsonDecode(call.arguments! as String) as Wire;
          final op = command["type"]! as String;
          requests.add(op);
          if (op == "restore_background") active = true;
          if (op == "stop") active = false;
          return jsonEncode({
            "stage": active
                ? "registered"
                : op == "stop"
                ? "stopped"
                : "needs_hardware",
            "connected": active,
            if (active) "historyScope": "test",
          });
        });
      await network.resumeBackground();
      check(requests).isEmpty();
      optIn = true;
      await network.resumeBackground();
      check(requests).isEmpty();
      globalEnabled = true;
      await network.resumeBackground();
      check(requests).deepEquals(["poll", "restore_background"]);
      check(running).isTrue();
      await network.resumeBackground();
      check(requests).deepEquals(["poll", "restore_background", "poll"]);
      await network.request("stop");
      await network.resumeBackground();
      check(requests)
          .deepEquals(["poll", "restore_background", "poll", "stop"]);
    },
  );
}
