import "dart:async";

import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/application/room_move.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/moved_banner.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/open_chat.dart";
import "package:loom_ui_shell/src/features/inbox/application/inbox_rows.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

const _group = "!weekenders-matrix:example.org";
const _theo = "!theo-matrix:example.org";
const _new = "!weekenders-two:example.org";
const _other = "!elsewhere:mallory.example";

void main() {
  test("the preview's upgraded room says where it went, and joins when "
      "asked", () async {
    final session = MockLoom();
    check(await session.roomMove(roomId: _group).first).isNull();
    await check(session.joinSuccessor(roomId: _group, confirmed: _new))
        .throws<StateError>();

    session.moveRoom(_group, to: _new);
    check(await session.roomMove(roomId: _group).first)
        .equals(const RoomMove(successor: _new, joined: false, linked: false));
    // Saying where it went joined nothing.
    check(session.followed).isEmpty();

    // Agreed to another room: nothing is joined.
    await check(session.joinSuccessor(roomId: _group, confirmed: _theo))
        .throws<SuccessorChanged>(
          (e) => e
              .has((e) => e.to, "to")
              .equals(
                const RoomMove(successor: _new, joined: false, linked: false),
              ),
        );
    check(session.followed).isEmpty();

    check(await session.joinSuccessor(roomId: _group, confirmed: _new))
        .equals(_new);
    check(session.followed).deepEquals([_group]);
    check(await session.roomMove(roomId: _group).first)
        .equals(const RoomMove(successor: _new, joined: true, linked: true));
  });

  group("the banner", () {
    late MockLoom session;
    late Contact group;
    late StreamController<RoomMove?> moves;
    late ProviderContainer scope;

    Future<void> show(
      WidgetTester t, {
      bool still = false,
      bool live = false,
    }) async {
      session = MockLoom();
      group = session.book.contacts.firstWhere((p) => p.id == "weekenders");
      moves = StreamController<RoomMove?>();
      // Never listened to when the session answers: closing would not end.
      addTearDown(() => unawaited(moves.close()));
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
              group.id,
            ).overrideWithValue(const AsyncData(IListConst([]))),
            // Otherwise the preview session's own answer.
            if (!live)
              roomMoveProvider((session, _group))
                  .overrideWith((ref) => moves.stream),
          ],
          child: MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: still),
              child: Conversation(
                session: session,
                person: group,
                initialRoom: _group,
              ),
            ),
          ),
        ),
      );
      scope = ProviderScope.containerOf(t.element(find.byType(Conversation)));
      await t.pumpAndSettle();
    }

    double height(WidgetTester t) => t.getSize(find.byType(MovedBanner)).height;

    /// Taps the strip's button, then the same word in the dialog that names
    /// the room.
    Future<void> agree(WidgetTester t, String action) async {
      await t.tap(find.text(action));
      await t.pumpAndSettle();
      // It is a different room, and this is the one.
      check(find.text(_new).evaluate()).length.equals(1);
      check(find.textContaining("This is a different room").evaluate()).length
          .equals(1);
      check(session.followed).isEmpty();
      await t.tap(find.text(action).last);
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
    }

    testWidgets("is folded away in a chat that has not moved, and unfolds "
        "when it is upgraded", (t) async {
      await show(t);
      check(height(t)).equals(0);
      check(find.text("This chat has moved").evaluate()).isEmpty();

      moves.add(const RoomMove(successor: _new, joined: false, linked: false));
      await t.pump();
      await t.pump();
      // Opening: part of the way on the frames between.
      await t.pump(const Duration(milliseconds: 60));
      check(height(t)).isGreaterThan(0);
      check(height(t)).isLessThan(MovedBanner.height);
      await t.pumpAndSettle();
      check(height(t)).equals(MovedBanner.height);
      check(find.text("This chat has moved").evaluate()).length.equals(1);
      check(find.text("Join the new chat to carry on.").evaluate()).length
          .equals(1);
      check(find.text("Join").evaluate()).length.equals(1);
      // Showing it joined nothing.
      check(session.followed).isEmpty();

      moves.add(null);
      await t.pump();
      await t.pump();
      await t.pump(const Duration(milliseconds: 60));
      // Closing: what it showed is still drawn as it shrinks.
      check(height(t)).isGreaterThan(0);
      check(find.text("This chat has moved").evaluate()).length.equals(1);
      await t.pumpAndSettle();
      check(height(t)).equals(0);
    });

    testWidgets("with reduced motion it opens at once", (t) async {
      await show(t, still: true);
      moves.add(const RoomMove(successor: _new, joined: false, linked: false));
      await t.pump();
      await t.pump();
      check(height(t)).equals(MovedBanner.height);
    });

    testWidgets("Open goes to the new chat this account is already in", (
      t,
    ) async {
      // A wide window has one chat pane, so opening a chat selects it.
      t.view
        ..physicalSize = const Size(1400, 900)
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await show(t, live: true);
      session.moveRoom(_group, to: _theo);
      await t.pumpAndSettle();
      check(find.text("It carries on in a new chat.").evaluate()).length
          .equals(1);
      check(find.text("Join").evaluate()).isEmpty();

      await t.tap(find.text("Open"));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      // Already in it: nothing to join.
      check(session.followed).isEmpty();
      final Selection? open = scope.read(selectedChatProvider);
      check(open?.roomId).equals(_theo);
      check(open?.personId).equals(
        session.book.contacts
            .firstWhere((p) => p.routes.any((r) => r.roomId == _theo))
            .id,
      );
    });

    testWidgets("Join says which room it is, and joins nothing on Cancel", (
      t,
    ) async {
      await show(t, live: true);
      session.moveRoom(_group, to: _new);
      await t.pumpAndSettle();
      await t.tap(find.text("Join"));
      await t.pumpAndSettle();
      check(find.text(_new).evaluate()).length.equals(1);
      await t.tap(find.text("Cancel"));
      await t.pumpAndSettle();
      check(session.followed).isEmpty();
      check(find.text("Join").evaluate()).length.equals(1);
    });

    testWidgets("a chat that does not say it replaced this one is named "
        "before it opens", (t) async {
      t.view
        ..physicalSize = const Size(1400, 900)
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await show(t, live: true);
      session
        ..unconfirmed.add(_group)
        ..moveRoom(_group, to: _theo);
      await t.pumpAndSettle();
      check(find.text("It points to another of your chats.").evaluate()).length
          .equals(1);
      await t.tap(find.text("Open"));
      await t.pumpAndSettle();
      check(find.text(_theo).evaluate()).length.equals(1);
      check(scope.read(selectedChatProvider)?.roomId).isNull();
      await t.tap(find.text("Open").last);
      await t.pumpAndSettle();
      check(scope.read(selectedChatProvider)?.roomId).equals(_theo);
    });

    testWidgets("Join opens the new chat in place of the old one", (t) async {
      await show(t, live: true);
      // Opened from the inbox, as a phone does.
      final Element under = t.element(find.byType(Conversation));
      openChat(under, session, group, room: _group);
      await t.pumpAndSettle();
      session
        ..arriving = const Contact(
          id: "weekenders-two",
          name: "Weekend walks two",
          routes: [
            Endpoint(
              roomId: _new,
              network: Network.matrix,
              handle: "@weekenders:example.org",
            ),
          ],
          kind: Kind.channels,
        )
        ..moveRoom(_group, to: _new);
      await t.pumpAndSettle();
      await agree(t, "Join");
      await t.pumpAndSettle();
      check(session.followed).deepEquals([_group]);
      check(t.widget<Conversation>(find.byType(Conversation)).initialRoom)
          .equals(_new);
      check(scope.read(selectedChatProvider)?.roomId).equals(_new);
      // Back leaves both: the page the old chat was opened over shows.
      Navigator.of(t.element(find.byType(Conversation))).pop();
      await t.pumpAndSettle();
      check(t.element(find.byType(Conversation))).identicalTo(under);
    });

    testWidgets("a chat pointed at another room while the dialog is up joins "
        "neither, and asks about the other", (t) async {
      await show(t, live: true);
      session.moveRoom(_group, to: _new);
      await t.pumpAndSettle();
      await t.tap(find.text("Join"));
      await t.pumpAndSettle();
      check(find.text(_new).evaluate()).length.equals(1);

      session.moveRoom(_group, to: _other);
      await t.pumpAndSettle();
      // The dialog still names the room it asked about.
      check(find.text(_new).evaluate()).length.equals(1);
      await t.tap(find.text("Join").last);
      await t.pumpAndSettle();
      check(session.followed).isEmpty();
      check(find.text(_new).evaluate()).isEmpty();
      check(find.text(_other).evaluate()).length.equals(1);
      check(find.textContaining("not the one you agreed to").evaluate()).length
          .equals(1);

      // Cancel ends it: nothing joined, nothing failed, nothing working.
      await t.tap(find.text("Cancel"));
      await t.pumpAndSettle();
      check(session.followed).isEmpty();
      check(find.text("Join the new chat to carry on.").evaluate()).length
          .equals(1);
      check(find.byType(CircularProgressIndicator).evaluate()).isEmpty();

      // Asked afresh, it names the other room, and joins that one.
      await t.tap(find.text("Join"));
      await t.pumpAndSettle();
      check(find.text(_other).evaluate()).length.equals(1);
      await t.tap(find.text("Join").last);
      await t.pump();
      check(session.followed).deepEquals([_group]);
      await t.pump(const Duration(seconds: 16));
      await t.pumpAndSettle();
    });

    testWidgets("agreeing to the other room joins it, however often it "
        "changes", (t) async {
      await show(t, live: true);
      session.moveRoom(_group, to: _new);
      await t.pumpAndSettle();
      await t.tap(find.text("Join"));
      await t.pumpAndSettle();
      for (final String to in [_other, _new, _other]) {
        session.moveRoom(_group, to: to);
        await t.pumpAndSettle();
        await t.tap(find.text("Join").last);
        await t.pumpAndSettle();
        check(session.followed).isEmpty();
        check(find.text(to).evaluate()).length.equals(1);
      }
      await t.tap(find.text("Join").last);
      await t.pump();
      check(session.followed).deepEquals([_group]);
      await t.pump(const Duration(seconds: 16));
      await t.pumpAndSettle();
    });

    testWidgets("a chat pointed at one this account is in is asked about "
        "before that opens, though it says it replaced this one", (t) async {
      t.view
        ..physicalSize = const Size(1400, 900)
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await show(t, live: true);
      session.moveRoom(_group, to: _new);
      await t.pumpAndSettle();
      await t.tap(find.text("Join"));
      await t.pumpAndSettle();
      session.moveRoom(_group, to: _theo);
      await t.pumpAndSettle();
      await t.tap(find.text("Join"));
      await t.pumpAndSettle();
      check(find.text("Open the other chat?").evaluate()).length.equals(1);
      check(find.text(_theo).evaluate()).length.equals(1);
      check(scope.read(selectedChatProvider)?.roomId).isNull();
      await t.tap(find.text("Open").last);
      await t.pumpAndSettle();
      check(session.followed).isEmpty();
      check(scope.read(selectedChatProvider)?.roomId).equals(_theo);
    });

    testWidgets("the dialog shows all of a long room ID", (t) async {
      t.view
        ..physicalSize = const Size(360, 740)
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await show(t, live: true);
      final id = "!${"walks" * 45}:example.org";
      session.moveRoom(_group, to: id);
      await t.pumpAndSettle();
      await t.tap(find.text("Join"));
      await t.pumpAndSettle();
      check(t.takeException()).isNull();
      final RenderParagraph shown = t.renderObject(find.text(id));
      check(shown.didExceedMaxLines).isFalse();
      await t.tap(find.text("Cancel"));
      await t.pumpAndSettle();
    });

    testWidgets("Join joins on the tap, and says so when the new chat does "
        "not turn up", (t) async {
      await show(t, live: true);
      session.moveRoom(_group, to: _new);
      await t.pumpAndSettle();
      check(session.followed).isEmpty();

      await agree(t, "Join");
      check(session.followed).deepEquals([_group]);
      // Working: a second tap asks for nothing more.
      await t.tap(find.byType(FilledButton));
      await t.pump();
      check(session.followed).deepEquals([_group]);
      check(find.byType(CircularProgressIndicator).evaluate()).length.equals(1);

      // The preview never lists the new room.
      await t.pump(const Duration(seconds: 16));
      await t.pumpAndSettle();
      check(find.text("Could not open the new chat. Try again.").evaluate())
          .length
          .equals(1);
      check(find.text("Open").evaluate()).length.equals(1);
      check(scope.read(selectedChatProvider)?.roomId).isNull();
    });

    testWidgets("a join the server refuses says so and can be tried again", (
      t,
    ) async {
      await show(t);
      // The preview session knows of no upgrade, so joining throws.
      moves.add(const RoomMove(successor: _new, joined: false, linked: false));
      await t.pumpAndSettle();
      await agree(t, "Join");
      await t.pumpAndSettle();
      check(find.text("Could not join the new chat. Try again.").evaluate())
          .length
          .equals(1);
      check(find.text("Join").evaluate()).length.equals(1);
      check(find.byType(CircularProgressIndicator).evaluate()).isEmpty();
    });
  });
}
