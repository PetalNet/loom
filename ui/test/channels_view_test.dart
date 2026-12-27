import "dart:ui" show PointerDeviceKind;

import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart";
import "package:loom_ui_shell/src/app/shell.dart" show Shell;
import "package:loom_ui_shell/src/components/avatar.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/inbox_page.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart"
    show Network;
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

/// The Channels tab of the offline preview (#436). Its fixtures: Field Notes
/// has Studio radio and Darkroom (both unread; Darkroom is pinned) and Gear
/// swap; Cutting Room has Edit suite; the rest have no server.
void main() {
  Future<void> channels(
    WidgetTester t,
    MockLoom session, {
    Size size = const Size(420, 2400),
  }) async {
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: const LoomApp(),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("Channels"));
    await t.pumpAndSettle();
  }

  /// Sends the chat called [name] to Channels by its hold menu, and comes
  /// back to the Channels tab.
  Future<void> send(WidgetTester t, String name) async {
    await t.tap(find.byTooltip("Chats"));
    await t.pumpAndSettle();
    final Finder chat = find.text(name).first;
    await t.ensureVisible(chat);
    await t.pumpAndSettle();
    await t.longPress(chat);
    await t.pumpAndSettle();
    await t.tap(find.text("More"));
    await t.pumpAndSettle();
    await t.tap(find.text("Move to Channels"));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("Channels"));
    await t.pumpAndSettle();
  }

  String room(MockLoom session, String id) =>
      session.book.contacts.firstWhere((p) => p.id == id).routes.first.roomId;
  Finder key(String name) => find.byKey(ValueKey(name));
  final Finder dimmed = find.byWidgetPredicate(
    (w) => w is Opacity && w.opacity == .56,
  );

  testWidgets("a mouse over the pins gets an arrow to the ones past the edge", (
    t,
  ) async {
    // The sidebar is narrower than its pins.
    await channels(t, MockLoom(), size: const Size(1000, 2400));
    final Finder strip = key("channel pins");
    final Finder last = find.descendant(
      of: strip,
      matching: find.text("Weekend walks"),
    );
    final double edge = t.getRect(strip).right;
    check(t.getRect(last).right).isGreaterThan(edge);
    final Finder arrow = find.descendant(
      of: strip,
      matching: find.byIcon(Symbols.chevron_right_rounded),
    );
    check(arrow.hitTestable()).findsNothing();
    final TestGesture mouse = await t.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(t.getCenter(strip));
    await t.pumpAndSettle();
    await t.tap(arrow.hitTestable());
    await t.pumpAndSettle();
    check(t.getRect(last).right).isLessThan(edge);
    check(
      find
          .descendant(
            of: strip,
            matching: find.byIcon(Symbols.chevron_left_rounded),
          )
          .hitTestable(),
    ).findsOne();
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets("large text on a narrow phone overflows nothing", (t) async {
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    // The test font is about twice as wide as the app's, so 640 is about 320.
    await channels(t, MockLoom(), size: const Size(640, 2400));
    check(find.text("Servers & communities")).findsOne();
  });

  testWidgets("the server strip filters to one server and back", (t) async {
    // 360 dp wide: nothing may overflow.
    await channels(t, MockLoom(), size: const Size(360, 2400));
    for (final name in ["All", "Field Notes", "Cutting Room", "Communities"]) {
      check(find.byTooltip(name), because: name).findsOne();
    }
    check(find.text("Servers & communities")).findsOne();
    check(key("card edits")).findsOne();
    check(t.getSemantics(find.byTooltip("All")))
        .has((n) => n.label, "label")
        .equals("All");

    await t.tap(find.byTooltip("Field Notes"));
    await t.pumpAndSettle();
    check(find.byTooltip("Back to all channels")).findsOne();
    check(find.text("3 channels · Discord")).findsOne();
    check(find.text("Servers & communities")).findsNothing();
    check(find.text("Active now")).findsNothing();
    check(key("card gear")).findsOne();
    check(key("card edits")).findsNothing();
    check(key("card weekenders")).findsNothing();

    await t.tap(find.byTooltip("Communities"));
    await t.pumpAndSettle();
    check(find.text("5 channels")).findsOne();
    check(key("card weekenders")).findsOne();
    check(key("card gear")).findsNothing();

    await t.tap(find.byTooltip("Back to all channels"));
    await t.pumpAndSettle();
    check(find.text("Servers & communities")).findsOne();
    check(key("card edits")).findsOne();
    check(key("card gear")).findsOne();
  });

  testWidgets("a Matrix space's room is under its space with no move", (
    t,
  ) async {
    await channels(
      t,
      MockLoom(
        spaces: const {"!remy-chat:example.org": "Garden Club"},
        placed: const {"!remy-chat:example.org": Network.matrix},
      ),
    );
    check(
      find.descendant(
        of: key("server Garden Club"),
        matching: key("card remy"),
      ),
    ).findsOne();
    await t.tap(find.byTooltip("Garden Club"));
    await t.pumpAndSettle();
    check(find.textContaining("1 channel · ")).findsOne();
    check(find.text("Still in Chats")).findsNothing();
    await t.tap(find.byTooltip("Chats"));
    await t.pumpAndSettle();
    check(find.text("Remy Diaz")).findsNothing();
  });

  testWidgets("a bridged community's group joins it only once sent", (t) async {
    await channels(
      t,
      MockLoom(spaces: const {"!remy-chat:example.org": "Garden Club"}),
    );
    // Being in a community moves nothing: the group is still a chat, so All
    // does not list it. The community has a tile to browse it from (#248).
    check(key("server Garden Club")).findsNothing();
    check(key("card remy")).findsNothing();
    await t.tap(find.byTooltip("Garden Club"));
    await t.pumpAndSettle();
    check(find.textContaining("1 chat · ")).findsOne();
    check(find.text("Still in Chats")).findsOne();
    check(key("waiting remy")).findsOne();
    check(key("card remy")).findsNothing();

    // Sent by hand, it sits under its community, not in Communities.
    await send(t, "Remy Diaz");
    check(key("server Garden Club")).findsOne();
    await t.tap(find.byTooltip("Garden Club"));
    await t.pumpAndSettle();
    check(find.textContaining("1 channel · ")).findsOne();
    check(key("card remy")).findsOne();
    check(find.text("Still in Chats")).findsNothing();
    await t.tap(find.byTooltip("Communities"));
    await t.pumpAndSettle();
    check(key("card remy")).findsNothing();
  });

  testWidgets("a whole community goes to Channels in one press", (t) async {
    await channels(
      t,
      MockLoom(
        spaces: const {
          "!remy-chat:example.org": "Garden Club",
          "!nora-chat:example.org": "Garden Club",
        },
      ),
    );
    await t.tap(find.byTooltip("Garden Club"));
    await t.pumpAndSettle();
    check(find.textContaining("2 chats · ")).findsOne();
    check(key("waiting remy")).findsOne();
    check(key("waiting nora")).findsOne();

    await t.tap(find.text("Move all to Channels"));
    await t.pumpAndSettle();
    check(find.text("Still in Chats")).findsNothing();
    check(key("card remy")).findsOne();
    check(key("card nora")).findsOne();
    await t.tap(find.byTooltip("Chats"));
    await t.pumpAndSettle();
    check(find.text("Remy Diaz")).findsNothing();
    check(find.text("Nora James")).findsNothing();
  });

  testWidgets("a space and a server of one name stay two groups", (t) async {
    await channels(
      t,
      MockLoom(spaces: const {"!remy-chat:example.org": "Field Notes"}),
    );
    await send(t, "Remy Diaz");
    check(find.byTooltip("Field Notes")).findsExactly(2);
    final Finder discord = key("server discord/Field Notes");
    final Finder space = key("server chat/Field Notes");
    check(
      find.descendant(of: discord, matching: find.text("3 channels · Discord")),
    ).findsOne();
    check(
      find.descendant(of: space, matching: find.textContaining("1 channel · ")),
    ).findsOne();
    check(find.descendant(of: space, matching: key("card remy"))).findsOne();
    check(find.descendant(of: discord, matching: key("card remy")))
        .findsNothing();

    // Each tile filters to its own.
    await t.tap(find.byTooltip("Field Notes").last);
    await t.pumpAndSettle();
    final bool one = find.textContaining("1 channel · ").evaluate().isNotEmpty;
    check(key("card remy").evaluate().isNotEmpty).equals(one);
    check(key("card gear").evaluate().isNotEmpty).equals(!one);
  });

  testWidgets("a server card folds, and stays folded on this device", (
    t,
  ) async {
    final session = MockLoom();
    await channels(t, session);
    final ProviderContainer container = ProviderScope.containerOf(
      t.element(find.byType(Inbox)),
    );
    final Control prefs = container.read(controlProvider(session));
    final Finder header = find.descendant(
      of: key("server Cutting Room"),
      matching: find.text("Cutting Room"),
    );
    check(key("card edits")).findsOne();
    check(prefs.value("channels.fold/Cutting Room", false)).isFalse();

    await t.tap(header);
    await t.pumpAndSettle();
    check(key("card edits")).findsNothing();
    check(key("card gear"), because: "other cards stay open").findsOne();
    check(prefs.value("channels.fold/Cutting Room", false)).isTrue();

    // The Chats tab and back: the card is still folded.
    await t.tap(find.byTooltip("Chats"));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("Channels"));
    await t.pumpAndSettle();
    check(key("card edits")).findsNothing();

    await t.tap(header);
    await t.pumpAndSettle();
    check(key("card edits")).findsOne();
    check(prefs.value("channels.fold/Cutting Room", true)).isFalse();
  });

  testWidgets("a server with only muted channels starts folded and dimmed", (
    t,
  ) async {
    final session = MockLoom();
    await session.setMuted(roomId: room(session, "edits"), on: true);
    await channels(t, session);
    check(key("card edits")).findsNothing();
    check(find.descendant(of: key("server Cutting Room"), matching: dimmed))
        .findsOne();
    check(find.descendant(of: key("server Field Notes"), matching: dimmed))
        .findsNothing();
  });

  testWidgets("pinned channels are one line of chips, and stay listed", (
    t,
  ) async {
    final session = MockLoom();
    await session.setFavourite(roomId: room(session, "edits"), on: true);
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = const Size(420, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: const LoomApp(),
      ),
    );
    await t.pumpAndSettle();
    check(
      find.byType(SliverGrid),
      because: "Chats keeps its grid",
    ).findsAtLeast(1);
    await t.tap(find.byTooltip("Channels"));
    await t.pumpAndSettle();

    check(find.byType(SliverGrid)).findsNothing();
    final Finder strip = key("channel pins");
    check(strip).findsOne();
    check(find.descendant(of: strip, matching: find.text("Darkroom")))
        .findsOne();
    check(
      t.getTopLeft(key("pin darkroom")).dy,
      because: "one line",
    ).equals(t.getTopLeft(key("pin edits")).dy);
    check(t.getSize(strip).height).isLessThan(64);
    // Unlike a pinned chat, a pinned channel is still in its server's card.
    check(key("card darkroom")).findsOne();

    check(find.byType(Conversation)).findsNothing();
    await t.tap(key("pin darkroom"));
    await t.pumpAndSettle();
    check(find.byType(Conversation)).findsOne();
  });

  testWidgets("a chip's long-press opens the chat menu", (t) async {
    await channels(t, MockLoom());
    await t.longPress(key("pin darkroom"));
    await t.pumpAndSettle();
    check(find.text("Unpin")).findsOne();
    check(find.text("Mute")).findsOne();
  });

  testWidgets("Active now lists unread channels with their server", (t) async {
    final session = MockLoom();
    await channels(t, session);
    check(find.text("Active now")).findsOne();
    check(key("active studio")).findsOne();
    check(key("active darkroom")).findsOne();
    check(key("active gear")).findsNothing();
    check(
      find.descendant(
        of: key("active studio"),
        matching: find.textContaining("Field Notes · June: Putting this one"),
      ),
    ).findsOne();
    // The card names the server already, so its rows do not repeat it.
    check(
      find.descendant(
        of: key("card studio"),
        matching: find.textContaining("Field Notes · "),
      ),
    ).findsNothing();
    check(
      t.getTopLeft(key("active studio")).dy,
      because: "newest first",
    ).isLessThan(t.getTopLeft(key("active darkroom")).dy);
    check(t.getTopLeft(key("active darkroom")).dy)
        .isLessThan(t.getTopLeft(find.text("Servers & communities")).dy);

    // A muted channel does not ask for attention.
    await session.setMuted(roomId: room(session, "studio"), on: true);
    await t.pumpAndSettle();
    check(key("active studio")).findsNothing();
    check(key("active darkroom")).findsOne();
    check(key("card studio")).findsOne();

    await session.setMuted(roomId: room(session, "darkroom"), on: true);
    await t.pumpAndSettle();
    check(find.text("Active now")).findsNothing();
  });

  testWidgets("a server's muted channels wait under Muted", (t) async {
    final session = MockLoom();
    await channels(t, session);
    await t.tap(find.byTooltip("Field Notes"));
    await t.pumpAndSettle();
    check(find.text("Muted")).findsNothing();

    await session.setMuted(roomId: room(session, "gear"), on: true);
    await t.pumpAndSettle();
    check(find.text("Muted")).findsOne();
    final double muted = t.getTopLeft(find.text("Muted")).dy;
    check(t.getTopLeft(key("card darkroom")).dy).isLessThan(muted);
    check(t.getTopLeft(key("card gear")).dy).isGreaterThan(muted);
    check(find.ancestor(of: key("card gear"), matching: dimmed)).findsOne();
    check(find.ancestor(of: key("card darkroom"), matching: dimmed))
        .findsNothing();
  });

  testWidgets("the wide layout highlights the open channel", (t) async {
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final session = MockLoom();
    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(session),
        child: const MaterialApp(home: Shell()),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("Channels"));
    await t.pumpAndSettle();
    final Color hover = Theme.of(t.element(find.byType(Inbox))).hoverColor;
    // A row's fill sits still under its swipe, not on the sliding row.
    Color? fill(String name) => t
        .widget<ColoredBox>(
          find.descendant(
            of: key(name),
            matching: find.byKey(const ValueKey("row fill")),
          ),
        )
        .color;
    check(fill("card gear")).equals(Colors.transparent);

    await t.tap(key("card gear"));
    await t.pumpAndSettle();
    check(fill("card gear")).equals(hover);
    check(fill("card studio")).equals(Colors.transparent);

    // A pinned channel's chip is marked too.
    await t.tap(key("pin darkroom"));
    await t.pumpAndSettle();
    check(fill("card gear")).equals(Colors.transparent);
    check(fill("card darkroom")).equals(hover);
    check(t.getSemantics(key("pin darkroom")))
        .has(
          (n) => n.getSemanticsData().flagsCollection.isSelected.toBoolOrNull(),
          "selected",
        )
        .equals(true);
  });

  testWidgets("channels are squares and # tiles, chats stay round", (t) async {
    SharedPreferences.setMockInitialValues({});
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
    Finder avatar(String name) =>
        find.descendant(of: key(name), matching: find.byType(Avatar));
    Finder squared(String name, double radius) => find.descendant(
      of: avatar(name),
      matching: find.byWidgetPredicate(
        (w) =>
            w is ClipRRect && w.borderRadius == BorderRadius.circular(radius),
      ),
    );
    Finder round(String name) =>
        find.descendant(of: avatar(name), matching: find.byType(ClipOval));
    check(round("remy")).findsOne();
    check(squared("remy", 14)).findsNothing();

    await t.tap(find.byTooltip("Channels"));
    await t.pumpAndSettle();
    // A full row under Active now: the 14 dp square.
    check(squared("active studio", 14)).findsOne();
    check(round("active studio")).findsNothing();
    // In its server's card the channel leads with a # tile instead.
    check(avatar("card studio")).findsNothing();
    check(
      find.descendant(
        of: key("card studio"),
        matching: find.byIcon(Symbols.tag_rounded),
      ),
    ).findsOne();
    // A channel without a server keeps its own, smaller square.
    check(squared("card weekenders", 36 * .3)).findsOne();
    check(round("card weekenders")).findsNothing();
    check(
      find.descendant(
        of: key("card weekenders"),
        matching: find.byIcon(Symbols.tag_rounded),
      ),
    ).findsNothing();
    check(squared("pin darkroom", 24 * .3)).findsOne();
  });
}
