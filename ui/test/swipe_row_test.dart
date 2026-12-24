import "package:checks/checks.dart";
import "package:flutter/gestures.dart" show PointerDeviceKind;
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
}
