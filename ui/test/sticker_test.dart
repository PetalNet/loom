import "dart:async";
import "dart:convert";

import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart" hide expect;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_parts.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

const _source = '{"url":"mxc://example.test/wave"}';

/// Serves one pixel for the sticker and counts the requests.
class _Stickers extends MockLoom {
  int fetches = 0;
  @override
  Future<List<int>> mediaBytes({
    required String source,
    int? width,
    int? height,
    Completer<void>? cancellation,
  }) async {
    if (source != _source) {
      return await super.mediaBytes(
        source: source,
        width: width,
        height: height,
        cancellation: cancellation,
      );
    }
    fetches++;
    return base64Decode(
      "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=",
    );
  }
}

void main() {
  test("a sticker fits a 160 dp square and keeps its shape", () {
    MediaInfo sized(int? w, int? h) =>
        MediaInfo(source: _source, filename: "", width: w, height: h);
    check(MediaView.stickerSize(sized(null, null)))
        .equals(const Size(160, 160));
    check(MediaView.stickerSize(sized(512, 256))).equals(const Size(160, 80));
    check(MediaView.stickerSize(sized(256, 512))).equals(const Size(80, 160));
    check(MediaView.stickerSize(sized(0, 512))).equals(const Size(160, 160));
  });

  testWidgets("a sticker with no type or size is a bare image", (t) async {
    final s = _Stickers();
    var taps = 0;
    await t.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Center(
            child: MediaView(
              session: s,
              media: const MediaInfo(source: _source, filename: ""),
              sticker: true,
              label: "A cat waving",
              onTap: () => taps++,
            ),
          ),
        ),
      ),
    );
    // Its space is held before the image arrives.
    check(t.getSize(find.byType(MediaView))).equals(const Size(160, 160));
    await t.pump();
    check(t.getSize(find.byType(MediaView))).equals(const Size(160, 160));
    check(find.bySemanticsLabel("A cat waving")).findsOne();
    // No frame around a cut-out.
    check(
      find.descendant(
        of: find.byType(MediaView),
        matching: find.byType(ClipRRect),
      ),
    ).findsNothing();
    await t.tap(find.byType(Image));
    await t.pumpAndSettle();
    check(taps).equals(1);
    // Nothing opened over it.
    check(find.byType(MediaView)).findsOne();
    check(find.byType(AppBar)).findsNothing();
  });

  testWidgets("a sticker in a chat shows its image, not its alt text", (
    t,
  ) async {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel("com.llfbandit.record/messages"),
      (_) async => null,
    );
    final session = _Stickers();
    final person = session.book.contacts.firstWhere((p) => p.id == "ines");
    final room = person.routes.first.roomId;
    final Event sticker = (
      id: "sticker",
      roomId: room,
      eventId: "sticker",
      body: "A cat waving",
      time: DateTime(2026),
      delivery: Delivery.received,
      uploadPercent: null,
      readAt: null,
      media: const MediaInfo(source: _source, filename: ""),
      geo: null,
      html: null,
      reply: null,
      sender: "@sender:example.org",
      senderName: null,
      senderAvatar: null,
      kind: "sticker",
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
          ...previewOverrides(session),
          mergedConversationProvider(
            session,
            person.id,
          ).overrideWithValue(AsyncData([sticker].toIList())),
        ],
        child: MaterialApp(
          home: Conversation(
            session: session,
            person: person,
            initialRoom: room,
            tick: () {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    check(find.text("A cat waving")).findsNothing();
    final view = t.widget<MediaView>(find.byType(MediaView));
    check(view.sticker).isTrue();
    check(session.fetches).isGreaterThan(0);
    check(t.getSize(find.byType(MediaView))).equals(const Size(160, 160));
    // A tap shows its time like any message; there is no full-size view.
    await t.tap(find.byType(MediaView));
    await t.pumpAndSettle();
    check(find.byType(MediaView)).findsOne();
  });
}
