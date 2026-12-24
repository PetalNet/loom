import "dart:async";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_menu.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/reaction_people.dart";
import "package:loom_ui_shell/src/features/networks/matrix_chat.dart";
import "package:loom_ui_shell/src/features/people/application/ignored.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/presentation/ignored_people.dart";
import "package:loom_ui_shell/src/features/settings/presentation/settings_page.dart";
import "package:material_ui/material_ui.dart";

const _room = "!theo-matrix:example.org";
const _theo = "@theo:example.org";

Event _event({String? sender = _theo, bool own = false}) => Event(
  id: "one",
  roomId: _room,
  eventId: r"$one",
  body: "Recorder's ready.",
  time: DateTime(2026),
  delivery: own ? Delivery.sent : Delivery.received,
  sender: sender,
);

/// A session whose list of ignored people comes when the test says.
class _Ignores extends MockLoom {
  final list = StreamController<List<String>>();
  @override
  Stream<List<String>> ignoredUsers() => list.stream;
}

void main() {
  testWidgets("Privacy says no one is ignored only once the list is here", (
    tester,
  ) async {
    final session = _Ignores();
    addTearDown(session.list.close);
    await tester.binding.setSurfaceSize(const Size(420, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(session),
        child: const MaterialApp(home: SettingsPage(initialPage: "privacy")),
      ),
    );
    await tester.pumpAndSettle();
    final Finder none = find.text("No one on Matrix is ignored");
    check(find.text("Loading…").evaluate()).length.equals(1);
    check(none.evaluate()).isEmpty();

    session.list.addError(StateError("offline"));
    await tester.pump();
    await tester.pump();
    check(find.text("Could not load the list").evaluate()).length.equals(1);
    check(none.evaluate()).isEmpty();

    session.list.add(const []);
    await tester.pumpAndSettle();
    check(none.evaluate()).length.equals(1);
  });

  test("only someone else's Matrix account can be ignored", () {
    final session = MockLoom();
    final adapter = MatrixChatAdapter(session);
    check(adapter.canIgnore(_event(), Network.matrix)).isTrue();
    // A bridged person is not a Matrix account.
    check(adapter.canIgnore(_event(), Network.signal)).isFalse();
    check(adapter.canIgnore(_event(own: true), Network.matrix)).isFalse();
    check(adapter.canIgnore(_event(sender: session.userId()), Network.matrix))
        .isFalse();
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
      ProviderScope(
        overrides: previewOverrides(MockLoom()),
        child: const MaterialApp(home: Scaffold(body: SizedBox.expand())),
      ),
    );
    final Finder row = find.text("Ignore this person");
    MessageChoice? picked;
    Future<void> open({required bool own, required bool ignore}) async {
      picked = null;
      unawaited(
        showMessageMenu(
          tester.element(find.byType(Scaffold)),
          event: _event(own: own),
          own: own,
          // High enough for the menu to show Ignore outside More.
          from: const Rect.fromLTWH(20, 120, 160, 40),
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
        child: const MaterialApp(home: IgnoredPeople()),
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

  testWidgets("a group's people each have Ignore in a Matrix room only", (
    tester,
  ) async {
    final session = MockLoom();
    Future<void> open({required bool matrix}) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: previewOverrides(session),
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (c) => TextButton(
                  onPressed: () =>
                      unawaited(showRoomPeople(c, room: _room, matrix: matrix)),
                  child: const Text("Open"),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text("Open"));
      await tester.pumpAndSettle();
    }

    final Finder menu = find.byTooltip("More for Theo Ellis");
    // A bridged room lists its people but offers no Ignore.
    await open(matrix: false);
    check(find.text("Theo Ellis").evaluate()).length.equals(1);
    check(menu.evaluate()).isEmpty();
    await tester.tap(find.byTooltip("Close"));
    await tester.pumpAndSettle();

    // Someone who has posted nothing is ignored from the group's people.
    await open(matrix: true);
    await tester.tap(menu);
    await tester.pumpAndSettle();
    check(find.text("Stop ignoring").evaluate()).isEmpty();
    await tester.tap(find.text("Ignore on Matrix"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Ignore"));
    await tester.pumpAndSettle();
    check(await tester.runAsync(() => session.ignoredUsers().first))
        .isNotNull()
        .deepEquals([_theo]);
    check(find.text("Ignored").evaluate()).length.equals(1);

    await tester.tap(menu);
    await tester.pumpAndSettle();
    check(find.text("Ignore on Matrix").evaluate()).isEmpty();
    await tester.tap(find.text("Stop ignoring"));
    await tester.pumpAndSettle();
    check(await tester.runAsync(() => session.ignoredUsers().first))
        .isNotNull()
        .isEmpty();
    check(find.text("Ignored").evaluate()).isEmpty();
  });

  test("a contact's Matrix account comes from their direct Matrix chat", () {
    final session = MockLoom();
    final Contact theo = session.book.contacts.firstWhere(
      (c) => c.id == "theo",
    );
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
    check(matrixUserOf(theo, {_room: room(direct: true, user: _theo)}))
        .equals(_theo);
    check(matrixUserOf(theo, {_room: room(direct: false, user: _theo)}))
        .isNull();
    check(matrixUserOf(theo, {_room: room(direct: true)})).isNull();
    check(matrixUserOf(theo, const {})).isNull();
  });
}
