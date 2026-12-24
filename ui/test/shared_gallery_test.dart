import "dart:async";

import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/components/ago.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_parts.dart";
import "package:loom_ui_shell/src/features/media/presentation/lightbox.dart";
import "package:loom_ui_shell/src/features/media/presentation/shared_media.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

class _Session extends MockLoom {
  @override
  Future<List<int>> mediaBytes({
    required String source,
    int? width,
    int? height,
    Completer<void>? cancellation,
  }) => Completer<List<int>>().future;
}

Event _event(
  String room,
  String id,
  String mime, {
  DateTime? time,
  int? seconds,
}) => (
  id: id,
  roomId: room,
  eventId: id,
  body: id,
  time: time ?? DateTime(2026),
  delivery: Delivery.received,
  written: null,
  uploadPercent: null,
  readAt: null,
  media: MediaInfo(
    source: id,
    filename: id,
    mimetype: mime,
    durationMs: seconds == null ? null : BigInt.from(seconds * 1000),
  ),
  geo: null,
  html: null,
  reply: null,
  sender: "@a:x",
  senderName: null,
  senderAvatar: null,
  kind: "text",
  edited: false,
  readers: [],
  reactions: {},
  myReactions: {},
  tapbacks: {},
  rejected: null,
);

void main() {
  Future<void> open(WidgetTester t, List<Event> Function(String room) events) {
    final session = _Session();
    final person = session.book.contacts.first;
    return t.pumpWidget(
      ProviderScope(
        overrides: [
          mergedConversationProvider(session, person.id).overrideWithValue(
            AsyncData(events(person.routes.first.roomId).lock),
          ),
        ],
        child: MaterialApp(home: SharedMediaPage(person, session)),
      ),
    );
  }

  testWidgets("live gallery uses loaded photos and videos, newest first", (
    t,
  ) async {
    await open(
      t,
      (room) => [
        _event(room, "camera", "image/jpeg"),
        _event(room, "file", "application/pdf"),
        _event(room, "clip", "video/mp4", seconds: 75),
        _event(room, "brick", "image/jpeg"),
      ],
    );
    check(find.text("2 photos · 1 video")).findsOne();
    final tiles = t.widgetList<MediaView>(find.byType(MediaView)).toList();
    check(
      tiles.map((e) => e.media.source).toList(),
    ).deepEquals(["brick", "clip", "camera"]);
    check(tiles.every((e) => e.grid)).isTrue();
  });

  testWidgets("photos are grouped under the day they were sent", (t) async {
    await open(
      t,
      (room) => [
        _event(room, "old", "image/jpeg", time: DateTime(2024, 3, 9, 8)),
        _event(room, "noon", "image/jpeg", time: DateTime(2024, 3, 10, 12)),
        _event(room, "night", "image/jpeg", time: DateTime(2024, 3, 10, 23)),
      ],
    );
    check(find.text("Sun, Mar 10, 2024")).findsOne();
    check(find.text("Sat, Mar 9, 2024")).findsOne();
    // The newer day is first, and its header is above its photos.
    final newer = t.getTopLeft(find.text("Sun, Mar 10, 2024")).dy;
    final older = t.getTopLeft(find.text("Sat, Mar 9, 2024")).dy;
    check(newer).isLessThan(older);
    final first = t.getTopLeft(find.byType(MediaView).first).dy;
    check(first).isGreaterThan(newer);
    check(first).isLessThan(older);
  });

  testWidgets("tiles are cropped squares in a tight grid", (t) async {
    await open(
      t,
      (room) => [
        for (var i = 0; i < 5; i++) _event(room, "p$i", "image/jpeg"),
      ],
    );
    final sizes = t
        .widgetList<MediaView>(find.byType(MediaView))
        .map((w) => t.getSize(find.byWidget(w)))
        .toList();
    for (final s in sizes) {
      check(s.width).isCloseTo(s.height, .01);
      check(s.width).isLessThan(200);
    }
    // More than one to a row.
    final a = t.getTopLeft(find.byType(MediaView).at(0));
    final b = t.getTopLeft(find.byType(MediaView).at(1));
    check(a.dy).equals(b.dy);
    check(b.dx - a.dx - sizes.first.width).isLessOrEqual(4);
  });

  testWidgets("a video tile shows its length", (t) async {
    await open(t, (room) => [_event(room, "clip", "video/mp4", seconds: 75)]);
    check(find.text("1 video")).findsOne();
    check(find.text("1:15")).findsOne();
  });

  testWidgets("a tile opens the chat's viewer, without Reply or React", (
    t,
  ) async {
    await open(
      t,
      (room) => [
        _event(room, "camera", "image/jpeg"),
        _event(room, "brick", "image/jpeg"),
      ],
    );
    await t.tap(find.byType(MediaView).first, warnIfMissed: false);
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    final box = t.widget<Lightbox>(find.byType(Lightbox));
    // Oldest first, as in the chat, opened on the tapped photo.
    check(box.items.map((e) => e.id).toList()).deepEquals(["camera", "brick"]);
    check(box.initial).equals(1);
    check(find.text("Save")).findsOne();
    check(find.text("Reply")).findsNothing();
    check(find.text("React")).findsNothing();
  });

  testWidgets("no media says so instead of an empty grid", (t) async {
    await open(t, (room) => [_event(room, "file", "application/pdf")]);
    check(find.text("No photos or videos")).findsOne();
    check(find.byType(MediaView)).findsNothing();
  });

  test("day headers read like a photo library", () {
    final now = DateTime(2026, 12, 23, 9);
    check(photoDayLabel(DateTime(2026, 12, 23, 1), now)).equals("Today");
    check(
      photoDayLabel(DateTime(2026, 12, 22, 23), now),
    ).equals("Yesterday");
    check(
      photoDayLabel(DateTime(2026, 12, 3), now),
    ).equals("Thu, Dec 3");
    check(
      photoDayLabel(DateTime(2025, 12, 3), now),
    ).equals("Wed, Dec 3, 2025");
  });
}
