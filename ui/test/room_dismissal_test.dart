import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_local_notifications/flutter_local_notifications.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_spike/src/rust/api/loom.dart" as rust;
import "package:loom_ui_shell/src/features/push/application/push.dart";
import "package:loom_ui_shell/src/features/session/data/live_session.dart";
import "package:shared_preferences/shared_preferences.dart";

class _Room extends Fake implements rust.LoomSession {
  new(this.accepted);
  final bool accepted;
  @override
  Future<String> userId() async => "@me:example";

  @override
  Future<rust.ReadMark> markRead({
    required String roomId,
    required bool private,
    String? upTo,
  }) async => accepted ? rust.ReadMark.sent : rust.ReadMark.nothing;
}

class _None extends FlutterLocalNotificationsPlatform;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const room = "!room:example";
  const stackKey = "push.stack.$room";
  const replacement = '[{"postedAt":200}]';
  const channel = MethodChannel("dexterous.com/flutter/local_notifications");
  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    // Nothing is registered to begin with, and that can't be put back.
    addTearDown(() => FlutterLocalNotificationsPlatform.instance = _None());
  });

  test("a missing receipt target does not dismiss a notification", () async {
    SharedPreferences.setMockInitialValues({});
    final results = <bool>[];
    for (final accepted in [false, true]) {
      await performNotificationAction(
        roomId: room,
        action: "read",
        input: null,
        restore: () async => LiveSession(_Room(accepted), "@me:example"),
        dismiss: () async => results.add(accepted),
      );
    }
    check(results).deepEquals([true]);
  });

  test("Android dismisses just the read room and clears its stack", () async {
    SharedPreferences.setMockInitialValues({
      stackKey: '[{"ts":12}]',
      "push.stack.other": "other",
    });
    final cancelled = <int>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == "cancel") {
        cancelled.add((call.arguments as Map<Object?, Object?>)["id"]! as int);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await dismissRoom(room, startedAtMs: 100);
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    check(cancelled).deepEquals([notificationId(room)]);
    check(prefs.containsKey(stackKey)).isFalse();
    check(prefs.getString("push.stack.other")).equals("other");
  });

  test("a notification replaced during a read survives dismissal", () async {
    SharedPreferences.setMockInitialValues({stackKey: replacement});
    var cancelled = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == "cancel") cancelled = true;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await dismissRoom(room, startedAtMs: 100);
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    check(cancelled).isFalse();
    check(prefs.getString(stackKey)).equals(replacement);
  });

  test("a push saved while Android is cancelling retains its stack", () async {
    SharedPreferences.setMockInitialValues({stackKey: '[{"postedAt":80}]'});
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == "cancel") await prefs.setString(stackKey, replacement);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await dismissRoom(room, startedAtMs: 100);
    check(prefs.getString(stackKey)).equals(replacement);
  });
}
