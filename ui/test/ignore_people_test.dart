import "dart:async";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_menu.dart";
import "package:loom_ui_shell/src/features/networks/matrix_chat.dart";
import "package:loom_ui_shell/src/features/people/application/ignored.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/presentation/ignored_people.dart";
import "package:material_ui/material_ui.dart";

const _room = "!theo-matrix:example.org";
const _theo = "@theo:example.org";

Event _event({String? sender = _theo, bool own = false}) => (
  id: "one",
  roomId: _room,
  eventId: r"$one",
  body: "Recorder's ready.",
  time: DateTime(2026),
  delivery: own ? Delivery.sent : Delivery.received,
  uploadPercent: null,
  readAt: null,
  media: null,
  geo: null,
  html: null,
  reply: null,
  sender: sender,
  senderName: null,
  senderAvatar: null,
  kind: "text",
  edited: false,
  readers: const [],
  reactions: const {},
  myReactions: const {},
  tapbacks: const {},
  rejected: null,
);

void main() {
  test("only someone else's Matrix account can be ignored", () {
    final session = MockLoom();
    final adapter = MatrixChatAdapter(session);
    check(adapter.canIgnore(_event(), Network.matrix)).isTrue();
    // A bridged person is not a Matrix account.
    check(adapter.canIgnore(_event(), Network.signal)).isFalse();
    check(adapter.canIgnore(_event(own: true), Network.matrix)).isFalse();
    check(
      adapter.canIgnore(_event(sender: session.userId()), Network.matrix),
    ).isFalse();
    check(adapter.canIgnore(_event(sender: null), Network.matrix)).isFalse();
  });

  test("an ignored person's messages leave the chat and come back", () async {
    final session = MockLoom();
    Future<List<String>> senders() async => [
      for (final e in await session.timeline(roomId: _room).first)
        if (!e.isOwn) e.sender,
    ];
    check(await senders()).contains(_theo);
    check(await session.ignoredUsers().first).isEmpty();

    await session.setIgnored(userId: _theo, on: true);
    check(await session.ignoredUsers().first).deepEquals([_theo]);
    check(await senders()).isEmpty();

    await session.setIgnored(userId: _theo, on: false);
    check(await session.ignoredUsers().first).isEmpty();
    check(await senders()).contains(_theo);
  });

  testWidgets("the message menu offers Ignore only where it can work", (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: SizedBox.expand())),
    );
    final row = find.text("Ignore this person");
    MessageChoice? picked;
    Future<void> open({required bool own, required bool ignore}) async {
      picked = null;
      unawaited(
        showMessageMenu(
          tester.element(find.byType(Scaffold)),
          event: _event(own: own),
          own: own,
          from: const Rect.fromLTWH(20, 300, 160, 40),
          ignore: ignore,
        ).then((choice) => picked = choice),
      );
      await tester.pumpAndSettle();
    }

    Future<void> close() async {
      Navigator.of(tester.element(find.text("Reply"))).pop();
      await tester.pumpAndSettle();
    }

    await open(own: false, ignore: false);
    check(row.evaluate()).isEmpty();
    await close();

    await open(own: true, ignore: true);
    check(row.evaluate()).isEmpty();
    await close();

    await open(own: false, ignore: true);
    await tester.tap(row);
    await tester.pumpAndSettle();
    check(picked).equals(MessageAction.ignore);
  });

  testWidgets("Settings lists ignored people and takes one off the list", (
    tester,
  ) async {
    final session = MockLoom();
    await tester.runAsync(
      () => session.setIgnored(userId: "@pest:example.org", on: true),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(session),
        child: MaterialApp(home: IgnoredPeople(session: session)),
      ),
    );
    await tester.pumpAndSettle();
    check(find.text("@pest:example.org").evaluate()).length.equals(1);
    check(find.text("No one is ignored").evaluate()).isEmpty();

    await tester.tap(find.text("Stop ignoring"));
    await tester.pumpAndSettle();
    check(find.text("@pest:example.org").evaluate()).isEmpty();
    check(find.text("No one is ignored").evaluate()).length.equals(1);
  });

  test("a contact's Matrix account comes from their direct Matrix chat", () {
    final session = MockLoom();
    final theo = session.book.contacts.firstWhere((c) => c.id == "theo");
    RoomSummary room({required bool direct, String? user}) => RoomSummary(
      id: _room,
      name: "Theo Ellis",
      previewSettled: true,
      lastRead: false,
      unread: BigInt.zero,
      encrypted: true,
      network: "matrix",
      dmIdentifiers: const [],
      dmUser: user,
      isDirect: direct,
      markedUnread: false,
      invite: false,
      isSpace: false,
      isChannel: false,
      isBridgeBot: false,
      favourite: false,
      lowPriority: false,
      muted: false,
      archived: false,
      faces: const [],
      reactions: true,
    );
    check(
      matrixUserOf(theo, {_room: room(direct: true, user: _theo)}),
    ).equals(_theo);
    check(matrixUserOf(theo, {_room: room(direct: false, user: _theo)})).isNull();
    check(matrixUserOf(theo, {_room: room(direct: true)})).isNull();
    check(matrixUserOf(theo, const {})).isNull();
  });
}
