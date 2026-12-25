import "package:checks/checks.dart";
import "package:flutter/gestures.dart" show PointerDeviceKind;
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/pin_drag.dart";
import "package:material_ui/material_ui.dart";

void main() {
  final events = <String>[];
  Widget grid({bool enabled = true, bool still = false}) => MaterialApp(
    builder: (c, page) => MediaQuery(
      data: MediaQuery.of(c).copyWith(disableAnimations: still),
      child: page!,
    ),
    home: Scaffold(
      body: GridView.count(
        crossAxisCount: 3,
        children: [
          for (final id in ["A", "B", "C"])
            PinDrag(
              id: id,
              enabled: enabled,
              onMove: (from, to) => events.add("$from-$to"),
              onDrag: (on) => events.add("drag:$on"),
              onMenu: (_, _) => events.add("menu:$id"),
              onOpen: () => events.add("open:$id"),
              child: Center(child: Text(id)),
            ),
        ],
      ),
    ),
  );
  setUp(events.clear);
  testWidgets(
    "tapping opens and releasing a hold with slight thumb wobble opens the menu",
    (t) async {
      await t.pumpWidget(grid());
      await t.tap(find.text("B"));
      final TestGesture gesture = await t.startGesture(
        t.getCenter(find.text("A")),
      );
      await t.pump(const Duration(milliseconds: 600));
      // Holding still (or minor thumb roll < 24dp) must not trigger grid drag.
      await gesture.moveBy(const Offset(12, 10));
      await t.pump();
      check(events).deepEquals(["open:B"]);
      await gesture.up();
      await t.pumpAndSettle();
      check(events).deepEquals(["open:B", "menu:A"]);
    },
  );
  testWidgets(
    "dragging after hold moves the source once without opening menu",
    (t) async {
      await t.pumpWidget(grid());
      final TestGesture gesture = await t.startGesture(
        t.getCenter(find.text("A")),
      );
      await t.pump(const Duration(milliseconds: 600));
      await gesture.moveTo(t.getCenter(find.text("C")));
      await t.pump();
      await gesture.up();
      await t.pumpAndSettle();
      check(events).deepEquals(["drag:true", "A-C", "drag:false"]);
    },
  );
  testWidgets("a mouse drags without holding and clicks to open", (t) async {
    await t.pumpWidget(grid());
    final TestGesture mouse = await t.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(t.getCenter(find.text("A")));
    await t.pump();
    await mouse.down(t.getCenter(find.text("A")));
    await mouse.moveTo(t.getCenter(find.text("B")));
    await mouse.moveTo(t.getCenter(find.text("C")));
    await t.pump();
    await mouse.up();
    await t.pumpAndSettle();
    check(events).deepEquals(["drag:true", "A-C", "drag:false"]);
    events.clear();
    await mouse.down(t.getCenter(find.text("B")));
    await mouse.up();
    await t.pumpAndSettle();
    check(events).deepEquals(["open:B"]);
  });
  testWidgets("filtered views keep the menu but cannot reorder", (t) async {
    await t.pumpWidget(grid(enabled: false));
    await t.longPress(find.text("B"));
    check(events).deepEquals(["menu:B"]);
  });

  // #390: a pin is lifted and put down, not swapped for a larger copy.
  for (final PointerDeviceKind kind in [
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
  ]) {
    group("by ${kind.name}", () {
      const frame = Duration(milliseconds: 8);
      final Finder pin = find.byType(PinDrag).first;

      /// The pin's copy, once there is one, and how large it is drawn.
      final Finder copy = find.text("A").last;
      Rect drawn(WidgetTester t) => t.getRect(copy);
      double left(WidgetTester t) => t
          .widget<Opacity>(
            find.descendant(of: pin, matching: find.byType(Opacity)).first,
          )
          .opacity;
      Color fill(WidgetTester t, int at) =>
          (t
                      .widgetList<Container>(
                        find.descendant(
                          of: find.byType(AnimatedContainer),
                          matching: find.byType(Container),
                        ),
                      )
                      .elementAt(at)
                      .decoration!
                  as BoxDecoration)
              .color!;

      Future<TestGesture> grab(WidgetTester t, {bool still = false}) async {
        await t.pumpWidget(grid(still: still));
        final TestGesture pointer = await t.createGesture(kind: kind);
        addTearDown(pointer.removePointer);
        final Offset from = t.getCenter(find.text("A"));
        if (kind == PointerDeviceKind.mouse) {
          await pointer.addPointer(location: from);
          await pointer.moveTo(from + const Offset(1, 0));
          await t.pump();
          await pointer.down(from);
          await pointer.moveBy(const Offset(2, 0));
          await pointer.moveBy(const Offset(2, 0));
        } else {
          await pointer.down(from);
          await t.pump(const Duration(milliseconds: 500));
        }
        return pointer;
      }

      testWidgets("it grows while the one in its cell fades", (t) async {
        final TestGesture pointer = await grab(t);
        final double size = t.getSize(copy).width;
        await t.pump();
        double last = 1;
        for (var i = 0; i < 30; i++) {
          await t.pump(frame);
          final double scale = drawn(t).width / size;
          // One value for both.
          check((scale - 1) / .05).isCloseTo((1 - left(t)) / .75, .001);
          check(last - left(t))
            ..isGreaterOrEqual(0)
            ..isLessThan(.4);
          last = left(t);
        }
        check(drawn(t).width / size).isCloseTo(1.05, .001);
        check(last).isCloseTo(.25, .001);
        await pointer.cancel();
        await t.pumpAndSettle();
      });

      for (final (String name, Offset? to) in [
        ("another pin", null),
        ("nothing", const Offset(400, 500)),
      ]) {
        testWidgets("let go over $name, it goes to its cell", (t) async {
          final TestGesture pointer = await grab(t);
          final Offset target = to ?? t.getCenter(find.text("C"));
          final Offset home = t.getCenter(find.text("A").first);
          await pointer.moveTo(target);
          await t.pumpAndSettle();
          if (to == null) check(fill(t, 2).a).equals(1);
          final Offset held = drawn(t).center;
          await pointer.up();
          await t.pump();
          check(events)
              .deepEquals(["drag:true", if (to == null) "A-C", "drag:false"]);
          check((drawn(t).center - held).distance).isLessThan(.01);
          var at = held;
          for (var i = 0; i < 80; i++) {
            await t.pump(frame);
            if (find.text("A").evaluate().length == 1) break;
            final Offset now = drawn(t).center;
            check((now - at).distance).isLessThan(90);
            // Straight home, no further from it on any frame.
            check((now - home).distance)
                .isLessOrEqual((at - home).distance + .001);
            check(left(t)).isCloseTo(.25, .001);
            at = now;
          }
          check((at - home).distance).isLessThan(2);
          check(find.text("A").evaluate().length).equals(1);
          check(left(t)).equals(1);
          await t.pumpAndSettle();
        });
      }

      testWidgets("the pin under it fills and empties", (t) async {
        final TestGesture pointer = await grab(t);
        check(fill(t, 1).a).equals(0);
        await pointer.moveTo(t.getCenter(find.text("B")));
        await t.pump();
        await t.pump(frame * 3);
        check(fill(t, 1).a)
          ..isGreaterThan(0)
          ..isLessThan(1);
        await t.pumpAndSettle();
        check(fill(t, 1).a).equals(1);
        await pointer.moveTo(const Offset(400, 500));
        await t.pump();
        await t.pump(frame * 3);
        check(fill(t, 1).a)
          ..isGreaterThan(0)
          ..isLessThan(1);
        await pointer.up();
        await t.pumpAndSettle();
        check(fill(t, 1).a).equals(0);
      });

      testWidgets("with reduced motion it is up and down at once", (t) async {
        final TestGesture pointer = await grab(t, still: true);
        await t.pump();
        check(left(t)).equals(.25);
        await pointer.moveTo(const Offset(400, 500));
        await t.pump();
        await pointer.up();
        await t.pump();
        check(find.text("A").evaluate().length).equals(1);
        check(left(t)).equals(1);
      });

      // A page over the pins stops their clocks, not what floats above it.
      for (final (String name, bool held) in [
        ("held", true),
        ("on its way", false),
      ]) {
        testWidgets("a page opened while it is $name has no pin over it", (
          t,
        ) async {
          final TestGesture pointer = await grab(t);
          final NavigatorState pages = t.state(find.byType(Navigator));
          Future<void> cover() async {
            pages.push(
              PageRouteBuilder<void>(
                transitionDuration: Duration.zero,
                reverseTransitionDuration: Duration.zero,
                pageBuilder: (_, _, _) => const Scaffold(body: Text("chat")),
              ),
            );
            await t.pump();
            await t.pump(frame);
          }

          await pointer.moveTo(t.getCenter(find.text("C")));
          await t.pumpAndSettle();
          if (held) await cover();
          await pointer.up();
          await t.pump();
          if (!held) {
            await t.pump(frame * 3);
            check(find.text("A")).findsExactly(2);
            await cover();
          }
          check(find.text("chat")).findsOne();
          check(find.text("A")).findsNothing();
          await t.pump(const Duration(seconds: 1));
          check(find.text("A")).findsNothing();
          // Where it was dropped is kept, if it was dropped on a pin.
          check(events)
              .deepEquals(["drag:true", if (!held) "A-C", "drag:false"]);

          pages.pop();
          await t.pump();
          await t.pump(frame);
          check(find.text("A")).findsOne();
          check(left(t)).equals(1);
          await t.pumpAndSettle();
          check(t.takeException()).isNull();
          // It takes a tap as before.
          events.clear();
          await t.tap(find.text("A"));
          check(events).deepEquals(["open:A"]);
        });
      }

      testWidgets("let go as a page opens, it does not fly over it", (t) async {
        final TestGesture pointer = await grab(t);
        await pointer.moveTo(const Offset(400, 500));
        await t.pumpAndSettle();
        t
            .state<NavigatorState>(find.byType(Navigator))
            .push(MaterialPageRoute<void>(builder: (_) => const Text("chat")));
        await t.pump();
        await t.pump(frame * 3);
        await pointer.up();
        await t.pump();
        check(find.text("A").evaluate().length).equals(1);
        check(left(t)).equals(1);
        await t.pumpAndSettle();
        check(find.text("A")).findsNothing();
      });

      testWidgets("gone while it is held, it leaves nothing behind", (t) async {
        final TestGesture pointer = await grab(t);
        await pointer.moveTo(const Offset(400, 500));
        await t.pump();
        await t.pumpWidget(const MaterialApp(home: Scaffold()));
        await pointer.up();
        await t.pumpAndSettle();
        check(find.text("A")).findsNothing();
        check(t.takeException()).isNull();
      });
    });
  }
}
