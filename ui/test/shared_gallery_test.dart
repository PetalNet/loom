import "dart:async";

import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_parts.dart";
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

void main() {
  testWidgets("live gallery uses loaded image messages, newest first", (
    t,
  ) async {
    final session = _Session();
    final person = session.book.contacts.first;
    Event event(String id, String mime) => (
      id: id,
      roomId: person.routes.first.roomId,
      eventId: id,
      body: id,
      time: DateTime(2026),
      delivery: Delivery.received,
      uploadPercent: null,
      readAt: null,
      media: MediaInfo(source: id, filename: id, mimetype: mime),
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
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          mergedConversationProvider(session, person.id).overrideWithValue(
            AsyncData(
              [
                event("camera", "image/jpeg"),
                event("file", "application/pdf"),
                event("brick", "image/jpeg"),
              ].lock,
            ),
          ),
        ],
        child: MaterialApp(home: SharedMediaPage(person, session)),
      ),
    );
    check(find.text("2 photos")).findsOne();
    check(
      t
          .widgetList<MediaView>(find.byType(MediaView))
          .map((e) => e.media.source)
          .toList(),
    ).deepEquals(["brick", "camera"]);
  });
}
