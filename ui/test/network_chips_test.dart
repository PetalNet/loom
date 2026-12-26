import "dart:typed_data";
import "dart:ui" as ui;

import "package:checks/checks.dart";
import "package:flutter/gestures.dart" show kLongPressTimeout;
import "package:flutter/rendering.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/theme.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/network_chips.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:material_ui/material_ui.dart";

const Endpoint _matrix = Endpoint(
  roomId: "!one:example.test",
  network: Network.matrix,
  handle: "@ada:example.test",
);
const Endpoint _signal = Endpoint(
  roomId: "!two:example.test",
  network: Network.signal,
  handle: "+15550100",
);
const Endpoint _discord = Endpoint(
  roomId: "!three:example.test",
  network: Network.discord,
  handle: "ada#0001",
);
const Endpoint _slack = Endpoint(
  roomId: "!four:example.test",
  network: Network.slack,
  handle: "ada",
);
const Endpoint _telegram = Endpoint(
  roomId: "!five:example.test",
  network: Network.telegram,
  handle: "ada_t",
);

void main() {
  late List<Endpoint> picked;
  const ValueKey<String> row = ValueKey("row");

  Future<void> pump(
    WidgetTester t, {
    List<Endpoint> routes = const [_matrix, _signal, _discord],
    double width = 600,
    bool still = false,
    List<Endpoint> typing = const [],
    bool icons = false,
  }) async {
    picked = [];
    Endpoint current = routes.first;
    await t.pumpWidget(
      ProviderScope(
        overrides: [deviceSettingsProvider.overrideWithValue(null)],
        child: MaterialApp(
          theme: theme(night: true),
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c).copyWith(disableAnimations: still),
            child: child!,
          ),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: StatefulBuilder(
                  builder: (c, setState) => NetworkChips(
                    key: row,
                    names: const {},
                    // A new list on every build, as the chat hands over.
                    routes: [...routes],
                    current: current,
                    typing: typing,
                    icons: icons,
                    unread: const {},
                    onPick: (r) {
                      picked.add(r);
                      setState(() => current = r);
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Finder chip(Endpoint r) => find.bySemanticsLabel(r.network.label);
  bool selected(WidgetTester t, Endpoint r) =>
      t.getSemantics(chip(r)).flagsCollection.isSelected.toBoolOrNull() ??
      false;
  Color fill(WidgetTester t, Endpoint r) => t
      .widget<Material>(
        find.descendant(of: chip(r), matching: find.byType(Material)).first,
      )
      .color!;

  // The clip's smoothed edge, and an edge partway through a pixel, both let a
  // chip under the peek show along the end of the row.
  for (final Endpoint hidden in [_matrix, _telegram]) {
    final left = hidden == _matrix;
    testWidgets("no chip shows through the ${left ? "left" : "right"} typing "
        "peek", (t) async {
      const ratio = 2.625;
      await pump(
        t,
        routes: const [_matrix, _signal, _discord, _slack, _telegram],
        width: 360,
        still: true,
        typing: [hidden],
      );
      final ScrollPosition scroll = t
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      final RenderRepaintBoundary boundary = t.renderObject(
        find
            .ancestor(
              of: find.byKey(row),
              matching: find.byType(RepaintBoundary),
            )
            .first,
      );
      // The four pixels at the end of the row, over its whole height.
      Future<List<int>> end() async => (await t.runAsync(() async {
        final ui.Image image = await boundary.toImage(pixelRatio: ratio);
        final ByteData data = (await image.toByteData())!;
        final int width = image.width;
        image.dispose();
        final int from = left ? (12 * ratio).floor() : (348 * ratio).ceil() - 4;
        return [
          for (var y = 0; y < (56 * ratio).floor(); y++)
            for (var x = from; x < from + 4; x++)
              data.getUint32((y * width + x) * 4),
        ];
      }))!;
      List<int>? first;
      for (var step = 0; step < 15; step++) {
        scroll.jumpTo(left ? scroll.maxScrollExtent - step * 8 : step * 8);
        await t.pumpAndSettle();
        check(find.text("•••")).findsOne();
        final List<int> pixels = await end();
        check(because: "step $step", pixels).deepEquals(first ??= pixels);
      }
    });
  }

  testWidgets("press, hold and slide follows the finger and switches on "
      "release", (t) async {
    final SemanticsHandle handle = t.ensureSemantics();
    await pump(t);
    final TestGesture g = await t.startGesture(t.getCenter(chip(_matrix)));
    await t.pump(kLongPressTimeout + const Duration(milliseconds: 50));

    await g.moveTo(t.getCenter(chip(_signal)));
    await t.pumpAndSettle();
    check(selected(t, _signal)).isTrue();
    check(selected(t, _matrix)).isFalse();
    check(picked).isEmpty();

    await g.moveTo(t.getCenter(chip(_discord)));
    await t.pumpAndSettle();
    check(selected(t, _discord)).isTrue();
    check(picked).isEmpty();

    await g.up();
    await t.pumpAndSettle();
    check(picked).deepEquals([_discord]);
    check(selected(t, _discord)).isTrue();
    handle.dispose();
  });

  testWidgets("marks alone are held and slid across too, and name themselves "
      "under a mouse", (t) async {
    await pump(t, icons: true);
    check(chip(_discord)).findsOne();
    final TestGesture g = await t.startGesture(t.getCenter(chip(_matrix)));
    await t.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    await g.moveTo(t.getCenter(chip(_signal)));
    await t.pumpAndSettle();
    check(selected(t, _signal)).isTrue();
    check(find.text(_matrix.network.label)).findsNothing();
    await g.moveTo(t.getCenter(chip(_discord)));
    await t.pumpAndSettle();
    check(selected(t, _discord)).isTrue();
    check(picked).isEmpty();
    await g.up();
    await t.pumpAndSettle();
    check(picked).deepEquals([_discord]);

    final TestGesture mouse = await t.createGesture(kind: .mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(t.getCenter(chip(_signal)));
    await t.pumpAndSettle();
    check(find.text(_signal.network.label)).findsOne();
  });

  testWidgets("sliding past the end of the row stays on the last chip", (
    t,
  ) async {
    await pump(t);
    final TestGesture g = await t.startGesture(t.getCenter(chip(_matrix)));
    await t.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    await g.moveTo(t.getTopRight(chip(_discord)) + const Offset(120, 10));
    await g.up();
    await t.pumpAndSettle();
    check(picked).deepEquals([_discord]);
  });

  testWidgets("letting go well off the row keeps the current network", (
    t,
  ) async {
    final SemanticsHandle handle = t.ensureSemantics();
    await pump(t);
    final TestGesture g = await t.startGesture(t.getCenter(chip(_matrix)));
    await t.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    await g.moveTo(t.getCenter(chip(_signal)));
    await t.pumpAndSettle();
    check(selected(t, _signal)).isTrue();

    await g.moveTo(t.getCenter(chip(_signal)) + const Offset(0, 200));
    await t.pumpAndSettle();
    check(selected(t, _matrix)).isTrue();
    await g.up();
    await t.pumpAndSettle();
    check(picked).isEmpty();
    check(selected(t, _matrix)).isTrue();
    handle.dispose();
  });

  testWidgets("a plain swipe scrolls the row and switches nothing", (t) async {
    await pump(
      t,
      routes: const [_matrix, _signal, _discord, _slack, _telegram],
      width: 260,
    );
    final double before = t.getTopLeft(chip(_matrix)).dx;
    await t.drag(chip(_matrix), const Offset(-120, 0));
    await t.pumpAndSettle();
    check(t.getTopLeft(chip(_matrix)).dx).isLessThan(before - 60);
    check(picked).isEmpty();
  });

  testWidgets("holding a cut-off chip brings it into view and no further", (
    t,
  ) async {
    await pump(
      t,
      routes: const [_matrix, _signal, _discord, _slack, _telegram],
      width: 260,
    );
    final Rect row = t.getRect(find.byType(NetworkChips));
    // The first chip whose right edge is past the row's.
    final Endpoint cut = const [
      _signal,
      _discord,
      _slack,
      _telegram,
    ].firstWhere((r) => t.getRect(chip(r)).right > row.right);
    final TestGesture g = await t.startGesture(
      Offset(row.right - 18, row.center.dy),
    );
    await t.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    // A finger is never quite still.
    await g.moveBy(const Offset(3, 0));
    await t.pumpAndSettle();
    check(t.getRect(chip(cut)).right).isCloseTo(row.right - 12, 1);
    await g.up();
    await t.pumpAndSettle();
    check(picked).deepEquals([cut]);
  });

  testWidgets("a finger held at an end keeps the row scrolling that way, and "
      "moving off the end stops it", (t) async {
    final SemanticsHandle handle = t.ensureSemantics();
    await pump(
      t,
      routes: const [_matrix, _signal, _discord, _slack, _telegram],
      width: 260,
    );
    final Rect row = t.getRect(find.byType(NetworkChips));
    final ScrollPosition scroll = t
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    scroll.jumpTo(scroll.maxScrollExtent);
    await t.pumpAndSettle();

    final TestGesture g = await t.startGesture(
      Offset(row.right - 60, row.center.dy),
    );
    await t.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    await g.moveTo(Offset(row.left + 30, row.center.dy));
    await t.pump();
    // The finger holds still from here; the row moves evenly.
    final List<double> at = [];
    for (var frame = 0; frame < 12; frame++) {
      await t.pump(const Duration(milliseconds: 16));
      at.add(scroll.pixels);
    }
    for (var i = 1; i < at.length; i++) {
      check(at[i - 1] - at[i]).isCloseTo(6.4, .5);
    }

    await g.moveTo(row.center);
    await t.pumpAndSettle();
    final double stopped = scroll.pixels;
    check(stopped).isGreaterThan(0);

    await g.moveTo(Offset(row.left + 30, row.center.dy));
    await t.pumpAndSettle();
    check(scroll.pixels).equals(0);
    check(selected(t, _matrix)).isTrue();

    // And all the way back, in the same hold.
    await g.moveTo(Offset(row.right - 30, row.center.dy));
    await t.pumpAndSettle();
    check(scroll.pixels).equals(scroll.maxScrollExtent);
    check(selected(t, _telegram)).isTrue();
    await g.up();
    await t.pumpAndSettle();
    check(picked).deepEquals([_telegram]);
    handle.dispose();
  });

  testWidgets("a tap still picks a chip, and the fill fades across", (t) async {
    await pump(t);
    final Color off = fill(t, _signal);
    final Color on = fill(t, _matrix);
    check(off).not((c) => c.equals(on));

    await t.tap(chip(_signal));
    await t.pump();
    check(picked).deepEquals([_signal]);
    // Part way through, both chips are between the two colours, together.
    await t.pump(const Duration(milliseconds: 40));
    check(fill(t, _signal)).not((c) => c.equals(off));
    check(fill(t, _signal)).not((c) => c.equals(on));
    check(fill(t, _matrix)).not((c) => c.equals(off));
    check(fill(t, _matrix)).not((c) => c.equals(on));
    await t.pumpAndSettle();
    check(fill(t, _signal)).equals(on);
    check(fill(t, _matrix)).equals(off);
  });

  testWidgets("a held chip stays sunk while the chat around it rebuilds", (
    t,
  ) async {
    await pump(t);
    double scale() => t
        .widget<AnimatedScale>(
          find.descendant(
            of: chip(_signal),
            matching: find.byType(AnimatedScale),
          ),
        )
        .scale;
    double drawn() => t
        .widget<ScaleTransition>(
          find.descendant(
            of: chip(_signal),
            matching: find.byType(ScaleTransition),
          ),
        )
        .scale
        .value;
    final TestGesture g = await t.startGesture(t.getCenter(chip(_signal)));
    await t.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    await t.pumpAndSettle();
    check(scale()).isLessThan(1);
    final double sunk = drawn();
    check(sunk).isLessThan(1);
    final State<StatefulWidget> before = t.state(
      find.byType(AnimatedScale).at(1),
    );

    // Something else in the chat changes (a message arrives).
    t.element(find.byKey(row)).markNeedsBuild();
    await t.pump();
    check(identical(t.state(find.byType(AnimatedScale).at(1)), before))
        .isTrue();
    check(drawn()).equals(sunk);

    await g.up();
    await t.pump();
    // It rises from where it was, not from full size.
    await t.pump(const Duration(milliseconds: 40));
    check(drawn()).isGreaterThan(sunk);
    check(drawn()).isLessThan(1);
    await t.pumpAndSettle();
    check(picked).deepEquals([_signal]);
  });

  testWidgets("with reduced motion the change is immediate", (t) async {
    await pump(t, still: true);
    final Color off = fill(t, _signal);
    final Color on = fill(t, _matrix);
    await t.tap(chip(_signal));
    await t.pump();
    await t.pump();
    check(fill(t, _signal)).equals(on);
    check(fill(t, _matrix)).equals(off);
  });
}
