import "dart:async";
import "dart:io";

import "package:checks/checks.dart";
import "package:flutter_local_notifications/flutter_local_notifications.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/push/application/push.dart";

class _Session extends MockLoom {
  final calls = <String>[];
  bool failReceipt = false;
  @override
  Future<void> sendText({required String roomId, required String body}) async {
    calls.add("$roomId:$body");
  }

  /// Answers which thread a message is in; asked of the preview without it.
  Future<String?> Function(String event)? thread;

  @override
  Future<String?> threadOf({
    required String roomId,
    required String eventId,
  }) async => await thread?.call(eventId);

  @override
  MockThread inThread(String root) => _Thread(this, root);

  @override
  Future<void> markRead({
    required String roomId,
    bool private = false,
    String? upTo,
  }) async {
    calls.add("read $roomId");
    if (failReceipt) throw StateError("offline");
  }

  @override
  Future<void> setMuted({required String roomId, required bool on}) async {
    calls.add("mute $roomId $on");
  }
}

class _Thread extends MockThread {
  const new(_Session super.loom, super.root);

  @override
  Future<void> sendText({required String roomId, required String body}) async =>
      (loom as _Session).calls.add("$root $roomId:$body");

  @override
  Future<void> markRead({
    required String roomId,
    bool private = false,
    String? upTo,
  }) async => (loom as _Session).calls.add("read $root $roomId");
}

void main() {
  testWidgets("a reply goes to the thread of the message, or to the chat when "
      "that can't be told", (t) async {
    final session = _Session();
    Future<List<String>> reply({String? event = r"$reply"}) async {
      session.calls.clear();
      performNotificationAction(
        roomId: "room",
        event: event,
        action: "reply",
        input: "Noodles",
        restore: () async => session,
        dismiss: () async => session.calls.add("dismiss"),
      ).ignore();
      // Longer than anybody is asked.
      await t.pump(const Duration(seconds: 30));
      return [...session.calls];
    }

    const chat = ["room:Noodles", "read room", "dismiss"];
    session.thread = (event) async => event == r"$reply" ? r"$root" : null;
    check(await reply())
        .deepEquals([r"$root room:Noodles", r"read $root room", "dismiss"]);
    // In no thread, from an older build, failed, and never answered.
    check(await reply(event: r"$plain")).deepEquals(chat);
    check(await reply(event: null)).deepEquals(chat);
    session.thread = (_) => Future.error(StateError("offline"));
    check(await reply()).deepEquals(chat);
    session.thread = (_) => Completer<String?>().future;
    check(await reply()).deepEquals(chat);
  });

  test(
    "Android routes actions privately and leaves dismissal to Dart",
    () async {
      final String manifest = await File(
        "android/app/src/main/AndroidManifest.xml",
      ).readAsString();
      final String receiver = RegExp("<receiver[^>]*>")
          .allMatches(manifest)
          .map((m) => m[0]!)
          .singleWhere(
            (s) => s.contains(
              "com.dexterous.flutterlocalnotifications.ActionBroadcastReceiver",
            ),
          );
      check(receiver).contains('android:exported="false"');
      check(messageActions.map((a) => a.id))
          .deepEquals(["reply", "read", "mute"]);
      for (final AndroidNotificationAction action in messageActions) {
        check(action.cancelNotification).isFalse();
        check(action.showsUserInterface).isFalse();
      }
    },
  );
  test(
    "ignore empty replies and unsupported actions before restoring",
    () async {
      var restored = false;
      for (final action in ["reply", "unknown"]) {
        await performNotificationAction(
          roomId: "room",
          action: action,
          input: "  ",
          restore: () async {
            restored = true;
            return null;
          },
          dismiss: () async {},
        );
      }
      check(restored).isFalse();
    },
  );
  test(
    "dismiss only after acceptance, including a reply whose receipt failed",
    () async {
      final s = _Session();
      Future<void> run(String action) => performNotificationAction(
        roomId: "room",
        action: action,
        input: " hi ",
        restore: () async => s,
        dismiss: () async => s.calls.add("dismiss"),
      );
      await run("read");
      await run("mute");
      s.failReceipt = true;
      await run("read");
      await run("reply");
      check(s.calls).deepEquals([
        "read room",
        "dismiss",
        "mute room true",
        "dismiss",
        "read room",
        "room:hi",
        "read room",
        "dismiss",
      ]);
    },
  );
  test("missing or failed restore never dismisses", () async {
    var dismissed = false;
    for (final fail in [false, true]) {
      await performNotificationAction(
        roomId: "room",
        action: "read",
        input: null,
        restore: () async {
          if (fail) throw StateError("offline");
          return null;
        },
        dismiss: () async {
          dismissed = true;
        },
      );
    }
    check(dismissed).isFalse();
  });
}
