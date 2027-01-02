import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/alerts.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/contacts.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/network.dart";
import "package:loom_ui_shell/src/features/push/presentation/notification_settings.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:material_ui/material_ui.dart";

import "imessage_fake.dart";

void main() {
  const alerts = MethodChannel("dev.petalnet.loom/imessage_alerts");
  const bridge = MethodChannel("dev.petalnet.loom/local_imessage");
  const peer = "mailto:peer@example.org";
  const local = "mailto:me@example.org";
  var running = false;
  final prefs = <String, Object?>{};
  final visible = <Map<Object?, Object?>>[];
  setUp(() {
    running = false;
    prefs
      ..clear()
      ..addAll({
        "permission": true,
        "enabled": true,
        "background": false,
        "preview": "private",
      });
    visible.clear();
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          ..setMockMethodCallHandler(alerts, (call) async {
            if (call.method == "alertsVisible") {
              visible.add(call.arguments! as Map<Object?, Object?>);
              return null;
            }
            if (call.method == "alertsConfigure") {
              prefs.addAll((call.arguments! as Map).cast<String, Object?>());
            }
            return prefs;
          })
          ..setMockMethodCallHandler(bridge, (call) async {
            if (call.method == "setBackground") {
              running = call.arguments == true;
            }
            return running;
          });
    addTearDown(() {
      messenger
        ..setMockMethodCallHandler(alerts, null)
        ..setMockMethodCallHandler(bridge, null);
    });
  });
  testWidgets(
    "device delivery reports battery limits and opens Android settings",
    (t) async {
      const system = MethodChannel("dev.petalnet.loom/alerts");
      final network = OpenBubblesNetwork();
      final TestDefaultBinaryMessenger messenger =
          t.binding.defaultBinaryMessenger;
      const gate = MethodChannel("dev.petalnet.loom/matrix_delivery");
      var enabled = true;
      running = true;
      prefs["background"] = true;
      messenger.setMockMethodCallHandler(gate, (call) async {
        if (call.method == "globalEnabled") return enabled;
        if (call.method == "setGlobalEnabled") {
          enabled = call.arguments == true;
          return true;
        }
        throw MissingPluginException();
      });
      addTearDown(() => messenger.setMockMethodCallHandler(gate, null));
      var opened = false;
      messenger.setMockMethodCallHandler(system, (call) async {
        if (call.method == "status") {
          return {"optimized": true, "restricted": false};
        }
        if (call.method == "battery") opened = true;
        return opened;
      });
      addTearDown(() {
        network.dispose();
        messenger.setMockMethodCallHandler(system, null);
      });
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            openBubblesProvider.overrideWithValue(network),
            accountProvider.overrideWithBuild((_, _) => null),
          ],
          child: const MaterialApp(home: BackgroundDeliveryPage()),
        ),
      );
      await t.pumpAndSettle();
      check(find.text("Connectivity").evaluate()).length.equals(1);
      check(find.text("Receive in background").evaluate()).isEmpty();
      check(find.text("Keep Matrix connected").evaluate()).isEmpty();
      await t.tap(find.text("Allow direct connections"));
      await t.pumpAndSettle();
      check(enabled).isFalse();
      check(running).isFalse();
      check(prefs["background"]).equals(true);
      await t.scrollUntilVisible(find.text("Battery optimization"), 150);
      await t.pumpAndSettle();
      check(find.textContaining("Unrestricted").evaluate()).length.equals(1);
      await t.tap(find.text("Battery optimization"));
      await t.pump();
      check(opened).isTrue();
      check(running).isFalse();
    },
  );

  testWidgets("Global pause keeps iMessage preferences and links to delivery", (
    t,
  ) async {
    const channel = MethodChannel("dev.petalnet.loom/matrix_delivery");
    final network = OpenBubblesNetwork();
    final TestDefaultBinaryMessenger messenger =
        t.binding.defaultBinaryMessenger;
    prefs["background"] = true;
    messenger.setMockMethodCallHandler(channel, (call) async => false);
    addTearDown(() {
      network.dispose();
      messenger.setMockMethodCallHandler(channel, null);
    });
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          openBubblesProvider.overrideWithValue(network),
          accountProvider.overrideWithBuild((_, _) => null),
        ],
        child: const MaterialApp(
          home: Scaffold(body: IMessageDelivery(backgroundOnly: true)),
        ),
      ),
    );
    await t.pumpAndSettle();
    check(find.text("Receive in background").evaluate()).isEmpty();
    await t.tap(find.text("Background alerts"));
    await t.pumpAndSettle();
    check(find.text("Allow direct connections").evaluate()).length.equals(1);
    check(prefs["background"]).equals(true);
    check(running).isFalse();
  });

  testWidgets(
    "disabled background delivery can be turned on and off explicitly",
    (t) async {
      check(await iMessageBackgroundEnabled()).isFalse();
      check(running).isFalse();
      await changeIMessageBackground(true);
      check(await iMessageBackgroundEnabled()).isTrue();
      check(await iMessageBackgroundRunning()).isTrue();
      await changeIMessageBackground(false);
      check(await iMessageBackgroundEnabled()).isFalse();
      check(running).isFalse();
    },
  );
  testWidgets(
    "local alerts follow explicit preview settings and visible chat only while resumed",
    (t) async {
      final control = Control("test", null);
      addTearDown(control.dispose);
      final nav = GlobalKey<NavigatorState>();
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpWidget(
        MaterialApp(
          navigatorKey: nav,
          home: HookBuilder(
            builder: (c) {
              useIMessageAlerts(control, local: true);
              useVisibleIMessage(c, local, peer);
              return const SizedBox();
            },
          ),
        ),
      );
      await t.pumpAndSettle();
      check(visible.last["local"]).equals(local);
      check(visible.last["chat"]).equals(peer);
      check(prefs["preview"]).equals("full");
      // Until the chats are here, nobody knows which are muted.
      check(prefs["mutedRooms"]).isNull();
      final String? hash = localRoomHash(appleRoom(robin).id);
      control.updateRooms([appleRoom(robin, muted: true), appleRoom(lena)]);
      await t.pump();
      check(prefs["mutedRooms"]! as List).deepEquals([hash]);
      control.updateRooms([appleRoom(robin), appleRoom(lena)]);
      await t.pump();
      check(prefs["mutedRooms"]! as List).isEmpty();
      await control.set("notificationPreview", "full");
      await t.pump();
      check(prefs["preview"]).equals("full");
      await control.set("notificationPreview", "sender", scope: localApple);
      await control.set("notifications", false, scope: localApple);
      await t.pump();
      check(prefs["preview"]).equals("sender");
      check(prefs["enabled"]).equals(false);
      check(running).isFalse();
      final int before = visible.length;
      await t.pump(const Duration(seconds: 20));
      check(visible.length).isGreaterThan(before);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await t.pump();
      check(visible.last["foreground"]).equals(false);
      check(visible.last["chat"]).isNull();
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pump();
      check(visible.last["chat"]).equals(peer);
      nav.currentState!.push<void>(
        MaterialPageRoute<void>(builder: (_) => const SizedBox()),
      );
      await t.pumpAndSettle();
      check(visible.last["chat"]).isNull();
      check(visible.last["foreground"]).equals(true);
      nav.currentState!.pop();
      await t.pumpAndSettle();
      check(visible.last["chat"]).equals(peer);
      await t.pumpWidget(const SizedBox());
      check(visible.last["foreground"]).equals(false);
    },
  );
}
