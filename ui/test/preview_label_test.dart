import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/components/preview_label.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_parts.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/inbox_page.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

void main() {
  // #238: a sticker's image often has no type, and is never a "File".
  test("a sticker is called a sticker in the reply bar and in a quote", () {
    const bare = MediaInfo(source: "s", filename: "");
    const typed = MediaInfo(source: "s", filename: "", mimetype: "image/png");
    const ({IconData icon, String text}) sticker = (
      icon: Symbols.sticker_rounded,
      text: "Sticker",
    );
    for (final media in [bare, typed]) {
      check(mediaPreview(media, sticker: true)).equals(sticker);
      check(
        quotePreview(
          ReplyQuote(eventId: r"$s", body: "Sticker", media: media),
          (body) => body,
        ),
      ).equals(sticker);
    }
    check(previewPresentation("Sticker")).equals(sticker);
    // A photo quoted with its image is still a photo.
    check(
      quotePreview(
        const ReplyQuote(eventId: r"$p", body: "Photo", media: typed),
        (body) => body,
      ).text,
    ).equals("Photo");
    check(
      quotePreview(
        const ReplyQuote(eventId: r"$t", body: "On my way"),
        (b) => b,
      ),
    ).equals((icon: null, text: "On my way"));
  });

  test("mediaPreview returns Material Symbols icons and plain labels", () {
    final PreviewPresentation photo = mediaPreview(
      const MediaInfo(
        source: "s",
        filename: "IMG_1.jpg",
        mimetype: "image/jpeg",
      ),
    );
    check(photo.icon).equals(Symbols.photo_rounded);
    check(photo.text).equals("Photo");

    final PreviewPresentation captioned = mediaPreview(
      const MediaInfo(
        source: "s",
        filename: "IMG_1.jpg",
        mimetype: "image/jpeg",
        caption: "Sunset",
      ),
    );
    check(captioned.icon).equals(Symbols.photo_rounded);
    check(captioned.text).equals("Sunset");

    final PreviewPresentation video = mediaPreview(
      const MediaInfo(source: "s", filename: "clip.mp4", mimetype: "video/mp4"),
    );
    check(video.icon).equals(Symbols.videocam_rounded);
    check(video.text).equals("Video");

    final PreviewPresentation audio = mediaPreview(
      MediaInfo(
        source: "s",
        filename: "voice.m4a",
        mimetype: "audio/mp4",
        durationMs: BigInt.from(4000),
      ),
    );
    check(audio.icon).equals(Symbols.mic_rounded);
    check(audio.text).equals("Voice message");

    final PreviewPresentation file = mediaPreview(
      const MediaInfo(
        source: "s",
        filename: "notes.pdf",
        mimetype: "application/pdf",
      ),
    );
    check(file.icon).equals(Symbols.attach_file_rounded);
    check(file.text).equals("notes.pdf");

    final PreviewPresentation unnamedFile = mediaPreview(
      const MediaInfo(source: "s", filename: ""),
    );
    check(unnamedFile.icon).equals(Symbols.attach_file_rounded);
    check(unnamedFile.text).equals("File");
  });

  test("previewPresentation maps plain labels to icons without emojis", () {
    for (final (raw, expectedIcon, expectedText) in [
      ("Photo", Symbols.photo_rounded, "Photo"),
      ("Video", Symbols.videocam_rounded, "Video"),
      ("Voice message", Symbols.mic_rounded, "Voice message"),
      ("Audio", Symbols.mic_rounded, "Voice message"),
      ("File", Symbols.attach_file_rounded, "File"),
      (
        "Attachment unavailable",
        Symbols.attach_file_rounded,
        "Attachment unavailable",
      ),
      (
        "Attachments unavailable",
        Symbols.attach_file_rounded,
        "Attachments unavailable",
      ),
      ("Location", Symbols.location_on_rounded, "Location"),
      ("Unable to decrypt", Symbols.lock_rounded, "Unable to decrypt"),
      ("Hello world", null, "Hello world"),
    ]) {
      final PreviewPresentation result = previewPresentation(raw);
      check(result.icon).equals(expectedIcon);
      check(result.text).equals(expectedText);
    }
  });

  testWidgets(
    "ReplyQuoteView shows Material Symbols icons for non-thumbnail media",
    (tester) async {
      Future<void> pumpQuote(ReplyQuote quote) => tester.pumpWidget(
        ProviderScope(
          overrides: [accountProvider.overrideWithBuild((_, _) => MockLoom())],
          child: MaterialApp(
            home: Scaffold(
              body: ReplyQuoteView(quote: quote, name: "Ava", hue: Colors.blue),
            ),
          ),
        ),
      );

      await pumpQuote(
        ReplyQuote(
          eventId: r"$voice",
          body: "Voice message",
          media: MediaInfo(
            source: "s",
            filename: "voice.m4a",
            mimetype: "audio/mp4",
            durationMs: BigInt.from(2500),
          ),
        ),
      );
      check(find.byIcon(Symbols.mic_rounded)).findsOne();
      check(find.text("Voice message")).findsOne();

      await pumpQuote(
        const ReplyQuote(
          eventId: r"$file",
          body: "budget.pdf",
          media: MediaInfo(
            source: "s",
            filename: "budget.pdf",
            mimetype: "application/pdf",
          ),
        ),
      );
      check(find.byIcon(Symbols.attach_file_rounded)).findsOne();
      check(find.text("budget.pdf")).findsOne();

      await pumpQuote(const ReplyQuote(eventId: r"$loc", body: "Location"));
      check(find.byIcon(Symbols.location_on_rounded)).findsOne();
      check(find.text("Location")).findsOne();
    },
  );

  testWidgets("Inbox row renders Material Symbols icon for media preview", (
    tester,
  ) async {
    final session = _PreviewMock();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: const MaterialApp(home: Inbox()),
      ),
    );
    await tester.pumpAndSettle();
    check(find.byIcon(Symbols.photo_rounded)).findsOne();
    check(find.text("Photo", findRichText: true)).findsOne();
    check(find.byIcon(Symbols.mic_rounded)).findsOne();
    check(find.text("Voice message", findRichText: true)).findsOne();
  });
}

class _PreviewMock extends MockLoom {
  @override
  Stream<List<RoomSummary>> rooms() => Stream.value([
    RoomSummary(
      id: "!photo:example.org",
      name: "Sam",
      encrypted: true,
      unread: BigInt.zero,
      lastSender: "@sam:example.org",
      lastMessage: "Photo",
      lastTs: BigInt.from(DateTime(2026, 12, 20, 12).millisecondsSinceEpoch),
      lastRead: false,
      previewSettled: true,
      network: "matrix",
      dmIdentifiers: const [],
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
      faces: const [],
      reactions: true,
    ),
    RoomSummary(
      id: "!voice:example.org",
      name: "Alex",
      encrypted: true,
      unread: BigInt.zero,
      lastSender: "@alex:example.org",
      lastMessage: "Voice message",
      lastTs: BigInt.from(DateTime(2026, 12, 20, 11).millisecondsSinceEpoch),
      lastRead: false,
      previewSettled: true,
      network: "matrix",
      dmIdentifiers: const [],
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
      faces: const [],
      reactions: true,
    ),
  ]);
}
