import "dart:async";
import "dart:convert";
import "dart:io";

import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_parts.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/photo_stack.dart";
import "package:loom_ui_shell/src/features/media/presentation/attachment_row.dart";
import "package:loom_ui_shell/src/features/media/presentation/lightbox.dart";
import "package:loom_ui_shell/src/features/media/presentation/shared_media.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

import "player_fake.dart";

/// A 1×1 PNG.
final Uint8List _png = base64Decode(
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA"
  "60e6kgAAAABJRU5ErkJggg==",
);

/// Serves a file, its thumbnail and photos, and records what was asked for.
/// A server that scales nothing has no thumbnail for the source "bare".
class _Files extends MockLoom {
  final asked = <(String, int?)>[];
  @override
  Future<List<int>> mediaBytes({
    required String source,
    int? width,
    int? height,
    Completer<void>? cancellation,
  }) async {
    asked.add((source, width));
    if (source == "report") return "the whole report".codeUnits;
    if (source == "bare" && width != null) {
      throw Exception(
        "media: too large, with nothing to load in place of a thumbnail",
      );
    }
    return _png;
  }
}

Event _event(
  String room,
  MediaInfo media, {
  String? id,
  String kind = "text",
}) => Event(
  id: id ?? media.source,
  roomId: room,
  eventId: id ?? media.source,
  body: media.filename,
  kind: kind,
  time: DateTime(2026),
  delivery: Delivery.received,
  media: media,
  sender: "@quill:example.org",
  readers: [],
  reactions: {},
  myReactions: {},
  tapbacks: {},
);

void main() {
  late _Files session;
  late Contact person;
  String? saved;

  /// Shows [media] in a chat, or in its shared media page.
  Future<void> show(
    WidgetTester t,
    List<MediaInfo> media, {
    bool shared = false,
    String kind = "text",
  }) async {
    for (final channel in [
      "com.llfbandit.record/messages",
      "plugins.flutter.io/file_selector",
    ]) {
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel(channel),
        (call) async {
          if (call.method != "getSavePath") return null;
          final Directory dir = Directory.systemTemp.createTempSync("loom-56");
          addTearDown(() => dir.deleteSync(recursive: true));
          final args = call.arguments as Map;
          return saved = "${dir.path}/${args["suggestedName"]}";
        },
      );
    }
    saved = null;
    session = _Files();
    person = session.book.contacts.firstWhere((p) => p.id == "ines");
    final String room = person.routes.first.roomId;
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          // The preview's own shared photos would take the place of these.
          if (shared)
            accountProvider.overrideWithBuild((_, _) => session)
          else
            ...previewOverrides(session),
          mergedConversationProvider(session, person.id).overrideWithValue(
            AsyncData(
              [for (final m in media) _event(room, m, kind: kind)].toIList(),
            ),
          ),
        ],
        child: MaterialApp(
          home: shared
              ? SharedMediaPage(person)
              : Conversation(person: person, initialRoom: room),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  // #56: this opened a second photo viewer, which couldn't show it.
  testWidgets("tapping a file with a thumbnail saves the file", (t) async {
    await show(t, [
      const MediaInfo(
        source: "report",
        filename: "tides.pdf",
        mimetype: "application/pdf",
        thumbnail: "cover",
      ),
    ]);
    check(session.asked.map((a) => a.$1)).contains("cover");
    check(session.asked.map((a) => a.$1).contains("report")).isFalse();
    await t.tap(find.byType(FileRow));
    const whole = "the whole report";
    bool done() {
      if (saved == null) return false;
      final file = File(saved!);
      return file.existsSync() && file.readAsStringSync() == whole;
    }

    // Real files take as long as the machine needs.
    for (var i = 0; i < 1000 && !done(); i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await t.pump();
    }
    await t.pumpAndSettle();
    // The original, not a resized copy, and nothing opens over the chat.
    check(session.asked).contains(("report", null));
    check(File(saved!).readAsStringSync()).equals(whole);
    check(find.byType(FileRow)).findsOne();
    check(find.byType(Lightbox)).findsNothing();
  });

  testWidgets("a file is a row with its name, type and size", (t) async {
    await show(t, [
      MediaInfo(
        source: "report",
        filename: "tides.pdf",
        mimetype: "application/pdf",
        size: BigInt.from(3 << 19),
        caption: "For the harbour walk",
      ),
    ]);
    check(find.text("tides.pdf")).findsOne();
    check(find.text("PDF · 1.5 MB")).findsOne();
    check(
      t.getRect(find.textContaining("harbour walk", findRichText: true)).bottom,
    ).isLessThan(t.getRect(find.byType(FileRow)).top);
  });

  const pictures = {
    "a photo": MediaInfo(
      source: "photo",
      filename: "tide.png",
      mimetype: "image/png",
    ),
    "a photo without a thumbnail": MediaInfo(
      source: "bare",
      filename: "tide.png",
      mimetype: "image/png",
    ),
    "a video": MediaInfo(
      source: "clip",
      filename: "tide.mp4",
      mimetype: "video/mp4",
      thumbnail: "poster",
    ),
    "a video without a thumbnail": MediaInfo(
      source: "clip",
      filename: "tide.mp4",
      mimetype: "video/mp4",
    ),
  };
  for (final MapEntry(key: what, value: media) in pictures.entries) {
    for (final shared in [false, true]) {
      testWidgets(
        "$what opens the viewer from ${shared ? "shared media" : "the "
                  "chat"}",
        (t) async {
          FakePlayer();
          await show(t, [media], shared: shared);
          await t.tap(find.byType(MediaView), warnIfMissed: false);
          await t.pump();
          await t.pump(const Duration(milliseconds: 400));
          check(find.byType(Lightbox)).findsOne();
          check(saved).isNull();
          await t.pumpWidget(const SizedBox());
        },
      );
    }
  }

  // Matrix lets a sender leave the type out.
  for (final kind in ["image", "video"]) {
    for (final String? type in [null, "application/octet-stream"]) {
      testWidgets("a thumbnail sent as $kind of type $type opens the viewer", (
        t,
      ) async {
        FakePlayer();
        await show(t, [
          pictures["a photo"]!,
          MediaInfo(
            source: "untyped",
            filename: "tide",
            mimetype: type,
            thumbnail: "poster",
          ),
        ], kind: kind);
        await t.tap(
          find.byWidgetPredicate(
            (w) => w is MediaView && w.media.source == "untyped",
          ),
        );
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
        final Lightbox box = t.widget<Lightbox>(find.byType(Lightbox));
        check(box.items[box.initial].id).equals("untyped");
        // A photo zooms; a video plays.
        check(find.byType(InteractiveViewer).evaluate().isNotEmpty)
            .equals(kind == "image");
        check(saved).isNull();
        await t.pumpWidget(const SizedBox());
      });
    }
  }

  testWidgets("a stack opens the viewer on a photo without a thumbnail", (
    t,
  ) async {
    await show(t, [pictures["a photo"]!, pictures.values.elementAt(1)]);
    check(find.byType(PhotoStack)).findsOne();
    await t.tap(find.byType(MediaView).last);
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    final Lightbox box = t.widget<Lightbox>(find.byType(Lightbox));
    check(box.items[box.initial].id).equals("bare");
  });
}
