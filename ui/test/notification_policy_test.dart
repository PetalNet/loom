import "package:checks/checks.dart";
import "package:flutter/foundation.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_spike/src/rust/api/loom.dart" as rust;
import "package:loom_ui_shell/src/features/ghost/ghost_store.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/push/application/push.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:shared_preferences/shared_preferences.dart";

class _Session extends MockLoom {
  final calls = <String>[];
  @override
  Future<void> markRead({
    required String roomId,
    bool private = false,
    String? upTo,
  }) async {
    calls.add("read $private");
  }

  @override
  Future<void> sendText({required String roomId, required String body}) async {
    calls.add(body);
  }
}

/// A background start whose room list never loads.
class _Cold extends MockLoom {
  @override
  Stream<List<RoomSummary>> rooms() => Stream.error(StateError("not synced"));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    "logout invalidates old notification actions and clears local stacks",
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({
        "push.stack.!x": "old",
        "push.endpoint": "old",
        "other": true,
      });
      check(roomForNotice("!x", 0)).equals("!x");
      await clearAccountPush();
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final int epoch = prefs.getInt("alerts.generation")!;
      check(roomForNotice("!x", epoch)).isNull();
      check(roomForNotice("0:!x", epoch)).isNull();
      check(roomForNotice("$epoch:!x", epoch)).equals("!x");
      check(prefs.containsKey("push.stack.!x")).isFalse();
      check(prefs.containsKey("push.endpoint")).isFalse();
      check(prefs.getBool("other")).equals(true);
    },
  );

  test("private and sender previews omit sensitive fields and history", () {
    final m = rust.PushPreview_Message(
      room: "Secret room",
      sender: "Avery",
      senderId: "@avery:example",
      body: "Private text",
      image: "mxc://private",
      isDirect: false,
      ts: BigInt.one,
    );
    check(noticeText(m, preview: NoticePreview.private))
        .equals(("Loom", "New message"));
    check(noticeText(m, preview: NoticePreview.sender))
        .equals(("Avery", "New message"));
    check(noticeActions(NoticePolicy.unknown)).isEmpty();
    check(
      noticeActions(
        const NoticePolicy(
          enabled: true,
          preview: NoticePreview.sender,
          allowRead: false,
        ),
      ).map((a) => a.id),
    ).deepEquals(["mute"]);
  });

  test("a room list that misses a cold start keeps the preview", () async {
    SharedPreferences.setMockInitialValues({});
    final s = _Cold();
    const id = "!new:example";
    check((await NoticePolicy.load(s, id)).preview).equals(NoticePreview.full);
    // Any account that might own the room can still hide it.
    final Control p = await Control.load(s.userId());
    addTearDown(p.dispose);
    await p.set("name", "Work", scope: "account:signal:a");
    check((await NoticePolicy.load(s, id)).preview).equals(NoticePreview.full);
    await p.set("notificationPreview", "sender", scope: "account:signal:a");
    check((await NoticePolicy.load(s, id)).preview)
        .equals(NoticePreview.sender);
    await p.set("notificationPreview", "private", scope: "account:slack:b");
    check((await NoticePolicy.load(s, id)).preview)
        .equals(NoticePreview.private);
    await p.set("notificationPreview", "full", scope: roomScope(id));
    check((await NoticePolicy.load(s, id)).preview).equals(NoticePreview.full);
  });

  test(
    "background policy inherits account preferences and protects stale actions",
    () async {
      SharedPreferences.setMockInitialValues({});
      final s = _Session();
      final rust.RoomSummary room = (await s.rooms().first).first;
      final Control p = await Control.load(s.userId());
      p.updateRooms([room]);
      final String account =
          p.account(room.id) ?? "account:${p.service(room.id)}:test";
      if (p.account(room.id) == null) {
        await p.set("assignment", account, scope: roomScope(room.id));
      }
      check((await NoticePolicy.load(s, room.id)).preview)
          .equals(NoticePreview.full);
      await p.set("notificationPreview", "private", scope: account);
      await p.set("name", "Work", scope: account);
      await p.set("iconData", "emoji:🔥", scope: account);
      final NoticePolicy hidden = await NoticePolicy.load(s, room.id);
      check(hidden.preview).equals(NoticePreview.private);
      check(hidden.label).isNull();
      check(hidden.artwork).isNull();
      await p.set("notificationPreview", "sender", scope: account);
      final NoticePolicy visible = await NoticePolicy.load(s, room.id);
      check(visible.label).equals("🔥 Work");
      await p.set("iconData", "image:AQID", scope: account);
      check((await NoticePolicy.load(s, room.id)).artwork!)
          .deepEquals([1, 2, 3]);
      await p.set("notifications", false, scope: account);
      check((await NoticePolicy.load(s, room.id)).enabled).isFalse();
      await p.set("notifications", true, scope: roomScope(room.id));
      check((await NoticePolicy.load(s, room.id)).enabled).isTrue();
      // A ghosted chat refuses the notification's Mark as read. Saved from
      // the foreground, read back from disk like a background isolate.
      final GhostController ghost = await GhostController.load(s.userId());
      await ghost.setChat(room.id, ghostForever);
      Future<void> action(String id) => performNotificationAction(
        roomId: room.id,
        action: id,
        input: "reply",
        restore: () async => s,
        dismiss: () async => s.calls.add("dismiss"),
        policy: (s) => NoticePolicy.load(s, room.id),
      );
      await action("read");
      await action("reply");
      check(s.calls).deepEquals(["reply", "dismiss"]);
      check((await NoticePolicy.load(s, room.id)).allowRead).isFalse();
      await ghost.setGlobal(ghostForever);
      await ghost.setChat(room.id, null);
      check((await NoticePolicy.load(s, room.id)).allowRead).isFalse();
      // Turning Ghost Mode off leaves no watermark behind.
      await ghost.setGlobal(null);
      check((await NoticePolicy.load(s, room.id)).allowRead).isTrue();
      await p.set("privateReceipts", true, scope: account);
      await action("read");
      check(s.calls).deepEquals(["reply", "dismiss", "read true", "dismiss"]);
      p.dispose();
    },
  );
}
