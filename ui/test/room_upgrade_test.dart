import "dart:async";

import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/application/room_move.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/moved_banner.dart";
import "package:loom_ui_shell/src/features/inbox/application/inbox_rows.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

const _group = "!weekenders-matrix:example.org";
const _theo = "!theo-matrix:example.org";
const _new = "!weekenders-two:example.org";

void main() {
  test("the preview's upgraded room says where it went, and joins when "
      "asked", () async {
    final session = MockLoom();
    check(await session.roomMove(roomId: _group).first).isNull();
    await check(session.joinSuccessor(roomId: _group)).throws<StateError>();

    session.moveRoom(_group, to: _new);
    check(
      await session.roomMove(roomId: _group).first,
    ).equals(const RoomMove(successor: _new, joined: false));
    // Saying where it went joined nothing.
    check(session.followed).isEmpty();

    check(await session.joinSuccessor(roomId: _group)).equals(_new);
    check(session.followed).deepEquals([_group]);
    check(
      await session.roomMove(roomId: _group).first,
    ).equals(const RoomMove(successor: _new, joined: true));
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
              roomMoveProvider((session, _group)).overrideWith(
                (ref) => moves.stream,
              ),
          ],
          child: MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: still),
              child: Conversation(
                session: session,
                person: group,
                initialRoom: _group,
                tick: () {},
              ),
            ),
          ),
        ),
      );
      scope = ProviderScope.containerOf(t.element(find.byType(Conversation)));
      await t.pumpAndSettle();
    }

    double height(WidgetTester t) => t.getSize(find.byType(MovedBanner)).height;

    testWidgets("is folded away in a chat that has not moved, and unfolds "
        "when it is upgraded", (t) async {
      await show(t);
      check(height(t)).equals(0);
      check(find.text("This chat has moved").evaluate()).isEmpty();

      moves.add(const RoomMove(successor: _new, joined: false));
      await t.pump();
      await t.pump();
      // Opening: part of the way on the frames between.
      await t.pump(const Duration(milliseconds: 60));
      check(height(t)).isGreaterThan(0);
      check(height(t)).isLessThan(MovedBanner.height);
      await t.pumpAndSettle();
      check(height(t)).equals(MovedBanner.height);
      check(find.text("This chat has moved").evaluate()).length.equals(1);
      check(
        find.text("Join the new chat to carry on.").evaluate(),
      ).length.equals(1);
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
      moves.add(const RoomMove(successor: _new, joined: false));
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
      check(
        find.text("It carries on in a new chat.").evaluate(),
      ).length.equals(1);
      check(find.text("Join").evaluate()).isEmpty();

      await t.tap(find.text("Open"));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      // Already in it: nothing to join.
      check(session.followed).isEmpty();
      final open = scope.read(selectedChatProvider);
      check(open?.roomId).equals(_theo);
      check(open?.personId).equals(
        session.book.contacts
            .firstWhere((p) => p.routes.any((r) => r.roomId == _theo))
            .id,
      );
    });

    testWidgets("Join joins on the tap, and says so when the new chat does "
        "not turn up", (t) async {
      await show(t, live: true);
      session.moveRoom(_group, to: _new);
      await t.pumpAndSettle();
      check(session.followed).isEmpty();

      await t.tap(find.text("Join"));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      check(session.followed).deepEquals([_group]);
      // Working: a second tap asks for nothing more.
      await t.tap(find.byType(FilledButton));
      await t.pump();
      check(session.followed).deepEquals([_group]);
      check(find.byType(CircularProgressIndicator).evaluate()).length.equals(1);

      // The preview never lists the new room.
      await t.pump(const Duration(seconds: 16));
      await t.pumpAndSettle();
      check(
        find.text("Could not open the new chat. Try again.").evaluate(),
      ).length.equals(1);
      check(find.text("Open").evaluate()).length.equals(1);
      check(scope.read(selectedChatProvider)?.roomId).isNull();
    });

    testWidgets("a join the server refuses says so and can be tried again", (
      t,
    ) async {
      await show(t);
      // The preview session knows of no upgrade, so joining throws.
      moves.add(const RoomMove(successor: _new, joined: false));
      await t.pumpAndSettle();
      await t.tap(find.text("Join"));
      await t.pumpAndSettle();
      check(
        find.text("Could not join the new chat. Try again.").evaluate(),
      ).length.equals(1);
      check(find.text("Join").evaluate()).length.equals(1);
      check(find.byType(CircularProgressIndicator).evaluate()).isEmpty();
    });
  });
}
