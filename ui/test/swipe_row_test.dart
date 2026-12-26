import "dart:math" as math;

import "package:checks/checks.dart";
import "package:flutter/gestures.dart" show PointerDeviceKind;
import "package:flutter/services.dart" show SystemChannels;
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/swipe_row.dart";
import "package:loom_ui_shell/src/features/settings/presentation/chat_preferences.dart";
import "package:material_ui/material_ui.dart";

void main() {
  testWidgets("a finger swipes a row; a mouse drag does nothing", (t) async {
    final ran = <SwipeChoice>[];
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SwipeRow(
            haptics: () => false,
            left: SwipeChoice.archive,
            right: SwipeChoice.pin,
            run: ran.add,
            child: const SizedBox(height: 72, child: Text("Maya")),
          ),
        ),
      ),
    );
    Future<void> drag(PointerDeviceKind kind, double dx) async {
      final TestGesture g = await t.startGesture(
        t.getCenter(find.text("Maya")),
        kind: kind,
      );
      for (var i = 0; i < 10; i++) {
        await g.moveBy(Offset(dx / 10, 0));
        await t.pump();
      }
      await g.up();
      await t.pumpAndSettle();
    }

    await drag(PointerDeviceKind.mouse, -120);
    check(ran).isEmpty();
    await drag(PointerDeviceKind.touch, -120);
    check(ran).deepEquals([SwipeChoice.archive]);
  });

  testWidgets("the revealed action and the row are one shape that moves "
      "together", (t) async {
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SwipeRow(
            haptics: () => false,
            left: SwipeChoice.ghost,
            right: SwipeChoice.none,
            run: (_) {},
            child: const SizedBox(
              height: 72,
              width: double.infinity,
              child: Text("Maya"),
            ),
          ),
        ),
      ),
    );
    final Finder reveal = find.byKey(const ValueKey("swipe-reveal"));
    final double home = t.getTopLeft(find.text("Maya")).dx;
    // The strip always ends exactly where the row begins: no gap, no overlap.
    void joined() {
      final double moved = home - t.getTopLeft(find.text("Maya")).dx;
      if (moved == 0) return check(reveal).findsNothing();
      final Rect strip = t.getRect(reveal);
      check(strip.width).isCloseTo(moved, 0.01);
      check(strip.right).equals(t.getRect(find.byType(SwipeRow)).right);
      check(strip.height).equals(72);
    }

    check(reveal).findsNothing();
    final TestGesture g = await t.startGesture(
      t.getCenter(find.byType(SwipeRow)),
    );
    for (var i = 0; i < 6; i++) {
      await g.moveBy(const Offset(-10, 0));
      await t.pump();
      joined();
    }
    check(reveal).findsOne();
    // One outer rounded clip, and the action has no rounded fill of its own.
    final ClipRRect clip = t.widget<ClipRRect>(
      find.descendant(
        of: find.byType(SwipeRow),
        matching: find.byType(ClipRRect),
      ),
    );
    check(clip.borderRadius).equals(BorderRadius.circular(16));
    final IconButton button = t.widget<IconButton>(find.byType(IconButton));
    check(button.style).isNull();
    check(find.descendant(of: reveal, matching: find.byType(DecoratedBox)))
        .findsNothing();

    // Letting go closes the strip with the row, frame by frame.
    // (A filled row is covered by the next test.)
    await g.up();
    var frames = 0;
    while (t.binding.hasScheduledFrame && frames < 100) {
      await t.pump(const Duration(milliseconds: 16));
      joined();
      frames++;
    }
    check(frames).isGreaterThan(3);
    check(reveal).findsNothing();
  });

  testWidgets("a row's fill stays put under the swipe, inside the one clip", (
    t,
  ) async {
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SwipeRow(
            haptics: () => false,
            left: SwipeChoice.archive,
            right: SwipeChoice.pin,
            run: (_) {},
            backdrop: const ColoredBox(
              key: ValueKey("fill"),
              color: Color(0xFF336699),
            ),
            child: const SizedBox(
              height: 72,
              width: double.infinity,
              child: Text("Maya"),
            ),
          ),
        ),
      ),
    );
    final Finder fill = find.byKey(const ValueKey("fill"));
    final Rect whole = t.getRect(find.byType(SwipeRow));
    check(t.getRect(fill)).equals(whole);
    final double home = t.getTopLeft(find.text("Maya")).dx;
    final TestGesture g = await t.startGesture(
      t.getCenter(find.byType(SwipeRow)),
    );
    for (var i = 0; i < 6; i++) {
      await g.moveBy(const Offset(10, 0));
      await t.pump();
      // The row slides; its fill does not, so no filled edge travels with
      // the row to meet the action strip.
      check(t.getRect(fill)).equals(whole);
    }
    check(t.getTopLeft(find.text("Maya")).dx).isGreaterThan(home);
    // The fill is inside the swipe's single rounded clip.
    check(find.ancestor(of: fill, matching: find.byType(ClipRRect))).findsOne();
    await g.up();
    await t.pumpAndSettle();
  });

  group("the feel", () {
    const thud = "HapticFeedbackType.mediumImpact";
    const click = "HapticFeedbackType.selectionClick";
    const frame = Duration(milliseconds: 8);
    late List<String> felt;
    late List<SwipeChoice> ran;
    late double home;

    double moved(WidgetTester t) => t.getTopLeft(find.text("Maya")).dx - home;

    Future<void> open(
      WidgetTester t, {
      SwipeChoice left = SwipeChoice.read,
      bool haptics = true,
      bool still = false,
    }) async {
      felt = [];
      ran = [];
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == "HapticFeedback.vibrate") {
            felt.add(call.arguments as String);
          }
          return null;
        },
      );
      addTearDown(
        () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await t.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: still),
            child: Scaffold(
              body: SwipeRow(
                left: left,
                right: SwipeChoice.pin,
                run: ran.add,
                haptics: () => haptics,
                // A chat's row takes taps, so a drag begins past the slop.
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {},
                  child: const SizedBox(
                    height: 72,
                    width: double.infinity,
                    child: Text("Maya"),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      home = t.getTopLeft(find.text("Maya")).dx;
    }

    // A finger that has just taken hold; the row has not moved yet.
    Future<TestGesture> hold(WidgetTester t) async {
      final TestGesture g = await t.startGesture(
        t.getCenter(find.byType(SwipeRow)),
      );
      await g.moveBy(const Offset(-20, 0));
      await t.pump();
      check(moved(t)).equals(0);
      return g;
    }

    Future<void> by(WidgetTester t, TestGesture g, double dx) async {
      await g.moveBy(Offset(dx, 0));
      await t.pump();
    }

    testWidgets("one thud as it arms, and none as it is let go", (t) async {
      await open(t);
      final TestGesture g = await hold(t);
      await by(t, g, -47);
      check(felt).isEmpty();
      await by(t, g, -2);
      check(felt).deepEquals([thud]);
      await by(t, g, -60);
      await g.up();
      await t.pumpAndSettle();
      check(felt).deepEquals([thud]);
      check(ran).deepEquals([SwipeChoice.read]);
      check(moved(t)).equals(0);
    });

    testWidgets("trembling at the edge is silent; backing out clicks", (
      t,
    ) async {
      await open(t);
      final TestGesture g = await hold(t);
      await by(t, g, -49);
      for (var i = 0; i < 5; i++) {
        await by(t, g, 6);
        await by(t, g, -6);
      }
      check(felt).deepEquals([thud]);
      await by(t, g, 12);
      check(felt).deepEquals([thud, click]);
      await g.up();
      await t.pumpAndSettle();
      check(ran).isEmpty();
      check(felt).deepEquals([thud, click]);
    });

    testWidgets("the row gives past its reach and comes back the same way", (
      t,
    ) async {
      await open(t);
      final TestGesture g = await hold(t);
      await by(t, g, -72);
      check(moved(t)).isCloseTo(-72, .01);
      await by(t, g, -40);
      final double given = moved(t);
      check(given)
        ..isLessThan(-80)
        ..isGreaterThan(-SwipeRow.reach - SwipeRow.slack);
      await by(t, g, -400);
      check(moved(t)).isGreaterThan(-SwipeRow.reach - SwipeRow.slack - .01);
      await by(t, g, 400);
      check(moved(t)).isCloseTo(given, .01);
      await g.up();
      await t.pumpAndSettle();
    });

    // A finger that goes [each] every frame for [frames] and is let go.
    Future<void> swipe(
      WidgetTester t,
      List<(double each, int frames)> way,
    ) async {
      final TestGesture g = await t.startGesture(
        t.getCenter(find.byType(SwipeRow)),
      );
      Duration at = Duration.zero;
      for (final (double each, int frames) in way) {
        for (var i = 0; i < frames; i++) {
          at += frame;
          await g.moveBy(Offset(each, 0), timeStamp: at);
          await t.pump(frame);
        }
      }
      await g.up(timeStamp: at);
    }

    testWidgets("a short flick runs it, with its thud", (t) async {
      await open(t);
      await swipe(t, [(-12, 5)]);
      check(moved(t))
        ..isGreaterThan(-SwipeRow.armedAt)
        ..isLessThan(-SwipeRow.flickFrom);
      check(felt).deepEquals([thud]);
      check(ran).deepEquals([SwipeChoice.read]);
      // Out to show the action whole, and back: one turn, and no jumps.
      double last = moved(t);
      var most = last;
      var back = false;
      for (var i = 0; i < 200 && t.binding.hasScheduledFrame; i++) {
        await t.pump(frame);
        final double x = moved(t);
        check((x - last).abs()).isLessThan(15);
        if (x > last) back = true;
        if (back) check(x).isGreaterOrEqual(last);
        most = math.min(most, x);
        last = x;
      }
      check(most).isCloseTo(-SwipeRow.reach, 5);
      check(last).equals(0);
      check(felt).deepEquals([thud]);
    });

    testWidgets("a slow short swipe does nothing", (t) async {
      await open(t);
      await swipe(t, [(-3, 18)]);
      await t.pumpAndSettle();
      check(felt).isEmpty();
      check(ran).isEmpty();
    });

    testWidgets("flicking an armed row back is a change of mind, and never "
        "opens the other side", (t) async {
      await open(t);
      await swipe(t, [(-10, 14), (12, 5)]);
      check(ran).isEmpty();
      while (t.binding.hasScheduledFrame) {
        await t.pump(frame);
        check(moved(t)).isLessOrEqual(0);
      }
      check(moved(t)).equals(0);
      check(ran).isEmpty();
      check(felt).deepEquals([thud, click]);
    });

    testWidgets("a row that leaves stays open for the list, then goes back", (
      t,
    ) async {
      await open(t, left: SwipeChoice.archive);
      final TestGesture g = await hold(t);
      await by(t, g, -90);
      await g.up();
      check(ran).deepEquals([SwipeChoice.archive]);
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      check(moved(t)).isCloseTo(-SwipeRow.reach, .5);
      // It is on its way out: its action is not there to press again.
      await t.tap(find.byTooltip("Archive"));
      check(ran).length.equals(1);
      await t.pump(const Duration(milliseconds: 200));
      await t.pumpAndSettle();
      check(moved(t)).equals(0);
      check(felt).deepEquals([thud]);
    });

    testWidgets("the gear only clicks, and stays open", (t) async {
      await open(t, left: SwipeChoice.setup);
      final TestGesture g = await hold(t);
      await by(t, g, -60);
      await g.up();
      await t.pumpAndSettle();
      check(felt).deepEquals([click]);
      check(ran).isEmpty();
      check(moved(t)).isCloseTo(-SwipeRow.reach, .01);
    });

    testWidgets("with haptics off it runs and nothing is felt", (t) async {
      await open(t, haptics: false);
      final TestGesture g = await hold(t);
      await by(t, g, -60);
      await g.up();
      await t.pumpAndSettle();
      check(ran).deepEquals([SwipeChoice.read]);
      check(felt).isEmpty();
    });

    testWidgets("with reduced motion it is back on the next frame", (t) async {
      await open(t, left: SwipeChoice.archive, still: true);
      final TestGesture g = await hold(t);
      await by(t, g, -60);
      check(moved(t)).isCloseTo(-60, .01);
      await g.up();
      await t.pump();
      check(moved(t)).equals(0);
      check(t.hasRunningAnimations).isFalse();
      check(ran).deepEquals([SwipeChoice.archive]);
    });
  });
}
