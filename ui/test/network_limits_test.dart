import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/composer/presentation/attach_panel.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_parts.dart";
import "package:loom_ui_shell/src/features/networks/network_limits.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

RoomSummary room(
  String id, {
  bool formatting = true,
  bool replies = true,
  bool edits = true,
  bool deletes = true,
  bool reactions = true,
  bool locations = true,
}) => RoomSummary(
  faces: const [],
  reactions: reactions,
  formatting: formatting,
  replies: replies,
  edits: edits,
  deletes: deletes,
  locations: locations,
  id: id,
  name: id,
  lastRead: false,
  unread: BigInt.zero,
  previewSettled: true,
  encrypted: false,
  network: "gvoice",
  dmIdentifiers: const ["tel:+15555550142"],
  isDirect: true,
  markedUnread: false,
  invite: false,
  isSpace: false,
  isChannel: false,
  isBridgeBot: false,
  favourite: false,
  lowPriority: false,
  muted: false,
  archived: false,
);

void main() {
  test("a network that carries everything has no notice", () {
    check(missingFeatures([room("!a:x")])).isEmpty();
    check(limitsNotice("Matrix", [room("!a:x")])).isNull();
    check(limitsNotice("Matrix", const [])).isNull();
  });

  test("the notice names what the network cannot carry", () {
    final sms = room(
      "!sms:x",
      formatting: false,
      replies: false,
      edits: false,
      deletes: false,
      reactions: false,
      locations: false,
    );
    check(limitsNotice("Google Voice", [sms])).equals(
      "Google Voice cannot carry formatting, replies, edits, unsend, "
      "reactions or locations, so Loom leaves them out here. "
      "Text goes out exactly as typed.",
    );
    check(
      limitsNotice("Signal", [room("!s:x", locations: false)]),
    ).equals("Signal cannot carry locations, so Loom leaves them out here.");
  });

  test("an account only lacks what none of its chats carry", () {
    check(
      missingFeatures([
        room("!a:x", edits: false, replies: false),
        room("!b:x", edits: false),
      ]),
    ).deepEquals(["edits"]);
  });

  testWidgets("no reply pull where the network carries no replies", (t) async {
    const body = ValueKey("body");
    await t.pumpWidget(
      const MaterialApp(
        home: Center(
          child: SwipeToReply(
            own: false,
            onReply: null,
            child: SizedBox(
              key: body,
              width: 160,
              height: 80,
              child: ColoredBox(color: Colors.blue),
            ),
          ),
        ),
      ),
    );
    final rest = t.getRect(find.byKey(body));
    final drag = await t.startGesture(rest.center);
    await drag.moveBy(const Offset(30, 0));
    await drag.moveBy(const Offset(40, 0));
    await t.pump();
    check(t.getRect(find.byKey(body))).equals(rest);
    check(find.byIcon(Icons.reply_rounded)).findsNothing();
    await drag.up();
    await t.pumpAndSettle();
    check(t.getRect(find.byKey(body))).equals(rest);
  });

  for (final location in [true, false]) {
    testWidgets("attach panel: Location shown only if carried ($location)", (
      t,
    ) async {
      final picked = <String>[];
      await t.pumpWidget(
        MaterialApp(
          // The test font is wider than the app's; four pills fit at half.
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c).copyWith(textScaler: const .linear(.5)),
            child: child!,
          ),
          home: Scaffold(
            body: AttachPanel(
              picks: const [],
              library: const [],
              onToggle: (_) {},
              onBrowse: () {},
              onAction: picked.add,
              location: location,
            ),
          ),
        ),
      );
      await t.pump();
      check(find.text("Location")).findsExactly(location ? 1 : 0);
      for (final other in ["Camera", "File", "Contact"]) {
        check(find.text(other)).findsOne();
      }
      await t.tap(find.text("Contact"));
      check(picked).deepEquals(["Contact"]);
    });
  }
}
