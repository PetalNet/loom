import "package:checks/checks.dart";
import "package:flutter/gestures.dart"
    show PointerDeviceKind, kSecondaryMouseButton;
import "package:flutter/rendering.dart" show RenderParagraph;
import "package:flutter/services.dart" show LogicalKeyboardKey;
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart"
    show Conversation;
import "package:loom_ui_shell/src/features/conversation/presentation/message_menu.dart"
    show MenuSurface;
import "package:loom_ui_shell/src/features/conversation/presentation/message_text.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/pin_drag.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/swipe_row.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

import "people_book.dart";

void main() {
  test("the latest message is yours, read by someone, or theirs", () {
    RoomSummary room(String id, String sender, {bool read = false}) =>
        RoomSummary(
          faces: const [],
          reactions: true,
          id: id,
          name: id,
          lastSender: sender,
          lastMessage: "hi",
          lastTs: BigInt.one,
          lastRead: read,
          unread: BigInt.zero,
          previewSettled: true,
          encrypted: true,
          network: "matrix",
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
        );
    final List<ThreadRow> rows = inboxOf("@me:x", [
      room("!sent:x", "@me:x"),
      room("!read:x", "@me:x", read: true),
      room("!theirs:x", "@them:x", read: true),
    ]);
    Delivery of(String id) =>
        rows.firstWhere((r) => r.latest.roomId == id).latest.delivery;
    check(of("!sent:x")).equals(Delivery.sent);
    check(of("!read:x")).equals(Delivery.read);
    check(of("!theirs:x")).equals(Delivery.received);
  });

  testWidgets("your latest message leads its row with You:", (t) async {
    final session = MockLoom();
    final Contact lev = session.book.contacts.firstWhere((p) => p.id == "lev");
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: const LoomApp(),
      ),
    );
    await t.pumpAndSettle();
    Finder row(String text) => find.text(text, findRichText: true);
    // The row merges its semantics, so look for the tick itself.
    final Finder sent = find.byWidgetPredicate(
      (w) => w is Icon && w.semanticLabel == "Sent",
    );
    check(row("Here’s the track I meant.")).findsOne();
    check(sent).findsNothing();

    await session.sendText(roomId: lev.routes.first.roomId, body: "On it.");
    await t.pumpAndSettle();
    check(row("You: On it.")).findsOne();
    check(sent).findsOne();
  });

  testWidgets("Channels lead with pinned channels, Chats with people", (
    t,
  ) async {
    t.view.physicalSize = const Size(420, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(MockLoom())],
        child: const LoomApp(),
      ),
    );
    await t.pumpAndSettle();
    Finder grid(String name) =>
        find.descendant(of: find.byType(SliverGrid), matching: find.text(name));
    // Channels pins are one line of chips, not a grid (#436).
    Finder chip(String name) => find.descendant(
      of: find.byKey(const ValueKey("channel pins")),
      matching: find.text(name),
    );
    check(grid("Theo")).findsOne();
    check(grid("Darkroom")).findsNothing();
    check(chip("Darkroom")).findsNothing();
    await t.tap(find.byTooltip("Channels"));
    await t.pumpAndSettle();
    check(find.byType(SliverGrid)).findsNothing();
    check(find.text("Theo")).findsNothing();
    check(chip("Darkroom")).findsOne();
  });

  testWidgets("a right-click opens a plain chat menu at the pointer", (
    t,
  ) async {
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(MockLoom())],
        child: const LoomApp(),
      ),
    );
    await t.pumpAndSettle();
    // Holding the mouse's main button is no long press.
    for (final name in ["Theo", "Remy Diaz"]) {
      final TestGesture hold = await t.startGesture(
        t.getCenter(find.text(name)),
        kind: PointerDeviceKind.mouse,
      );
      await t.pump(const Duration(seconds: 1));
      check(find.text("Mute")).findsNothing();
      await hold.cancel();
      await hold.removePointer();
      await t.pumpAndSettle();
    }
    final TestGesture mouse = await t.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await mouse.addPointer(location: Offset.zero);
    // A pin in the grid, then a row in the list.
    for (final (name, pin) in [("Theo", "Unpin"), ("Remy Diaz", "Pin")]) {
      final Offset at = t.getCenter(find.text(name));
      await mouse.moveTo(at);
      await t.pumpAndSettle();
      check(find.byTooltip("More")).findsNothing();
      await mouse.down(at);
      await mouse.up();
      await t.pumpAndSettle();
      final Finder item = find.widgetWithText(MenuItemButton, pin);
      check(item).findsOne();
      check((t.getTopLeft(item) - at).distance).isLessThan(16);
      check(find.byType(BackdropFilter)).findsNothing();
      check(find.text("Move to Low")).findsNothing();
      await mouse.moveTo(t.getCenter(find.text("More")));
      await t.pumpAndSettle();
      check(find.text("Move to Low")).findsOne();
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      check(item).findsNothing();
    }
    // With a menu open, a right-click elsewhere opens that chat's instead,
    // and a click only closes it.
    Future<void> press(Offset at) async {
      await mouse.moveTo(at);
      await mouse.down(at);
      await t.pump();
      await mouse.up();
      await t.pumpAndSettle();
    }

    await press(t.getCenter(find.text("Remy Diaz")));
    check(find.widgetWithText(MenuItemButton, "Pin")).findsOne();
    final Offset other = t.getCenter(find.text("Theo"));
    await press(other);
    check(find.widgetWithText(MenuItemButton, "Pin")).findsNothing();
    final Finder unpin = find.widgetWithText(MenuItemButton, "Unpin");
    check(unpin).findsOne();
    check((t.getTopLeft(unpin) - other).distance).isLessThan(16);
    await t.tapAt(
      t.getCenter(find.text("Lev Novak")),
      kind: PointerDeviceKind.mouse,
    );
    await t.pumpAndSettle();
    check(find.byType(MenuItemButton)).findsNothing();
    check(find.byType(Conversation)).findsNothing();
    // Choosing an action runs it: Remy joins the pins.
    final Offset at = t.getCenter(find.text("Remy Diaz"));
    await mouse.moveTo(at);
    await mouse.down(at);
    await mouse.up();
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(MenuItemButton, "Pin"));
    await t.pumpAndSettle();
    check(find.byType(MenuItemButton)).findsNothing();
    // The seventh pin, past the six that show.
    await t.tap(find.text("Expand (+1)"));
    await t.pumpAndSettle();
    check(
      find.descendant(
        of: find.byType(SliverGrid),
        matching: find.textContaining("Remy"),
      ),
    ).findsOne();
  });

  group("a held item stays where it was", () {
    Future<void> app(WidgetTester t, Size size) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        ProviderScope(
          overrides: [...previewOverrides(MockLoom())],
          child: const LoomApp(),
        ),
      );
      await t.pumpAndSettle();
    }

    /// Holds [text], then opens More, checking on every frame that its lifted
    /// copy stays on the original and the menu stays on the screen beside it.
    /// [paged] is whether More opens in the menu's place.
    Future<void> holds(
      WidgetTester t,
      Finder text, {
      required bool above,
      required bool paged,
    }) async {
      final Rect at = t.getRect(text);
      final double screen = t.view.physicalSize.height;
      final Finder menu = find.byType(MenuSurface);
      void still() {
        for (final Rect r in [t.getRect(text.first), t.getRect(text.last)]) {
          check((r.topLeft - at.topLeft).distance).isLessThan(.01);
          check((r.bottomRight - at.bottomRight).distance).isLessThan(.01);
        }
        final Rect m = t.getRect(menu);
        check(m.top).isGreaterOrEqual(16);
        check(m.bottom).isLessOrEqual(screen - 16);
        above
            ? check(m.bottom).isLessThan(at.top)
            : check(m.top).isGreaterThan(at.bottom);
      }

      final TestGesture finger = await t.startGesture(at.center);
      for (var i = 0; i < 60 && menu.evaluate().isEmpty; i++) {
        check(t.getRect(text)).equals(at);
        await t.pump(const Duration(milliseconds: 16));
      }
      check(text).findsExactly(2);
      for (var i = 0; i < 20; i++) {
        still();
        await t.pump(const Duration(milliseconds: 16));
      }
      await finger.up();
      await t.pumpAndSettle();
      await t.tap(find.descendant(of: menu, matching: find.text("More")));
      await t.pump();
      for (var i = 0; i < 20; i++) {
        await t.pump(const Duration(milliseconds: 16));
        still();
      }
      await t.pumpAndSettle();
      check(find.text("Back").evaluate().length).equals(paged ? 1 : 0);
    }

    testWidgets("a chat, with its menu below", (t) async {
      await app(t, const Size(412, 1000));
      await holds(t, find.text("Remy Diaz"), above: false, paged: false);
    });

    testWidgets("a chat near the bottom, with its menu above", (t) async {
      await app(t, const Size(412, 560));
      await holds(t, find.text("Remy Diaz"), above: true, paged: true);
      check(find.text("Ghost Mode")).findsNothing();
      check(find.text("Move to Low")).findsOne();
    });

    testWidgets("a chat whose menu fits neither side, with more in More", (
      t,
    ) async {
      await app(t, const Size(412, 640));
      // Up past the account button's row, to the middle of the window.
      t
          .widget<CustomScrollView>(find.byType(CustomScrollView))
          .controller!
          .jumpTo(58);
      await t.pump();
      await t.longPress(find.text("Lev Novak"));
      await t.pumpAndSettle();
      check(find.text("Archive")).findsOne();
      check(find.text("Ghost Mode")).findsNothing();
      await t.tap(find.text("More"));
      await t.pumpAndSettle();
      check(find.text("Archive")).findsNothing();
      check(find.text("Ghost Mode")).findsOne();
      check(find.text("Move to Low")).findsOne();
      check(
        t
            .getRect(find.byType(MenuSurface))
            .overlaps(t.getRect(find.text("Lev Novak").last)),
      ).isFalse();
      await t.tap(find.text("Back"));
      await t.pumpAndSettle();
      check(find.text("Archive")).findsOne();
      check(find.text("Ghost Mode")).findsNothing();
    });

    testWidgets("a last message, with its menu above its reactions", (t) async {
      await app(t, const Size(412, 840));
      await t.tap(find.text("Remy Diaz"));
      await t.pumpAndSettle();
      final Finder texts = find.descendant(
        of: find.byType(MessageText),
        matching: find.byType(RichText),
      );
      final String last = texts
          .evaluate()
          .map((e) => (e.widget as RichText).text.toPlainText())
          .last;
      await holds(t, find.text(last), above: true, paged: false);
      final Rect bar = t.getRect(find.byTooltip("React 👍"));
      check(bar.top).isGreaterThan(t.getRect(find.byType(MenuSurface)).bottom);
      check(bar.bottom).isLessThan(t.getRect(find.text(last).last).top);
    });
  });

  testWidgets("rows and pins grow to fit large text", (t) async {
    // The test font is about twice as wide as the app's.
    t.view.physicalSize = const Size(800, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    final Finder row = find.ancestor(
      of: find.text("Here’s the track I meant.", findRichText: true),
      matching: find.byType(SwipeRow),
    );
    for (final (scale, height) in [(1.0, 72.0), (2.0, 96.0)]) {
      t.platformDispatcher.textScaleFactorTestValue = scale;
      await t.pumpWidget(
        ProviderScope(
          overrides: [...previewOverrides(MockLoom())],
          child: const LoomApp(),
        ),
      );
      await t.pumpAndSettle();
      check(t.getSize(row).height).isCloseTo(height, 4);
      // A pinned chat's message shows whole, inside its tile.
      final Finder pin = find.ancestor(
        of: find.text("Found it!"),
        matching: find.byType(PinDrag),
      );
      check(t.getRect(pin).bottom - t.getRect(find.text("Found it!")).bottom)
          .isGreaterOrEqual(4);
      check(t.getSize(find.text("Found it!")).height)
          .isCloseTo(12 * 1.24 * scale, 1);
      // Channels lists the shorter rows; any overflow fails the test.
      await t.tap(find.byTooltip("Channels"));
      await t.pumpAndSettle();
      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets("the selected window shows its whole label or none", (t) async {
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final shown = <double>[];
    for (final width in [360.0, 420.0, 1280.0]) {
      t.view.physicalSize = Size(width, 800);
      await t.pumpWidget(
        ProviderScope(
          overrides: [...previewOverrides(MockLoom())],
          child: const LoomApp(),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.byTooltip("Channels"));
      await t.pumpAndSettle();
      final Finder label = find.descendant(
        of: find.byTooltip("Channels"),
        matching: find.text("Channels"),
      );
      if (label.evaluate().isEmpty) continue;
      final RenderParagraph text = t.renderObject<RenderParagraph>(label);
      check(text.didExceedMaxLines, because: "at $width").isFalse();
      check(
        text.size.width,
        because: "at $width",
      ).isGreaterOrEqual(text.getMaxIntrinsicWidth(double.infinity));
      shown.add(width);
      await t.pumpWidget(const SizedBox());
    }
    check(shown).contains(420);
  });

  testWidgets("channels sit in their server's card, else in Communities", (
    t,
  ) async {
    t.view.physicalSize = const Size(420, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(MockLoom())],
        child: const LoomApp(),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("Channels"));
    await t.pumpAndSettle();
    double y(String key) => t.getTopLeft(find.byKey(ValueKey(key))).dy;
    // The server with unread channels leads, then the quiet one, then the
    // channels without a server; each card is in recency order, so
    // Screenings (Google Chat) sits between the two Matrix rooms.
    final order = [
      "server Field Notes",
      "card studio",
      "card darkroom",
      "card gear",
      "server Cutting Room",
      "card edits",
      "server Communities",
      "card weekenders",
      "card screenings",
      "card listening",
    ];
    for (final (a, b) in [
      for (var i = 1; i < order.length; i++) (order[i - 1], order[i]),
    ]) {
      check(y(a), because: "$a above $b").isLessOrEqual(y(b));
    }
    check(y("card studio")).isLessThan(y("card darkroom"));
  });

  testWidgets("an empty chat loads with a skeleton, then shows nothing", (
    t,
  ) async {
    // #330: Nora's chat is still being filled; Remy's has no messages.
    final session = _Empty({"nora": false, "remy": true});
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: const LoomApp(),
      ),
    );
    await t.pumpAndSettle();
    final Finder skeleton = find.byWidgetPredicate(
      (w) =>
          w is Container &&
          w.constraints ==
              const BoxConstraints.tightFor(width: 160, height: 10),
    );
    check(find.text("Remy Diaz")).findsOne();
    check(find.text("We saved you a seat.", findRichText: true)).findsNothing();
    check(skeleton).findsOne();
    check(session.fills, because: "the inbox starts the fill").isGreaterThan(0);
    double y(Finder f) => t.getCenter(f).dy;
    check(
      (y(skeleton) - y(find.text("Nora James"))).abs(),
      because: "the skeleton is Nora's preview line",
    ).isLessThan(40);
  });
}

/// The mock, with some chats emptied: true once the core has looked for
/// their newest message and found none, false while it still looks.
final class _Empty extends MockLoom {
  new(this.settled);
  final Map<String, bool> settled;
  int fills = 0;

  @override
  Future<void> fillPreviews() async => fills++;

  @override
  Stream<List<RoomSummary>> rooms() => super.rooms().map(
    (rs) => [
      for (final r in rs)
        switch (settled.entries
            .where(
              (e) => book.contacts
                  .firstWhere((p) => p.id == e.key)
                  .routes
                  .any((route) => route.roomId == r.id),
            )
            .firstOrNull) {
          final MapEntry<String, bool> e? => RoomSummary(
            id: r.id,
            name: r.name,
            lastTs: r.lastTs,
            lastRead: r.lastRead,
            unread: r.unread,
            encrypted: r.encrypted,
            network: r.network,
            dmIdentifiers: r.dmIdentifiers,
            isDirect: r.isDirect,
            markedUnread: r.markedUnread,
            invite: r.invite,
            isSpace: r.isSpace,
            isChannel: r.isChannel,
            server: r.server,
            isBridgeBot: r.isBridgeBot,
            favourite: r.favourite,
            pinOrder: r.pinOrder,
            lowPriority: r.lowPriority,
            muted: r.muted,
            archived: r.archived,
            localBridge: r.localBridge,
            avatar: r.avatar,
            faces: r.faces,
            reactions: r.reactions,
            previewSettled: e.value,
          ),
          null => r,
        },
    ],
  );
}
