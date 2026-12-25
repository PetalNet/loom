import "dart:async";
import "dart:convert";

import "package:checks/checks.dart";
import "package:flutter/foundation.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/media/data/media_drafts.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/drafts.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/network.dart";
import "package:loom_ui_shell/src/features/openbubbles/data/backup.dart";
import "package:loom_ui_shell/src/features/openbubbles/data/store.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const bridge = MethodChannel("dev.petalnet.loom/local_imessage");
  const alerts = MethodChannel("dev.petalnet.loom/imessage_alerts");
  const history = MethodChannel("dev.petalnet.loom/openbubbles_history");
  const drafts = MethodChannel("dev.petalnet.loom/media_drafts");
  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() {
    for (final channel in [bridge, alerts, history, drafts]) {
      messenger.setMockMethodCallHandler(channel, null);
    }
  });

  const ({String peer, String sender}) route = (
    sender: "mailto:me@example.org",
    peer: "tel:+14155550123",
  );

  /// A connected phone with one saved chat. Returns what the phone was asked.
  List<String> phone({bool erases = true}) {
    // The queue of drafts is shared, and each test has a clock of its own.
    MediaDrafts.reset();
    HistoryStore.reset();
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

  testWidgets("a backup being read as iMessage signs out is not kept", (
    t,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final List<String> calls = phone();
    final network = OpenBubblesNetwork();
    addTearDown(network.dispose);
    const read = Backup(chats: [], skipped: 0);
    final int login = network.login;
    final Future<void> gone = network.signOut();
    await check(network.replaceBackup(read, login: login)).throws<StateError>();
    await gone;
    await check(network.replaceBackup(read, login: login)).throws<StateError>();
    check(calls).not((it) => it.contains("history.save"));
    check(network.backup).isNull();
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

  group("a draft saved as iMessage signs out", () {
    const room = "local:imessage:room";
    late Map<Object?, Object?> saved;
    late Completer<bool> erase;

    void phoneWithDrafts() {
      saved = {};
      erase = Completer();
      phone();
      messenger
        ..setMockMethodCallHandler(drafts, (call) async {
          if (call.method == "load") return saved[call.arguments];
          final [Object? key, Object? value] = call.arguments as List<Object?>;
          value == null ? saved.remove(key) : saved[key] = value;
          return null;
        })
        ..setMockMethodCallHandler(bridge, (call) async {
          if (call.method == "setBackground") return false;
          if (call.method == "signOut") {
            if (!await erase.future) {
              throw PlatformException(code: "erase_failed");
            }
            saved.removeWhere((key, _) => "$key".contains("local:imessage"));
            return true;
          }
          return jsonEncode({
            "stage": "registered",
            "connected": true,
            "historyScope": "2" * 32,
            "handles": [route.sender],
            "messages": <Wire>[],
          });
        });
    }

    test("is not written back once everything is erased", () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      phoneWithDrafts();
      final network = OpenBubblesNetwork();
      addTearDown(network.dispose);
      await network.request("restore");
      await saveAppleDraft(room, "Before", null);
      await MediaDrafts.save("@lena:test", "!room:test", [_note]);
      check(saved).length.equals(2);

      final Future<void> gone = network.signOut();
      await Future<void>.delayed(Duration.zero);
      // The open chat saves what its bar holds while the phone erases.
      final Future<void> late = saveAppleDraft(room, "During", null);
      erase.complete(true);
      await gone;
      await late;
      await saveAppleDraft(room, "After", null);
      check(saved.keys.single).isA<String>().contains("@lena:test");
      check((await loadAppleDraft(room)).text).isEmpty();
      // Matrix drafts go on being kept.
      await MediaDrafts.save("@lena:test", "!other:test", [_note]);
      check(saved).length.equals(2);

      // Set up again, the next login keeps its own.
      await network.request("restore");
      await saveAppleDraft(room, "New login", null);
      check((await loadAppleDraft(room)).text).equals("New login");
      debugDefaultTargetPlatformOverride = null;
    });

    test("is kept when the erase fails", () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      phoneWithDrafts();
      final network = OpenBubblesNetwork();
      addTearDown(network.dispose);
      await network.request("restore");
      erase.complete(false);
      await check(network.signOut()).throws<PlatformException>();
      await saveAppleDraft(room, "Still here", null);
      check((await loadAppleDraft(room)).text).equals("Still here");
      // The worker may already be gone, so nothing still reads as connected.
      check(network.connected).isFalse();
      check(network.chats).isEmpty();
      check(network.error).isNull();
      debugDefaultTargetPlatformOverride = null;
    });
  });
}

final DraftItem _note = (
  id: "a",
  name: "a.txt",
  mime: "text/plain",
  bytes: Uint8List.fromList([1]),
  caption: "",
  voiceMs: null,
  voiceBars: null,
);
