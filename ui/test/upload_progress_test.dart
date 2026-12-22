import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/conversation/domain/room_events.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_parts.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

TimelineEntry _upload(String state, {String? delivery = "sending"}) =>
    TimelineEntry(
      id: "local",
      sender: "@a:x",
      body: "photo",
      ts: BigInt.one,
      isOwn: true,
      kind: "image",
      edited: false,
      sendState: state,
      delivery: delivery,
      reactions: {},
      myReactions: [],
      reactionStates: {},
      reactionBridge: {},
      tapbacks: {},
      readBy: [],
      readReceipts: [],
    );

void main() {
  test("progress changes refresh a queued row, never imply delivery", () {
    final events = RoomEvents("@a:x", "!room:x");
    final initial = events([_upload("sending:0")]).single;
    final next = events([_upload("sending:67")]).single;
    check(initial.uploadPercent).equals(0);
    check(next.uploadPercent).equals(67);
    check(next.delivery).equals(Delivery.queued);
    check(identical(next, events([_upload("sending:67")]).single)).isTrue();
    for (final state in [
      "sending",
      "sending:-1",
      "sending:101",
      "sending:bad",
    ]) {
      final queued = events([_upload(state, delivery: null)]).single;
      check(queued.delivery).equals(Delivery.queued);
      check(queued.uploadPercent).isNull();
    }
    final failed = events([_upload("sending:67", delivery: "failed")]).single;
    check(failed.delivery).equals(Delivery.failed);
    check(failed.uploadPercent).isNull();
  });

  testWidgets("show SDK percentage until upload finishes, then wait for send", (
    t,
  ) async {
    final events = RoomEvents("@a:x", "!room:x");
    Future<void> render(String state) => t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DeliveryLine(
            event: events([_upload(state)]).single,
            readers: const [],
            names: (id) => id,
            face: (_, _) => const SizedBox(),
          ),
        ),
      ),
    );
    await render("sending:37");
    check(find.text("Uploading 37%").evaluate().length).equals(1);
    check(
      t
          .widget<CircularProgressIndicator>(
            find.byType(CircularProgressIndicator),
          )
          .value,
    ).equals(.37);
    await render("sending:100");
    check(find.text("Sending…").evaluate().length).equals(1);
    check(find.byType(CircularProgressIndicator).evaluate()).isEmpty();
  });
}
