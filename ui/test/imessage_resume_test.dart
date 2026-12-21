import "dart:convert";

import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter/widgets.dart" show AppLifecycleState;
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/network.dart";

void main() {
  testWidgets(
    "only opted-in accounts resume, reattach first and respect stop",
    (t) async {
      const alerts = MethodChannel("dev.petalnet.loom/imessage_alerts");
      const bridge = MethodChannel("dev.petalnet.loom/local_imessage");
      final messenger = t.binding.defaultBinaryMessenger;
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final network = OpenBubblesNetwork();
      final requests = <String>[];
      var optIn = false;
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
          (call) async => {"background": optIn},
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
