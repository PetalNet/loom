import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/control.dart";
import "package:loom_ui_shell/mock.dart";
import "package:loom_ui_shell/style.dart";
import "package:shared_preferences/shared_preferences.dart";

class _Logins extends MockLoom {
  @override
  Stream<List<RoomSummary>> rooms() => Stream.value([
    for (final id in ["work", "personal", "unknown"])
      RoomSummary(
        id: "!$id:server",
        name: "Secret room $id",
        lastMessage: "Secret preview",
        unread: BigInt.zero,
        faces: const [],
        reactions: true,
        previewSettled: true,
        lastRead: false,
        encrypted: true,
        network: "discord",
        bridgeAccount: id == "unknown" ? null : '["bridge","$id"]',
        dmIdentifiers: const [],
        isDirect: true,
        markedUnread: false,
        invite: false,
        isSpace: false,
        isChannel: false,
        isBridgeBot: false,
        favourite: false,
        lowPriority: false,
        muted: false,
        archived: false,
      ),
  ]);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test("a personal assignment does not inherit the work account icon, nickname, overrides or Ghost rule", () async {
    SharedPreferences.setMockInitialValues({});
    final session = _Logins();
    final p = await Control.load(session.userId());
    final rooms = await session.rooms().first;
    final a = rooms.last;
    p.updateRooms(rooms);
    check(p.service(a.id)).equals("discord");
    final work = p.account(rooms.first.id)!;
    final personal = p.account(rooms[1].id)!;
    await p.set("name", "Studio", scope: work);
    await p.set("iconData", "emoji:🌿", scope: work);
    await p.set("typing", false, scope: work);
    await p.ghost(work, Control.forever);
    check(p.detected(a.id)).isNull();
    check(p.protected(a.id)).isTrue();
    await p.set("assignment", personal, scope: roomScope(a.id));
    check(p.protected(a.id)).isFalse();
    check(p.label(a.id, "Original")).equals("Original");
    check(p.icon(a.id)).isNull();
    await p.set("assignment", work, scope: roomScope(a.id));
    check(p.protected(a.id)).isTrue();
    check(p.label(a.id, "Original")).equals("Studio");
    check(p.icon(a.id)).equals("emoji:🌿");
    check(p.value("typing", true, scope: roomScope(a.id))).isFalse();
    await p.set("typing", true, scope: roomScope(a.id));
    check(p.value("typing", false, scope: roomScope(a.id))).isTrue();
    await p.set("typing", null, scope: roomScope(a.id));
    check(p.value("typing", true, scope: roomScope(a.id))).isFalse();
    check(p.value("typing", true, scope: personal)).isTrue();
    await p.set("iconData", null, scope: work);
    check(p.value("name", "", scope: work)).equals("Studio");
    final other = await Control.load("@other:test");
    check(other.anyGhost).isFalse();
    check(other.savedAccounts).isEmpty();
  });

  test("a suppressed event survives restart even with a future timestamp and no timer replay", () async {
    SharedPreferences.setMockInitialValues({});
    final now = DateTime.now();
    final p = await Control.load("@me:test");
    await p.ghost(null, Control.forever);
    final future = now.add(const Duration(hours: 1));
    check(p.allowAutomatic("room", future, eventId: "known")).isFalse();
    await p.ghost(null, 0);
    final restored = await Control.load("@me:test");
    check(restored.anyGhost).isFalse();
    check(restored.allowAutomatic("room", future, eventId: "known")).isFalse();
    check(
      restored.allowAutomatic(
        "room",
        now.subtract(const Duration(hours: 1)),
        eventId: "history",
      ),
    ).isFalse();
    check(restored.allowAutomatic("room", future, eventId: "fresh")).isTrue();
  });
}
