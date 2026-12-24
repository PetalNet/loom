import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

/// #426: a chat goes to Channels, and comes back, only by hand.
void main() {
  Future<MockLoom> open(WidgetTester t) async {
    t.view.physicalSize = const Size(420, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final session = MockLoom();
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
}
