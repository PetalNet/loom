import "package:checks/checks.dart";
import "package:flutter/gestures.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_parts.dart";
import "package:material_ui/material_ui.dart";

void main() {
  for (final still in [true, false]) {
    testWidgets(
      "let go, the bubble ${still ? "is back at once with reduced "
                "motion" : "slides back"}",
      (t) async {
        var replies = 0;
        const ValueKey<String> body = ValueKey("body");
        await t.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: still),
              child: Center(
                child: SwipeToReply(
                  own: false,
                  onReply: () => replies++,
                  child: const SizedBox(
                    key: body,
                    width: 160,
                    height: 80,
                    child: ColoredBox(color: Colors.blue),
                  ),
                ),
              ),
            ),
          ),
        );
        final Rect rest = t.getRect(find.byKey(body));
        final TestGesture drag = await t.startGesture(rest.center);
        await drag.moveBy(const Offset(30, 0));
        await drag.moveBy(const Offset(70, 0));
        await t.pump();
        check(t.getRect(find.byKey(body)).left).isGreaterThan(rest.left + 40);
        await drag.up();
        check(replies).equals(1);
        await t.pump();
        await t.pump(const Duration(milliseconds: 16));
        final double left = t.getRect(find.byKey(body)).left;
        still
            ? check(left).equals(rest.left)
            : check(left).isGreaterThan(rest.left);
        check(t.hasRunningAnimations).equals(!still);
        await t.pumpAndSettle();
        check(t.getRect(find.byKey(body))).equals(rest);
      },
    );
  }

  // In a channel every message is pulled left, theirs too (#466).
  for (final (own, channel) in [(false, false), (true, false), (false, true)]) {
    final bool left = own || channel;
    testWidgets(
      "own=$own, channel=$channel: only a reply-direction pull claims the gesture",
      (t) async {
        var replies = 0;
        var parentDrags = 0;
        const ValueKey<String> body = ValueKey("body");
        await t.pumpWidget(
          MaterialApp(
            home: Center(
              child: GestureDetector(
                onHorizontalDragStart: (_) => parentDrags++,
                child: SwipeToReply(
                  own: own,
                  channel: channel,
                  onReply: () => replies++,
                  child: const SizedBox(
                    key: body,
                    width: 160,
                    height: 80,
                    child: ColoredBox(color: Colors.blue),
                  ),
                ),
              ),
            ),
          ),
        );
        final Finder bubble = find.byKey(body);
        final Rect rest = t.getRect(bubble);
        final sign = left ? -1.0 : 1.0;
        await t.drag(bubble, Offset(-sign * 90, 10));
        await t.pumpAndSettle();
        check(parentDrags).equals(1);
        check(replies).equals(0);
        final TestGesture drag = await t.startGesture(rest.center);
        await drag.moveBy(Offset(sign * 25, 0));
        await drag.moveBy(Offset(sign * 18, 0));
        await t.pump();
        final Rect arrow = t.getRect(find.byIcon(Icons.reply_rounded));
        final Rect moving = t.getRect(bubble);
        check(arrow.left).isGreaterOrEqual(left ? moving.right : rest.left);
        check(arrow.right).isLessOrEqual(left ? rest.right : moving.left);
        await drag.moveBy(Offset(sign * 50, 0));
        await drag.up();
        await t.pumpAndSettle();
        check(replies).equals(1);
        check(parentDrags).equals(1);
        check(t.getRect(bubble)).equals(rest);
      },
    );

    testWidgets(
      "own=$own, channel=$channel: a sideways scroll replies, a mouse drag never",
      (t) async {
        var replies = 0;
        const ValueKey<String> body = ValueKey("body");
        await t.pumpWidget(
          MaterialApp(
            home: Center(
              child: SwipeToReply(
                own: own,
                channel: channel,
                onReply: () => replies++,
                child: const SizedBox(
                  key: body,
                  width: 160,
                  height: 80,
                  child: ColoredBox(color: Colors.blue),
                ),
              ),
            ),
          ),
        );
        final Offset at = t.getCenter(find.byKey(body));
        final sign = left ? -1.0 : 1.0;
        await t.dragFrom(
          at,
          Offset(sign * 120, 0),
          kind: PointerDeviceKind.mouse,
        );
        await t.pumpAndSettle();
        check(replies).equals(0);

        Future<void> scroll(Offset delta) async {
          for (var i = 0; i < 4; i++) {
            await t.sendEventToBinding(
              PointerScrollEvent(position: at, scrollDelta: delta),
            );
            await t.pump(const Duration(milliseconds: 16));
          }
          await t.pump(const Duration(milliseconds: 200));
          await t.pumpAndSettle();
        }

        // Mostly vertical: the list's scroll, never a reply.
        await scroll(Offset(-sign * 20, 50));
        check(replies).equals(0);
        // Away from the reply side does nothing either.
        await scroll(Offset(sign * 20, 0));
        check(replies).equals(0);
        // Fingers toward the reply side: the content follows them.
        await scroll(Offset(-sign * 20, 1));
        check(replies).equals(1);
      },
    );
  }
}
