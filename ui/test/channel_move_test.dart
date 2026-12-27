import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart";
import "package:loom_ui_shell/src/features/people/application/address_book.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

/// #426: a chat goes to Channels and comes back by hand. #42: a Matrix
/// space's room, a GroupMe group with topics and a Telegram broadcast channel
/// start there, and come back the same way.
void main() {
  const remy = "!remy-chat:example.org";

  Future<MockLoom> open(WidgetTester t, [MockLoom? loom]) async {
    t.view.physicalSize = const Size(420, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final MockLoom session = loom ?? MockLoom();
    // A pinned channel leads the tab as a tile; these tests hold its row.
    for (final Contact p in session.book.contacts) {
      if (p.kind == Kind.channels) {
        await session.setFavourite(roomId: p.routes.first.roomId, on: false);
      }
    }
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: const LoomApp(),
      ),
    );
    await t.pumpAndSettle();
    return session;
  }

  Future<void> window(WidgetTester t, String name) async {
    await t.tap(find.byTooltip(name));
    await t.pumpAndSettle();
  }

  /// Holds the first row called [name] and opens the menu's More section.
  Future<void> hold(WidgetTester t, String name) async {
    final Finder row = find.text(name).first;
    await t.ensureVisible(row);
    await t.pumpAndSettle();
    await t.longPress(row);
    await t.pumpAndSettle();
    await t.tap(find.text("More"));
    await t.pumpAndSettle();
    // The menu is open: Low is in every chat's More section.
    check(find.textContaining("Low")).findsAtLeast(1);
  }

  Future<void> dismiss(WidgetTester t) async {
    await t.tapAt(const Offset(4, 4));
    await t.pumpAndSettle();
  }

  const toChannels = "Move to Channels";
  const toChats = "Move back to Chats";

  testWidgets("a chat moves to Channels by hand and back again", (t) async {
    await open(t);
    const name = "Remy Diaz";
    check(find.text(name)).findsOne();

    await hold(t, name);
    check(find.text(toChannels)).findsOne();
    check(find.text(toChats)).findsNothing();
    await t.tap(find.text(toChannels));
    await t.pumpAndSettle();
    check(find.text(name), because: "it left Chats").findsNothing();

    await window(t, "Channels");
    check(find.text(name), because: "it is in Channels").findsAtLeast(1);
    await hold(t, name);
    check(find.text(toChats)).findsOne();
    check(find.text(toChannels)).findsNothing();
    await t.tap(find.text(toChats));
    await t.pumpAndSettle();
    check(find.text(name), because: "it left Channels").findsNothing();

    await window(t, "Chats");
    check(find.text(name), because: "it is back in Chats").findsOne();
    await hold(t, name);
    check(find.text(toChannels)).findsOne();
    check(find.text(toChats)).findsNothing();
  });

  testWidgets("a server's own channel offers neither move", (t) async {
    await open(t);
    check(find.text("Darkroom")).findsNothing();
    await window(t, "Channels");
    await hold(t, "Darkroom");
    check(find.text(toChannels)).findsNothing();
    check(find.text(toChats)).findsNothing();
    await dismiss(t);
    check(find.text("Darkroom")).findsAtLeast(1);
  });

  testWidgets("moving one chat leaves the others where they were", (t) async {
    await open(t);
    await hold(t, "Remy Diaz");
    await t.tap(find.text(toChannels));
    await t.pumpAndSettle();
    check(find.text("Nora James")).findsOne();
    await window(t, "Channels");
    check(find.text("Nora James")).findsNothing();
    check(find.text("Darkroom")).findsAtLeast(1);
    // The channel beside the moved chat is still a server's own.
    await hold(t, "Darkroom");
    check(find.text(toChannels)).findsNothing();
    check(find.text(toChats)).findsNothing();
  });

  testWidgets("a space's room Loom placed can go back to Chats for good", (
    t,
  ) async {
    final MockLoom session = await open(
      t,
      MockLoom(
        spaces: const {remy: "Garden Club"},
        placed: const {remy: Network.matrix},
      ),
    );
    final ProviderContainer scope = ProviderScope.containerOf(
      t.element(find.byType(LoomApp)),
    );
    AddressBook book() => scope.read(addressBookProvider(session));
    const name = "Remy Diaz";
    check(find.text(name), because: "nobody moved it").findsNothing();
    check(book().channelMoves.values).isEmpty();

    await window(t, "Channels");
    check(find.text(name)).findsAtLeast(1);
    await hold(t, name);
    check(find.text(toChannels)).findsNothing();
    await t.tap(find.text(toChats));
    await t.pumpAndSettle();
    check(book().channelMoves.values).deepEquals([false]);
    check(book().store.get("channel/${book().channelMoves.keys.single}"))
        .equals(false);

    // Still a channel to the core, whose next word does not undo the choice.
    await session.setMuted(roomId: remy, on: true);
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("Garden Club"));
    await t.pumpAndSettle();
    check(find.text("Still in Chats")).findsOne();
    check(find.byKey(const ValueKey("waiting remy"))).findsOne();
    check(find.byKey(const ValueKey("card remy"))).findsNothing();

    await window(t, "Chats");
    check(find.text(name)).findsOne();
    await hold(t, name);
    check(find.text(toChannels)).findsOne();
    check(find.text(toChats)).findsNothing();
  });

  testWidgets("a Telegram channel Loom placed can go back to Chats", (t) async {
    await open(t, MockLoom(placed: const {remy: Network.telegram}));
    const name = "Remy Diaz";
    check(find.text(name)).findsNothing();
    await window(t, "Channels");
    await t.tap(find.byTooltip("Communities"));
    await t.pumpAndSettle();
    check(find.byKey(const ValueKey("card remy"))).findsOne();
    await hold(t, name);
    check(find.text(toChannels)).findsNothing();
    await t.tap(find.text(toChats));
    await t.pumpAndSettle();
    check(find.text(name)).findsNothing();
    await window(t, "Chats");
    check(find.text(name)).findsOne();
  });

  testWidgets("a GroupMe server's channel can go back to Chats", (t) async {
    await open(
      t,
      MockLoom(
        spaces: const {remy: "Rowing Club"},
        placed: const {remy: Network.groupme},
      ),
    );
    const name = "Remy Diaz";
    check(find.text(name)).findsNothing();
    await window(t, "Channels");
    await t.tap(find.byTooltip("Rowing Club"));
    await t.pumpAndSettle();
    check(find.text("1 channel · GroupMe")).findsOne();
    await hold(t, name);
    check(find.text(toChannels)).findsNothing();
    await t.tap(find.text(toChats));
    await t.pumpAndSettle();
    await window(t, "Chats");
    check(find.text(name)).findsOne();
  });

  testWidgets("a Slack workspace's own channel offers neither move", (t) async {
    await open(
      t,
      MockLoom(
        spaces: const {remy: "Petal Lab"},
        placed: const {remy: Network.slack},
      ),
    );
    await window(t, "Channels");
    await hold(t, "Remy Diaz");
    check(find.text(toChannels)).findsNothing();
    check(find.text(toChats)).findsNothing();
  });
}
