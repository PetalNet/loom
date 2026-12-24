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

void main() {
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
