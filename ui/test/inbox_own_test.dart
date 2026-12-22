import "package:checks/checks.dart";
import "package:flutter/gestures.dart" show PointerDeviceKind;
import "package:flutter/rendering.dart" show RenderParagraph;
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart";
import "package:loom_ui_shell/src/features/people/domain/people_book.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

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
    final rows = PeopleBook([], {}, {}, fromRooms: true).inbox("@me:x", [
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
    final lev = session.book.contacts.firstWhere((p) => p.id == "lev");
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: const LoomApp(),
      ),
    );
    await t.pumpAndSettle();
    Finder row(String text) => find.text(text, findRichText: true);
    // The row merges its semantics, so look for the tick itself.
    final sent = find.byWidgetPredicate(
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
    Finder pinned(String name) =>
        find.descendant(of: find.byType(SliverGrid), matching: find.text(name));
    check(pinned("Theo")).findsOne();
    check(pinned("Darkroom")).findsNothing();
    await t.tap(find.byTooltip("Channels"));
    await t.pumpAndSettle();
    check(pinned("Theo")).findsNothing();
    check(pinned("Darkroom")).findsOne();
  });

  testWidgets("a mouse gets a row's actions and menu on hover", (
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
    final row = t.getCenter(find.text("Remy Diaz"));
    check(find.byTooltip("More")).findsNothing();
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(row);
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("More"));
    await t.pumpAndSettle();
    check(find.text("Mute")).findsOne();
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
      final label = find.descendant(
        of: find.byTooltip("Channels"),
        matching: find.text("Channels"),
      );
      if (label.evaluate().isEmpty) continue;
      final text = t.renderObject<RenderParagraph>(label);
      check(text.didExceedMaxLines, because: "at $width").isFalse();
      check(text.size.width, because: "at $width").isGreaterOrEqual(
        text.getMaxIntrinsicWidth(double.infinity),
      );
      shown.add(width);
      await t.pumpWidget(const SizedBox());
    }
    check(shown).contains(420);
  });

  testWidgets("channels sit under their server, else their network", (t) async {
    t.view.physicalSize = const Size(420, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final session = MockLoom();
    // Pinned channels lead the tab in its pin grid instead.
    for (final p in session.book.contacts) {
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
    await t.tap(find.byTooltip("Channels"));
    await t.pumpAndSettle();
    double y(String text) => t.getTopLeft(find.text(text).first).dy;
    // Recency alone puts Screenings (Google Chat) between the two Matrix
    // rooms and Edit suite above the Google Chat ones.
    final order = [
      "Field Notes",
      "Studio radio",
      "Darkroom",
      "Gear swap",
      "Matrix",
      "Weekend walks",
      "Listening room",
      "Google Chat",
      "Screenings",
      "Cutting Room",
      "Edit suite",
    ];
    for (final (a, b) in [
      for (var i = 1; i < order.length; i++) (order[i - 1], order[i]),
    ]) {
      check(y(a), because: "$a above $b").isLessThan(y(b));
    }
    check(find.text("Field Notes")).findsOne();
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
    final skeleton = find.byWidgetPredicate(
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
          final e? => RoomSummary(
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
