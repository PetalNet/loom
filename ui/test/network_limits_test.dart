import "package:checks/checks.dart";
import "package:flutter/foundation.dart";
import "package:flutter/gestures.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/composer/presentation/attach_panel.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_parts.dart";
import "package:loom_ui_shell/src/features/media/presentation/lightbox.dart";
import "package:loom_ui_shell/src/features/networks/network_limits.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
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
  bool polls = true,
  String network = "gvoice",
}) => RoomSummary(
  faces: const [],
  reactions: reactions,
  formatting: formatting,
  replies: replies,
  edits: edits,
  deletes: deletes,
  locations: locations,
  polls: polls,
  id: id,
  name: id,
  lastRead: false,
  unread: BigInt.zero,
  previewSettled: true,
  encrypted: false,
  network: network,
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

/// The preview's chats, on networks that either carry replies, edits,
/// unsend, locations and polls or carry none of them.
class _Bridged extends MockLoom {
  new({required this.carries});
  final bool carries;

  @override
  Stream<List<RoomSummary>> rooms() => super.rooms().map(
    (rows) => [
      for (final r in rows)
        RoomSummary(
          id: r.id,
          name: r.name,
          lastSender: r.lastSender,
          lastMessage: r.lastMessage,
          lastTs: r.lastTs,
          previewSettled: r.previewSettled,
          lastRead: r.lastRead,
          unread: r.unread,
          encrypted: r.encrypted,
          network: r.network,
          dmIdentifiers: r.dmIdentifiers,
          isDirect: r.isDirect,
          markedUnread: r.markedUnread,
          invite: r.invite,
          isSpace: r.isSpace,
          isChannel: r.isChannel,
          server: r.server,
          isBridgeBot: r.isBridgeBot,
          favourite: r.favourite,
          lowPriority: r.lowPriority,
          muted: r.muted,
          archived: r.archived,
          faces: r.faces,
          reactions: r.reactions,
          replies: carries,
          edits: carries,
          deletes: carries,
          locations: carries,
          polls: carries,
        ),
    ],
  );
}

Future<void> _open(
  WidgetTester t,
  String who, {
  required bool carries,
  Size size = const Size(440, 800),
}) async {
  await t.binding.setSurfaceSize(size);
  addTearDown(() => t.binding.setSurfaceSize(null));
  final session = _Bridged(carries: carries);
  final Contact person = session.book.contacts.firstWhere((p) => p.id == who);
  await t.pumpWidget(
    ProviderScope(
      overrides: [...previewOverrides(session)],
      child: MaterialApp(
        // The test font is wider than the app's; rows of buttons fit at half.
        builder: (c, child) => MediaQuery(
          data: MediaQuery.of(c).copyWith(textScaler: const .linear(.5)),
          child: child!,
        ),
        home: Conversation(
          person: person,
          initialRoom: person.routes.first.roomId,
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
}

void main() {
  for (final carries in [true, false]) {
    final what = carries ? "carries them" : "does not";

    testWidgets("a chat's hold menu has Reply, Edit and Delete only where "
        "the network $what", (t) async {
      await _open(t, "ines", carries: carries);
      // One of your own messages.
      await t.longPress(find.text("I can grab coffee on the way."));
      await t.pumpAndSettle();
      check(find.text("Copy")).findsOne();
      for (final row in ["Reply", "Edit", "Delete"]) {
        check(because: row, find.text(row)).findsExactly(carries ? 1 : 0);
      }
    });

    testWidgets("a chat's attach panel has Location and Poll only where the "
        "network $what", (t) async {
      await _open(t, "ines", carries: carries);
      await t.tap(find.byTooltip("Attachments"));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      final Finder panel = find.byType(AttachPanel);
      Finder pill(String name) =>
          find.descendant(of: panel, matching: find.text(name));
      check(pill("Contact")).findsOne();
      check(pill("Location")).findsExactly(carries ? 1 : 0);
      check(pill("Poll")).findsExactly(carries ? 1 : 0);
    });

    testWidgets("with a mouse, a right click's menu has Reply, Edit and "
        "Delete only where the network $what", (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        await _open(t, "ines", carries: carries, size: const Size(900, 800));
        // One of your own messages.
        await t.tap(
          find.text("I can grab coffee on the way."),
          buttons: kSecondaryButton,
          kind: PointerDeviceKind.mouse,
        );
        await t.pumpAndSettle();
        final Finder menu = find.bySemanticsLabel("Message menu");
        check(menu).findsOne();
        check(find.text("Copy")).findsOne();
        for (final row in ["Reply", "Edit", "Delete"]) {
          check(because: row, find.text(row)).findsExactly(carries ? 1 : 0);
        }
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets("with a mouse, Reply sits beside a bubble only where the "
        "network $what", (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        await _open(t, "ines", carries: carries, size: const Size(900, 800));
        check(find.byTooltip("More")).findsAtLeast(1);
        if (carries) {
          check(find.byTooltip("Reply")).findsAtLeast(1);
        } else {
          check(find.byTooltip("Reply")).findsNothing();
        }
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets("a photo opened from a chat has Reply only where the network "
        "$what", (t) async {
      await _open(t, "june", carries: carries);
      // The first photo in view, opened as a tap on it does.
      final MediaView photo = t
          .widgetList<MediaView>(find.byType(MediaView))
          .firstWhere(
            (m) =>
                m.onOpen != null &&
                (m.media.mimetype ?? "").startsWith("image/"),
          );
      photo.onOpen!();
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      check(find.byType(Lightbox)).findsOne();
      check(find.text("Save")).findsOne();
      check(find.text("Reply")).findsExactly(carries ? 1 : 0);
      // Let the viewer's own timers run out.
      await t.pump(const Duration(seconds: 6));
    });
  }

  test("a network that carries everything has no notice", () {
    check(missingFeatures([room("!a:x")])).isEmpty();
    check(limitsNotice("Matrix", [room("!a:x")])).isNull();
    check(limitsNotice("Matrix", const [])).isNull();
  });

  test("the notice names what the network cannot carry", () {
    final RoomSummary sms = room(
      "!sms:x",
      formatting: false,
      replies: false,
      edits: false,
      deletes: false,
      reactions: false,
      locations: false,
      polls: false,
    );
    check(limitsNotice("Google Voice", [sms])).equals(
      "Google Voice cannot carry formatting, replies, edits, unsend, "
      "reactions, locations or polls, so Loom leaves them out here. "
      "Text goes out exactly as typed.",
    );
    check(limitsNotice("Signal", [room("!s:x", locations: false)]))
        .equals("Signal cannot carry locations, so Loom leaves them out here.");
    check(limitsNotice("Signal", [room("!s:x", polls: false)]))
        .equals("Signal cannot carry polls, so Loom leaves them out here.");
    // iMessage has polls, which Loom cannot start: nothing to say of it.
    check(
      limitsNotice("iMessage", [
        room("!i:x", network: "imessage", polls: false),
      ]),
    ).isNull();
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
    const ValueKey<String> body = ValueKey("body");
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
    final Rect rest = t.getRect(find.byKey(body));
    final TestGesture drag = await t.startGesture(rest.center);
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
