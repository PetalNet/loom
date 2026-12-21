import "dart:convert";

import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/network.dart";
import "package:loom_ui_shell/src/features/openbubbles/presentation/local_page.dart";
import "package:loom_ui_shell/style.dart";

void main() {
  testWidgets("local setup is explicit and independent of Matrix", (t) async {
    final calls = <String>[];
    const channel = MethodChannel("dev.petalnet.loom/local_imessage");
    final messenger = t.binding.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    messenger.setMockMethodCallHandler(channel, (call) async {
      final action = jsonDecode(call.arguments as String) as Wire;
      calls.add(action["type"]! as String);
      return switch (action["type"]) {
        "restore" => '{"stage":"needs_hardware"}',
        "configure" => '{"stage":"needs_login"}',
        "stop" => '{"stage":"stopped"}',
        _ => throw StateError("Unexpected live request"),
      };
    });
    await t.pumpWidget(
      const ProviderScope(child: MaterialApp(home: LocalIMessagePage())),
    );
    await t.pumpAndSettle();
    check(calls).isEmpty();
    check(find.text("Import chat backup")).findsOne();
    final connect = find.text("Set up or reconnect iMessage");
    if (!privateEngine) {
      check(connect).findsNothing();
      return;
    }
    await t.tap(connect);
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), "invalid");
    await t.tap(find.text("Use this Mac"));
    await t.pumpAndSettle();
    check(calls).deepEquals(["restore"]);
    final synthetic = base64Encode([
      ...ascii.encode("OABS"),
      0,
      10,
      8,
      18,
      6,
      1,
      2,
      3,
      4,
      5,
      6,
    ]);
    await t.enterText(find.byType(TextField), synthetic);
    await t.tap(find.text("Use this Mac"));
    await t.pumpAndSettle();
    check(find.text("Apple Account")).findsOne();
    check(calls).deepEquals(["restore", "configure"]);
    await t.tap(find.text("Stop connection"));
    await t.pumpAndSettle();
    check(calls.last).equals("stop");
  });
}
