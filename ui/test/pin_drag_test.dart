import "package:checks/checks.dart";
import "package:flutter/gestures.dart" show PointerDeviceKind;
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/pin_drag.dart";
import "package:material_ui/material_ui.dart";

void main() {
  final events = <String>[];
  Widget grid({bool enabled = true}) => MaterialApp(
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
}
