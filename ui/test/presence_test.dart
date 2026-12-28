import "package:checks/checks.dart";
import "package:clock/clock.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart" hide test, testWidgets;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/application/presence.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/networks/registry.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

import "fixed_clock.dart";

const _room = "!theo-matrix:example.org";
const _theo = "@theo:example.org";

RoomSummary _dm({
  String id = _room,
  String network = "matrix",
  String? dmUser = _theo,
  bool isDirect = true,
  bool invite = false,
  bool isBridgeBot = false,
}) => RoomSummary(
  faces: const [],
  reactions: true,
  id: id,
  name: "Theo Ellis",
  unread: BigInt.zero,
  previewSettled: true,
  lastRead: false,
  encrypted: true,
  network: network,
  dmIdentifiers: const [],
  dmUser: dmUser,
  isDirect: isDirect,
  markedUnread: false,
  invite: invite,
  isSpace: false,
  isChannel: false,
  isBridgeBot: isBridgeBot,
  favourite: false,
  lowPriority: false,
  muted: false,
  archived: false,
);

void main() {
  const theo = Contact(
    id: "theo",
    name: "Theo Ellis",
    routes: [Endpoint(roomId: _room, network: Network.matrix, handle: _theo)],
    kind: Kind.chats,
  );

  test("only a direct chat on Matrix itself has someone's presence", () {
    check(presenceOf(theo, {_room: _dm()}))
        .equals((roomId: _room, userId: _theo));
    // Not known yet, a group, an invite, a bridge's bot, a bridged chat and
    // a chat with no one named.
    check(presenceOf(theo, const {})).isNull();
    check(presenceOf(theo, {_room: _dm(isDirect: false)})).isNull();
    check(presenceOf(theo, {_room: _dm(invite: true)})).isNull();
    check(presenceOf(theo, {_room: _dm(isBridgeBot: true)})).isNull();
    check(presenceOf(theo, {_room: _dm(network: "whatsapp")})).isNull();
    check(presenceOf(theo, {_room: _dm(dmUser: null)})).isNull();
    const onSignal = Contact(
      id: "theo",
      name: "Theo Ellis",
      routes: [
        Endpoint(roomId: _room, network: Network.signal, handle: "theo"),
      ],
      kind: Kind.chats,
    );
    check(presenceOf(onSignal, {_room: _dm()})).isNull();
  });

  test("the preview session has the presence it is given, and none for "
      "someone ignored", () async {
    final session = MockLoom();
    check(await session.presence(userId: _theo).first).isNull();
    const online = PersonPresence(online: true);
    session.setPresence(_theo, online);
    check(await session.presence(userId: _theo).first).equals(online);
    await session.setIgnored(userId: _theo, on: true);
    check(await session.presence(userId: _theo).first).isNull();
  });

  group("the chat header", () {
    late MockLoom session;

    Future<void> show(WidgetTester t, {RoomSummary? row}) async {
      session = MockLoom();
      final Contact person = session.book.contacts.firstWhere(
        (p) => p.id == "theo",
      );
      final List<RoomSummary> rooms = (await t.runAsync(
        () => session.rooms().first,
      ))!;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel("com.llfbandit.record/messages"),
        (_) async => null,
      );
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            ...previewOverrides(session),
            mergedConversationProvider(
              session,
              person.id,
            ).overrideWithValue(const AsyncData(IListConst([]))),
            // The preview's rooms name no one; a live direct chat does.
            roomMapProvider(session).overrideWithValue(
              AsyncData({for (final r in rooms) r.id: r, _room: row ?? _dm()}),
            ),
          ],
          child: MaterialApp(
            home: Conversation(person: person, initialRoom: _room),
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    int shown(String text) => find.text(text).evaluate().length;

    testWidgets("says Online while they are, then when they were last "
        "active, and nothing once their server says nothing", (t) async {
      await show(t);
      check(shown("Matrix")).equals(1);
      check(shown("Online")).equals(0);

      session.setPresence(_theo, const PersonPresence(online: true));
      await t.pumpAndSettle();
      check(shown("Online")).equals(1);
      check(shown("Matrix")).equals(0);

      session.setPresence(
        _theo,
        PersonPresence(
          online: false,
          lastActive: BigInt.from(
            clock
                .now()
                .subtract(const Duration(minutes: 12))
                .millisecondsSinceEpoch,
          ),
        ),
      );
      await t.pumpAndSettle();
      check(shown("Online")).equals(0);
      check(shown("Active on Matrix · 12m")).equals(1);

      session.setPresence(_theo, null);
      await t.pumpAndSettle();
      check(shown("Matrix")).equals(1);
      check(find.textContaining("Active").evaluate()).isEmpty();
    });

    testWidgets("says nothing of someone this account ignores", (t) async {
      await show(t);
      session.setPresence(_theo, const PersonPresence(online: true));
      await t.pumpAndSettle();
      check(shown("Online")).equals(1);
      await session.setIgnored(userId: _theo, on: true);
      await t.pumpAndSettle();
      check(shown("Online")).equals(0);
    });

    testWidgets("never shows a bridged chat's stand-in account as online", (
      t,
    ) async {
      await show(t, row: _dm(network: "whatsapp"));
      session.setPresence(_theo, const PersonPresence(online: true));
      await t.pumpAndSettle();
      check(shown("Online")).equals(0);
    });
  });
}
