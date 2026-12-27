import "dart:io";
import "dart:ui" show PointerDeviceKind;

import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_svg/flutter_svg.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/theme.dart";
import "package:loom_ui_shell/src/components/avatar.dart";
import "package:loom_ui_shell/src/components/network_mark.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

Widget _app(Widget child, {bool night = false, bool still = false}) =>
    MaterialApp(
      theme: theme(night: night),
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: still),
        child: Center(child: child),
      ),
    );

double _scale(WidgetTester t, Finder of) {
  final RenderBox box = t.renderObject<RenderBox>(of);
  return box.getTransformTo(null).getMaxScaleOnAxis();
}

void main() {
  Future<String?> badge(WidgetTester t, {required bool night}) async {
    await t.pumpWidget(_app(const Mark(Network.matrix), night: night));
    // MaterialApp animates between themes.
    await t.pumpAndSettle();
    final BytesLoader loader = t
        .widget<SvgPicture>(find.byType(SvgPicture))
        .bytesLoader;
    return (loader as SvgAssetLoader).assetName;
  }

  testWidgets("the Matrix badge follows the theme", (t) async {
    check(await badge(t, night: false)).equals("assets/badges/matrix.svg");
    check(await badge(t, night: true)).equals("assets/badges/matrix-dark.svg");
  });

  // #396: the tile has to stand out from the page it is on, and the glyph
  // from the tile.
  testWidgets("the dark Matrix badge shows on a dark page", (t) async {
    final ColorScheme dark = theme(night: true).colorScheme;
    double contrast(Color a, Color b) {
      final [double low, double high] = [
        a.computeLuminance(),
        b.computeLuminance(),
      ]..sort();
      return (high + .05) / (low + .05);
    }

    bool shows(Color tile) =>
        contrast(tile, dark.surface) >= 2 &&
        contrast(tile, dark.surfaceContainerHighest) >= 2 &&
        contrast(tile, const Color(0xffffffff)) >= 4.5;

    final String art = await rootBundle.loadString(
      "assets/badges/${Network.matrix.darkBadge}",
    );
    check(art).contains('fill="#fff"');
    final String tile = RegExp(
      '<rect width="24" height="24" fill="#([0-9a-f]{6})"',
    ).firstMatch(art)![1]!;
    check(
      because: tile,
      shows(Color(0xff000000 | int.parse(tile, radix: 16))),
    ).isTrue();
    // The tile it had, 1.15:1 on the page.
    check(shows(const Color(0xff202124))).isFalse();
  });

  // #99: one rounded square for every network, whatever its art file is.
  testWidgets("every network's mark is the same rounded square", (t) async {
    await t.pumpWidget(
      _app(Wrap(children: [for (final n in Network.values) Mark(n, size: 40)])),
    );
    final List<ClipRRect> clips = t
        .widgetList<ClipRRect>(find.byType(ClipRRect))
        .toList();
    check(clips).length.equals(Network.values.length);
    for (final clip in clips) {
      check(clip.borderRadius).equals(BorderRadius.circular(markRadius(40)));
    }
    for (final Element m in find.byType(Mark).evaluate()) {
      check(m.size).equals(const Size.square(40));
    }
  });

  testWidgets("every mark's art is bundled, dark variants too", (t) async {
    for (final Network n in Network.values) {
      for (final String file in {n.badge, ?n.darkBadge}) {
        final ByteData art = await rootBundle.load("assets/badges/$file");
        check(because: "${n.label}: $file", art.lengthInBytes).isGreaterThan(0);
      }
    }
  });

  // flutter_svg draws no picture inside a pattern, and art from elsewhere
  // must bring nothing but shapes.
  test("every mark is plain shapes and has its source recorded", () {
    final String sources = File("assets/SOURCES.md").readAsStringSync();
    final List<File> art = [
      ...Directory("assets/badges").listSync().whereType<File>(),
      ...Directory("assets/bridges").listSync().whereType<File>(),
      File("assets/element.svg"),
    ];
    final Set<String> used = {
      for (final Network n in Network.values) ...[n.badge, ?n.darkBadge],
      for (final MatrixApp a in MatrixApp.values) a.asset.split("/").last,
    };
    for (final file in art) {
      final String name = file.uri.pathSegments.last;
      check(because: name, sources).contains("| `$name` |");
      if (file.path.contains("badges/")) {
        check(because: "$name is used", used).contains(name);
      }
      if (!name.endsWith(".svg")) continue;
      check(because: name, file.readAsStringSync().toLowerCase()).not(
        (svg) => svg.contains(
          RegExp(r"<image|<script|<pattern|<foreignobject|href\s*=|\son\w+="),
        ),
      );
    }
  });

  testWidgets("art that is only a glyph sits on the network's own square", (
    t,
  ) async {
    await t.pumpWidget(_app(const Mark(Network.bluesky, size: 40)));
    final ColoredBox tile = t.widget<ColoredBox>(
      find.descendant(of: find.byType(Mark), matching: find.byType(ColoredBox)),
    );
    check(tile.color).equals(const Color(0xffffffff));
    // The glyph keeps clear of the rounded corners.
    check(t.getSize(find.byType(SvgPicture)).width).isLessThan(40);
    check(
      t.getSize(
        find.descendant(
          of: find.byType(Mark),
          matching: find.byType(ColoredBox),
        ),
      ),
    ).equals(const Size.square(40));

    // Art that brings its own square fills the mark.
    await t.pumpWidget(_app(const Mark(Network.signal, size: 40)));
    await t.pumpAndSettle();
    check(t.getSize(find.byType(SvgPicture))).equals(const Size.square(40));
  });

  testWidgets("a dark mark keeps an edge on a dark page", (t) async {
    Future<Color> edge({required bool night}) async {
      await t.pumpWidget(_app(const Mark(Network.twitter), night: night));
      await t.pumpAndSettle();
      final DecoratedBox box = t.widget<DecoratedBox>(
        find.descendant(
          of: find.byType(Mark),
          matching: find.byType(DecoratedBox),
        ),
      );
      check(box.position).equals(DecorationPosition.foreground);
      return (box.decoration as BoxDecoration).border!.top.color;
    }

    final Color night = await edge(night: true);
    final Color day = await edge(night: false);
    // Light on dark and dark on light, both faint.
    check(night.computeLuminance()).isGreaterThan(.9);
    check(day.computeLuminance()).isLessThan(.1);
    check(night.a).isLessThan(.25);
    check(day.a).isLessThan(.25);
  });

  testWidgets("a change of art cross-fades in place", (t) async {
    await t.pumpWidget(_app(const Mark(Network.signal)));
    await t.pumpWidget(_app(const Mark(Network.telegram)));
    await t.pump(const Duration(milliseconds: 60));
    // Both are there mid-way, in the same square.
    final Finder both = find.byType(SvgPicture);
    check(both.evaluate()).length.equals(2);
    check(t.getRect(both.first)).equals(t.getRect(both.last));
    check(t.getSize(find.byType(Mark))).equals(const Size.square(20));
    await t.pumpAndSettle();
    check(find.byType(SvgPicture).evaluate()).length.equals(1);

    // Reduced motion: swapped at once.
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(_app(const Mark(Network.telegram), still: true));
    await t.pumpWidget(_app(const Mark(Network.signal), still: true));
    await t.pump();
    await t.pump();
    check(t.hasRunningAnimations).isFalse();
    check(find.byType(SvgPicture).evaluate()).length.equals(1);
  });

  testWidgets("a mark lifts under the pointer and settles back", (t) async {
    await t.pumpWidget(_app(const Mark(Network.signal, size: 40)));
    final Finder art = find.byType(SvgPicture);
    check(_scale(t, art)).equals(1);

    final TestGesture mouse = await t.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(t.getCenter(find.byType(Mark)));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    // On its way: neither still nor already there.
    check(_scale(t, art))
      ..isGreaterThan(1)
      ..isLessThan(1.1);
    await t.pumpAndSettle();
    check(_scale(t, art)).isCloseTo(1.1, .001);
    // Its box, and so everything around it, stays where it was.
    check(t.getSize(find.byType(Mark))).equals(const Size.square(40));

    await mouse.moveTo(Offset.zero);
    await t.pumpAndSettle();
    check(_scale(t, art)).equals(1);
  });

  testWidgets("a mark bumps once when its chat's unread count rises", (
    t,
  ) async {
    Widget row(int unread, {bool still = false}) => _app(
      MarkBump(count: unread, child: const Mark(Network.signal, size: 40)),
      still: still,
    );
    final Finder art = find.byType(SvgPicture);
    await t.pumpWidget(row(0));
    check(_scale(t, art)).equals(1);

    await t.pumpWidget(row(1));
    await t.pump(const Duration(milliseconds: 100));
    check(_scale(t, art)).isGreaterThan(1.05);
    await t.pumpAndSettle();
    check(_scale(t, art)).equals(1);

    // Reading the chat moves nothing.
    await t.pumpWidget(row(0));
    await t.pump(const Duration(milliseconds: 100));
    check(_scale(t, art)).equals(1);
    check(t.hasRunningAnimations).isFalse();

    // Nor does a new message under reduced motion.
    await t.pumpWidget(row(0, still: true));
    await t.pumpWidget(row(3, still: true));
    await t.pump(const Duration(milliseconds: 100));
    check(_scale(t, art)).equals(1);
    check(t.hasRunningAnimations).isFalse();
  });

  testWidgets("a mark a chat gains grows in beside the ones it had", (t) async {
    Contact chat(List<Network> nets) => Contact(
      id: "tide",
      name: "Tide Pool",
      kind: Kind.chats,
      routes: [
        for (final n in nets)
          Endpoint(roomId: "!${n.name}:x", network: n, handle: ""),
      ],
    );
    Widget row(List<Network> nets, {bool still = false}) =>
        ProviderScope(child: _app(Avatar(chat(nets), size: 40), still: still));
    Finder mark(Network n) =>
        find.byWidgetPredicate((w) => w is Mark && w.net == n);

    // How wide the mark is drawn: 14 at rest.
    double drawn(Network n) => t.getRect(mark(n)).width;

    // A row that is built with its marks shows them at once.
    await t.pumpWidget(row([Network.signal]));
    check(t.hasRunningAnimations).isFalse();
    check(drawn(Network.signal)).equals(14);
    final Offset rest = t.getTopLeft(mark(Network.signal));

    // The chat gains a network: the new mark takes the corner and the one
    // it had slides over, both under way in the same frame.
    await t.pumpWidget(row([Network.whatsapp, Network.signal]));
    await t.pump(const Duration(milliseconds: 50));
    check(drawn(Network.whatsapp))
      ..isGreaterThan(0)
      ..isLessThan(14);
    check(drawn(Network.signal)).equals(14);
    final double moving = t.getTopLeft(mark(Network.signal)).dx;
    await t.pumpAndSettle();
    check(drawn(Network.whatsapp)).equals(14);
    check(t.getTopLeft(mark(Network.whatsapp))).equals(rest);
    final double moved = t.getTopLeft(mark(Network.signal)).dx;
    check(moved).isLessThan(rest.dx);
    check(moving)
      ..isLessThan(rest.dx)
      ..isGreaterThan(moved);

    // A chat with no mark yet: its first grows in too.
    await t.pumpWidget(row([]));
    await t.pumpWidget(row([Network.signal]));
    await t.pump(const Duration(milliseconds: 50));
    check(drawn(Network.signal)).isLessThan(14);
    await t.pumpAndSettle();

    // Under reduced motion every mark is simply in its place.
    await t.pumpWidget(row([Network.signal], still: true));
    await t.pumpWidget(row([Network.whatsapp, Network.signal], still: true));
    await t.pump();
    check(drawn(Network.whatsapp)).equals(14);
    check(t.getTopLeft(mark(Network.signal)).dx).equals(moved);
    check(t.hasRunningAnimations).isFalse();
  });

  // #396: no hard ring.
  testWidgets("a mark on a photo casts a shadow on it, light or dark", (
    t,
  ) async {
    for (final night in [true, false]) {
      await t.pumpWidget(
        _app(
          const MarkWrap(
            size: 14,
            ring: 1.5,
            child: Mark(Network.matrix, size: 14),
          ),
          night: night,
        ),
      );
      check(t.getSize(find.byType(MarkWrap))).equals(const Size.square(17));
      final DecoratedBox wrap = t.widget<DecoratedBox>(
        find.descendant(
          of: find.byType(MarkWrap),
          matching: find.byWidgetPredicate(
            (w) =>
                w is DecoratedBox &&
                w.position == DecorationPosition.background,
          ),
        ),
      );
      final decoration = wrap.decoration as BoxDecoration;
      // No fill and no border: only a dark shadow, never the page's colour.
      check(decoration.color).isNull();
      check(decoration.border).isNull();
      for (final BoxShadow shadow in decoration.boxShadow!) {
        check(shadow.color.withValues(alpha: 1)).equals(Colors.black);
        check(shadow.blurRadius).isGreaterThan(0);
      }
    }
  });
}
