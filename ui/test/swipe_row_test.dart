import "package:checks/checks.dart";
import "package:flutter/gestures.dart" show PointerDeviceKind;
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
      final g = await t.startGesture(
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
}
