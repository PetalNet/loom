import "dart:convert";

import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/network.dart";
import "package:loom_ui_shell/src/features/openbubbles/presentation/cloud_page.dart";
import "package:material_ui/material_ui.dart";

void main() {
  for (final trusted in [false, true]) {
    testWidgets("recovery needs explicit consent and Apple trust ($trusted)", (
      t,
    ) async {
      const channel = MethodChannel("dev.petalnet.loom/local_imessage");
      final network = OpenBubblesNetwork();
      const alerts = MethodChannel("dev.petalnet.loom/imessage_alerts");
      final TestDefaultBinaryMessenger messenger =
          t.binding.defaultBinaryMessenger..setMockMethodCallHandler(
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
        network.dispose();
        messenger.setMockMethodCallHandler(channel, null);
      });
      final commands = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = jsonDecode(call.arguments! as String) as Wire;
        final type = args["type"]! as String;
        if (type.startsWith("cloud.")) {
          commands.add(type);
          check(args["historyScope"]).equals("test");
          if (type != "cloud.preview") check(args["confirmed"]).equals(true);
        }
        return jsonEncode({
          "historyScope": "test",
          "connected": true,
          "handles": ["tel:+14155550123"],
          "cloudResult": {
            "scope": "test",
            "trusted": trusted,
            "complete": type == "cloud.next" || type == "cloud.apply",
            "messages": type == "cloud.next" ? 2 : 0,
            "chats": 1,
            "attachments": 0,
            "skipped": 0,
            "applied": 1,
            "duplicates": 1,
            "unresolved": 0,
            if (type == "cloud.apply" && args["offset"] == 0) "nextOffset": 1,
          },
        });
      });
      await network.request("restore");
      await t.pumpWidget(
        ProviderScope(
          overrides: [openBubblesProvider.overrideWithValue(network)],
          child: const MaterialApp(home: CloudHistoryPage()),
        ),
      );
      await t.pumpAndSettle();
      check(commands).deepEquals(["cloud.preview"]);
      Future<void> tap(String label) async {
        await t.ensureVisible(find.text(label));
        await t.tap(find.text(label));
        await t.pumpAndSettle();
      }

      await tap("Download or resume preview");
      if (!trusted) {
        check(commands).deepEquals(["cloud.preview", "cloud.trust"]);
        check(find.textContaining("Apple approval")).findsOne();
        return;
      }
      check(commands)
          .deepEquals(["cloud.preview", "cloud.trust", "cloud.next"]);
      await tap("Import direct messages");
      check(commands.where((c) => c == "cloud.apply").length).equals(2);
      check(find.textContaining("2 added")).findsOne();
    });
  }
}
