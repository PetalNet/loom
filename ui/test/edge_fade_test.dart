import "dart:typed_data";
import "dart:ui" as ui;

import "package:checks/checks.dart";
import "package:flutter/gestures.dart";
import "package:flutter/rendering.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/components/scroll_edge_fade.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/bar_glass.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/code_view.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/network_chips.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/inbox_page.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

void main() {
  Future<void> show(WidgetTester t, MockLoom session, Widget home) async {
    t.view
      ..physicalSize = const Size(440, 500)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: MaterialApp(home: home),
      ),
    );
    await t.pumpAndSettle();
  }

  final Finder top = find.byType(HeaderShadow);
  final Finder bottom = find.descendant(
    of: find.byType(ScrollEdgeFade),
    matching: find.byWidgetPredicate((w) {
      if (w is! DecoratedBox || w.decoration is! BoxDecoration) return false;
      final Gradient? gradient = (w.decoration as BoxDecoration).gradient;
      return gradient is LinearGradient &&
          gradient.begin == Alignment.bottomCenter &&
          gradient.colors.first.a > 0 &&
          gradient.colors.last.a == 0;
    }),
  );

  testWidgets("the sidebar's list is in its header's shadow", (t) async {
    final session = MockLoom();
    await show(t, session, const Inbox());
    final Rect viewport = t.getRect(find.byType(CustomScrollView));
    check(t.getRect(top).top).equals(viewport.top);
    await t.tap(find.byTooltip("Search"));
    await t.pumpAndSettle();
    check(top).findsNothing();
  });

  testWidgets(
    "history is in the header's shadow, and fades above the composer",
    (t) async {
      final session = MockLoom();
      final Contact person = session.book.contacts.firstWhere(
        (p) => p.id == "ines",
      );
      await show(
        t,
        session,
        Conversation(person: person, initialRoom: person.routes.first.roomId),
      );
      final Finder list = find.byWidgetPredicate(
        (w) => w is CustomScrollView && w.reverse,
      );
      check(t.getRect(top).top).equals(t.getRect(list).top);

      // History runs on under the composer (Eli 12-05, #155), and the fade is
      // there at rest, not only once scrolled up: nothing pops in.
      final Rect composer = t.getRect(find.byType(TextField));
      check(t.getRect(list).bottom).isGreaterThan(composer.bottom);
      final Rect rest = t.getRect(bottom);
      check(rest.bottom).isGreaterThan(t.getRect(list).bottom);
      // At rest the newest message sits clear of the fade.
      final double newest = find
          .descendant(of: list, matching: find.byType(RichText))
          .evaluate()
          .map((e) => t.getRect(find.byWidget(e.widget)).bottom)
          .where((y) => y < composer.top)
          .reduce((a, b) => a > b ? a : b);
      check(newest).isLessOrEqual(rest.top);
      // An eased ramp, not a linear two-stop fade that ends in a hard edge.
      final fade =
          (t.widget<DecoratedBox>(bottom).decoration as BoxDecoration).gradient!
              as LinearGradient;
      check(fade.colors.length).isGreaterThan(2);
      check(fade.colors.last.a).equals(0);

      final ScrollController scroll = t
          .widget<CustomScrollView>(list)
          .controller!;
      check(scroll.position.maxScrollExtent).isGreaterThan(260);
      scroll.jumpTo(260);
      await t.pumpAndSettle();
      check(t.getRect(bottom)).equals(rest);
      check(top).findsOne();

      scroll.jumpTo(0);
      await t.pumpAndSettle();
      check(top).findsOne();
      check(t.getRect(bottom)).equals(rest);
    },
  );

  testWidgets("the chat header is lighter only while messages are under it", (
    t,
  ) async {
    final session = MockLoom();
    Future<(Color, Color)> header(String id) async {
      final Contact person = session.book.contacts.firstWhere(
        (p) => p.id == id,
      );
      await show(
        t,
        session,
        Conversation(
          key: ValueKey(id),
          person: person,
          initialRoom: person.routes.first.roomId,
        ),
      );
      final BuildContext c = t.element(find.byType(AppBar));
      return (
        Theme.of(c).scaffoldBackgroundColor,
        Theme.of(c).colorScheme.surfaceContainer,
      );
    }

    // The header, and what is between it and the messages.
    void isAll(Color color) {
      final List<Finder> parts = [
        find
            .descendant(
              of: find.byType(AppBar),
              matching: find.byType(Material),
            )
            .first,
        find
            .ancestor(
              of: find.byType(SaveSenderSuggestion),
              matching: find.byType(Material),
            )
            .first,
      ];
      for (final part in parts) {
        check(t.widget<Material>(part).color).equals(color);
        check(t.getSize(part).width).equals(440);
      }
      check(t.getRect(parts[1]).top).equals(t.getRect(parts[0]).bottom);
    }

    final (Color flat, Color lit) = await header("ines");
    check(lit).not((c) => c.equals(flat));
    isAll(lit);
    final ScrollController scroll = t
        .widget<CustomScrollView>(
          find.byWidgetPredicate((w) => w is CustomScrollView && w.reverse),
        )
        .controller!;
    // Up to the start of the history, where nothing is under it.
    for (var i = 0; i < 20 && scroll.position.extentAfter > 0; i++) {
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await t.pumpAndSettle();
    }
    isAll(flat);
    // The oldest message rests below the networks that float over it.
    scroll.jumpTo(scroll.position.maxScrollExtent - NetworkChips.room - 16);
    await t.pumpAndSettle();
    isAll(Color.lerp(flat, lit, .5)!);

    // One message, well below the header.
    await header("iris");
    isAll(flat);
  });

  testWidgets("moving history changes pixels inside the glass", (t) async {
    final session = MockLoom();
    final Contact person = session.book.contacts.firstWhere(
      (p) => p.id == "milo",
    );
    final String room = person.routes.single.roomId;
    for (var i = 0; i < 15; i++) {
      session.receive(
        room,
        "This is a long message behind the glass $i",
        DateTime.utc(2030).add(Duration(minutes: i)),
      );
    }
    final GlobalKey boundary = GlobalKey();
    await show(
      t,
      session,
      RepaintBoundary(
        key: boundary,
        child: Conversation(person: person, initialRoom: room),
      ),
    );
    final Rect bar = t.getRect(find.byType(BarGlass));
    final ScrollController scroll = t
        .widget<CustomScrollView>(
          find.byWidgetPredicate((w) => w is CustomScrollView && w.reverse),
        )
        .controller!;
    Future<List<int>> strip() async => (await t.runAsync(() async {
      final ui.Image image =
          await (boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary)
              .toImage();
      final ByteData data = (await image.toByteData())!;
      final List<int> pixels = [
        for (var x = bar.left.ceil() + 40; x < bar.right - 40; x++)
          data.getUint32(4 * ((bar.top.ceil() + 14) * image.width + x)),
      ];
      image.dispose();
      return pixels;
    }))!;
    final List<int> before = await strip();
    scroll.jumpTo(44);
    await t.pumpAndSettle();
    check(scroll.offset).equals(44);
    final List<int> after = await strip();
    check(
      [
        for (var i = 0; i < before.length; i++)
          if (before[i] != after[i]) i,
      ].length,
    ).isGreaterThan(20);
  });

  // #392: the fade starts where messages meet the message bar and ends
  // partway down it; it used to finish at the bar's edge and leave a line.
  for (final id in ["milo", "ines"]) {
    testWidgets("history fades through the message bar ($id)", (t) async {
      final session = MockLoom();
      final Contact person = session.book.contacts.firstWhere(
        (p) => p.id == id,
      );
      await show(
        t,
        session,
        Conversation(person: person, initialRoom: person.routes.first.roomId),
      );
      final Finder list = find.byWidgetPredicate(
        (w) => w is CustomScrollView && w.reverse,
      );
      final Rect bar = t.getRect(
        find
            .ancestor(
              of: find.byType(BarGlass),
              matching: find.byType(Container),
            )
            .first,
      );
      check(bar.height).equals(48);
      final Rect ramp = t.getRect(bottom);
      final fade =
          (t.widget<DecoratedBox>(bottom).decoration as BoxDecoration).gradient!
              as LinearGradient;
      check(fade.colors.last.a).equals(0);
      final double gone = ramp.bottom - fade.stops!.first * ramp.height;
      if (person.routes.length == 1) {
        // With the bar on top the ramp starts at the bar's own edge, so
        // nothing is faded above the controls, and history is gone a fixed
        // way into the bar, before its bottom edge.
        check(ramp.top).equals(bar.top);
        check(gone).isCloseTo(bar.top + barFadeDepth, .01);
        check(gone).isLessThan(bar.bottom);
      } else {
        // A send label sits above the bar and has no fill of its own:
        // history is gone before the label's text, not showing behind it
        // on its way to the bar.
        final Rect label = t.getRect(
          find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == "SendLabel",
          ),
        );
        check(label.bottom).isLessOrEqual(bar.top);
        check(ramp.top).isLessThan(label.top);
        check(gone).isCloseTo(label.top + 12, .01);
        final Rect text = t.getRect(
          find
              .descendant(
                of: find.byWidgetPredicate(
                  (w) => w.runtimeType.toString() == "SendLabel",
                ),
                matching: find.byType(RichText),
              )
              .first,
        );
        check(gone).isLessOrEqual(text.top + 6);
      }
      check(ramp.bottom).isGreaterThan(t.getRect(list).bottom);

      // The bar is glass over that stretch: blurred, thinned at the top
      // edge but never transparent, and solid where the ramp ends.
      check(
        find.descendant(
          of: find.byType(BarGlass),
          matching: find.byType(BackdropFilter),
        ),
      ).findsOne();
      final List<Color> glass = barGlassColors(const Color(0xFF202020));
      check(glass.first.a).isGreaterThan(.5);
      check(glass.first.a).isLessThan(1);
      check(glass.last.a).equals(1);
      for (var i = 1; i < glass.length; i++) {
        check(glass[i].a).isGreaterOrEqual(glass[i - 1].a);
      }

      // A drag that starts on the faded stretch belongs to the bar, not to
      // the history showing through it.
      final ScrollController scroll = t
          .widget<CustomScrollView>(list)
          .controller!;
      if (id == "ines") scroll.jumpTo(120);
      await t.pumpAndSettle();
      final double before = scroll.offset;
      await t.dragFrom(bar.topCenter + const Offset(0, 6), const Offset(0, 60));
      await t.pumpAndSettle();
      check(scroll.offset).equals(before);
      if (id == "ines") check(before).equals(120);
    });
  }

  // A list's edge rarely lands on a whole device pixel. The list's clip fills
  // the pixel it lands in, so a shadow or fade that only partly covers it leaves a line
  // that comes and goes as messages scroll under it.
  for (final bottom in [false, true]) {
    testWidgets("no line shows at a fractional ${bottom ? "bottom" : "top"} "
        "edge", (t) async {
      const edge = 40.3;
      final GlobalKey boundary = GlobalKey();
      await t.pumpWidget(
        MaterialApp(
          theme: ThemeData(scaffoldBackgroundColor: Colors.black),
          home: RepaintBoundary(
            key: boundary,
            child: ColoredBox(
              color: Colors.black,
              child: Padding(
                padding: EdgeInsets.only(
                  top: bottom ? 0 : edge,
                  bottom: bottom ? edge : 0,
                ),
                child: Stack(
                  children: [
                    ListView(
                      children: const [
                        ColoredBox(
                          color: Colors.white,
                          child: SizedBox(height: 2000),
                        ),
                      ],
                    ),
                    if (bottom)
                      const ScrollEdgeFade(extent: 20)
                    else
                      HeaderShadow(behind: ValueNotifier(1)),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      final (ByteData pixels, int width, int height) = (await t.runAsync(
        () async {
          final ui.Image image =
              await (boundary.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary)
                  .toImage();
          final ByteData data = (await image.toByteData())!;
          final (ByteData, int, int) result = (data, image.width, image.height);
          image.dispose();
          return result;
        },
      ))!;
      // From well outside the edge inward, the content only ever brightens,
      // and it is still there where it slides under the edge.
      final List<int> rows = [
        for (var i = 36; i < 62; i++)
          pixels.getUint8(
            ((bottom ? height - 1 - i : i) * width + width ~/ 2) * 4,
          ),
      ];
      check(rows.first).equals(0);
      check(because: "$rows", rows[41 - 36]).isGreaterThan(60);
      check(rows.last).equals(255);
      for (var i = 1; i < rows.length; i++) {
        check(because: "$rows", rows[i]).isGreaterOrEqual(rows[i - 1]);
      }
    });
  }

  testWidgets("high contrast makes the message bar solid", (t) async {
    await t.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(highContrast: true),
          child: BarGlass(child: SizedBox(height: 48)),
        ),
      ),
    );
    check(find.byType(BackdropFilter)).findsNothing();
    check(
      find.descendant(
        of: find.byType(BarGlass),
        matching: find.byType(ColoredBox),
      ),
    ).findsOne();
  });

  testWidgets("the scrollbar paints over the edges and stops at the composer", (
    t,
  ) async {
    // One scrollbar per list, with the header's shadow inside it.
    Finder barOver(Finder list) {
      final Finder bar = find.ancestor(
        of: list,
        matching: find.byType(Scrollbar),
      );
      check(bar).findsOne();
      check(find.descendant(of: bar, matching: top)).findsOne();
      return bar;
    }

    final session = MockLoom();
    await show(t, session, const Inbox());
    barOver(find.byType(CustomScrollView));

    final Contact person = session.book.contacts.firstWhere(
      (p) => p.id == "ines",
    );
    await show(
      t,
      session,
      Conversation(person: person, initialRoom: person.routes.first.roomId),
    );
    final Finder list = find.byWidgetPredicate(
      (w) => w is CustomScrollView && w.reverse,
    );
    final Finder bar = barOver(list);
    check(find.descendant(of: bar, matching: bottom)).findsOne();
    check(t.getRect(bar).bottom).isLessThan(t.getRect(list).bottom);

    // At rest the thumb sits at the bottom of its track. Dragging it from
    // there, above the controls, scrolls the history.
    final ScrollController scroll = t
        .widget<CustomScrollView>(list)
        .controller!;
    final TestGesture mouse = await t.startGesture(
      t.getRect(bar).bottomRight - const Offset(5, 8),
      kind: PointerDeviceKind.mouse,
    );
    await t.pump(const Duration(milliseconds: 100));
    await mouse.moveBy(const Offset(0, -30));
    await mouse.moveBy(const Offset(0, -30));
    await t.pump();
    check(scroll.offset).isGreaterThan(60);
    await mouse.up();
    await t.pumpAndSettle();
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
}
