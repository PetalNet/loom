import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_local_notifications/flutter_local_notifications.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_spike/src/rust/api/loom.dart" as rust;
import "package:loom_ui_shell/src/features/openbubbles/application/alerts.dart";
import "package:loom_ui_shell/src/features/push/application/push.dart";
import "package:loom_ui_shell/src/features/session/data/live_session.dart";
import "package:shared_preferences/shared_preferences.dart";

class _Session extends Fake implements rust.LoomSession;

/// Left behind for the files bundled after this one, where notifications stay
/// started: an app they open asks whether a notice launched it.
class _None extends FlutterLocalNotificationsPlatform {
  @override
  Future<NotificationAppLaunchDetails?>
  getNotificationAppLaunchDetails() async => null;
}

/// The plugin takes only a top-level function.
void _ignore(NotificationResponse _) {}

/// One of this phone's own iMessage chats. IMessageAlerts posts under the
/// same ID (NoticeIdsTest.kt has this value too).
final String _chat = "!${"ab" * 32}:imessage.loom.localhost";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const notes = MethodChannel("dexterous.com/flutter/local_notifications");
  const alerts = MethodChannel("dev.petalnet.loom/imessage_alerts");
  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final shown = <Map<Object?, Object?>>[];
  final showing = <int>[];

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    shown.clear();
    showing.clear();
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    messenger.setMockMethodCallHandler(notes, (call) async {
      if (call.method == "show") {
        shown.add(call.arguments! as Map<Object?, Object?>);
      }
      return switch (call.method) {
        "initialize" => true,
        "getActiveNotifications" => [
          for (final id in showing) {"id": id},
        ],
        _ => null,
      };
    });
    addTearDown(() {
      messenger
        ..setMockMethodCallHandler(notes, null)
        ..setMockMethodCallHandler(alerts, null);
      FlutterLocalNotificationsPlatform.instance = _None();
      tappedNotice.value = null;
    });
    await initPush(_ignore, distributor: false);
  });

  Future<void> notice(String room) => showRoomNotice(
    LiveSession(_Session(), "@me:example.org"),
    room,
    r"$one",
    rust.PushPreview_Message(
      room: "Robin Vale",
      sender: "Robin Vale",
      senderId: "@imessage_1:imessage.loom.localhost",
      body: "tea?",
      isDirect: true,
      ts: BigInt.one,
    ),
    0,
    null,
  );

  Map<Object?, Object?> details(Map<Object?, Object?> call) =>
      call["platformSpecifics"]! as Map<Object?, Object?>;

  // #510: the iMessage process has announced it already.
  test(
    "the app never posts a notification of its own for an iMessage",
    () async {
      await notice(_chat);
      check(shown).isEmpty();
      // A server's room still gets one.
      await notice("!dm:beeper.local");
      check(shown.map((c) => c["id"]))
          .deepEquals([notificationId("!dm:beeper.local")]);
    },
  );

  test("it fills in the one that shows, with buttons and no sound", () async {
    check(notificationId(_chat)).equals(1198560241);
    showing.add(notificationId(_chat));
    await notice(_chat);
    check(shown).length.equals(1);
    check(shown.single["id"]).equals(notificationId(_chat));
    check(shown.single["payload"]).equals("0:$_chat \$one");
    check(details(shown.single)["onlyAlertOnce"]).equals(true);
    check(
      (details(shown.single)["actions"]! as List<Object?>).map(
        (a) => (a! as Map<Object?, Object?>)["id"],
      ),
    ).contains("reply");
  });

  test("a tap on the iMessage process's notification opens its chat", () async {
    String? tapped;
    tapped = _chat;
    messenger.setMockMethodCallHandler(alerts, (call) async {
      final room = tapped;
      tapped = null;
      return room;
    });
    await openTappedIMessage();
    check(tappedNotice.value).equals((room: _chat, event: null));
    tappedNotice.value = null;
    await openTappedIMessage();
    check(tappedNotice.value).isNull();
    // Another app can start Loom with anything.
    tapped = "!dm:beeper.local";
    await openTappedIMessage();
    check(tappedNotice.value).isNull();
  });
}
