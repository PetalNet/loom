import "dart:convert";

import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:image_picker/image_picker.dart" show XFile;
import "package:loom_ui_shell/src/features/composer/data/attachment_input.dart";
import "package:loom_ui_shell/src/features/composer/data/clipboard_image.dart";
import "package:loom_ui_shell/src/features/composer/data/pasted_image.dart";
import "package:loom_ui_shell/src/features/composer/presentation/attach_panel.dart";
import "package:loom_ui_shell/src/features/conversation/application/composer.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart"
    show Contact, Delivery, Event, MediaThumbnail;
import "package:material_ui/material_ui.dart";
import "package:riverpod_annotation/experimental/scope.dart";

import "chat_scope.dart";

/// A real 1×1 PNG so thumbnails and the send path can decode it.
final Uint8List _png = base64Decode(
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==",
);

/// Minimal JPEG header bytes for MIME sniffing checks.
final Uint8List _jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0x00]);

/// Minimal GIF89a header bytes for MIME sniffing checks.
final Uint8List _gif = Uint8List.fromList([
  0x47,
  0x49,
  0x46,
  0x38,
  0x39,
  0x61,
  0x01,
  0x00,
]);

/// Minimal WebP header bytes (`RIFF....WEBP`) for MIME sniffing checks.
final Uint8List _webp = Uint8List.fromList([
  0x52,
  0x49,
  0x46,
  0x46,
  0x04,
  0x00,
  0x00,
  0x00,
  0x57,
  0x45,
  0x42,
  0x50,
]);

/// Minimal HEIC ftyp header bytes.
final Uint8List _heic = Uint8List.fromList([
  0x00,
  0x00,
  0x00,
  0x18,
  0x66,
  0x74,
  0x79,
  0x70,
  0x68,
  0x65,
  0x69,
  0x63,
]);

/// Minimal AVIF ftyp header bytes.
final Uint8List _avif = Uint8List.fromList([
  0x00,
  0x00,
  0x00,
  0x18,
  0x66,
  0x74,
  0x79,
  0x70,
  0x61,
  0x76,
  0x69,
  0x66,
]);

class _RecordingSession extends MockLoom {
  final sent =
      <({String filename, String mimetype, String? caption, int size})>[];

  @override
  Future<void> sendMedia({
    required String roomId,
    required List<int> bytes,
    required String filename,
    required String mimetype,
    String? caption,
    int? width,
    int? height,
    int? durationMs,
    List<double>? waveform,
    MediaThumbnail? thumbnail,
    String? replyTo,
  }) async {
    sent.add((
      filename: filename,
      mimetype: mimetype,
      caption: caption,
      size: bytes.length,
    ));
  }
}

@Dependencies([Composer])
void main() {
  group("pasted image helpers", () {
    test("normalizes MIME types and aliases", () {
      check(normalizeMimeType("IMAGE/PNG; charset=binary")).equals("image/png");
      check(normalizeMimeType(" image/jpg ")).equals("image/jpeg");
      check(normalizeMimeType("image/x-png")).equals("image/png");
      check(normalizeMimeType("")).isNull();
      check(normalizeMimeType("   ")).isNull();
      check(normalizeMimeType(null)).isNull();
    });

    test("sniffs magic bytes for common image formats", () {
      check(sniffImageMime(_png)).equals("image/png");
      check(sniffImageMime(_jpeg)).equals("image/jpeg");
      check(sniffImageMime(_gif)).equals("image/gif");
      check(sniffImageMime(_webp)).equals("image/webp");
      check(sniffImageMime(_heic)).equals("image/heic");
      check(sniffImageMime(_avif)).equals("image/avif");
      check(sniffImageMime(Uint8List.fromList([0x42, 0x4D, 0x00])))
          .equals("image/bmp");
      check(sniffImageMime(Uint8List.fromList([1, 2, 3, 4]))).isNull();
    });

    test("resolves concrete, wildcard, and rejects unsupported MIME types", () {
      check(resolvePastedImageMime("image/png", _png)).equals("image/png");
      check(resolvePastedImageMime("image/jpg", _jpeg)).equals("image/jpeg");
      check(resolvePastedImageMime("image/*", _webp)).equals("image/webp");
      check(resolvePastedImageMime(null, _gif)).equals("image/gif");
      check(resolvePastedImageMime("image/*", Uint8List.fromList([1, 2, 3])))
          .isNull();
      check(resolvePastedImageMime("text/plain", _png)).isNull();
      check(resolvePastedImageMime("application/pdf", _png)).isNull();
      check(resolvePastedImageMime("video/mp4", _png)).isNull();
    });

    test("derives clean filenames from name, URI, or MIME type", () {
      check(pastedFileName(name: "photo.jpg", mimeType: "image/jpeg"))
          .equals("photo.jpg");
      check(pastedFileName(name: "screenshot", mimeType: "image/png"))
          .equals("screenshot.png");
      check(
        pastedFileName(name: "../../secret/cat.webp", mimeType: "image/webp"),
      ).equals("cat.webp");
      check(
        pastedFileName(
          uri: "content://com.example.kb/media/sticker.gif",
          mimeType: "image/gif",
        ),
      ).equals("sticker.gif");
      check(
        pastedFileName(
          uri: "content://com.example.kb/media/42",
          mimeType: "image/jpeg",
        ),
      ).equals("image.jpg");
      check(pastedFileName(name: "", mimeType: "image/png"))
          .equals("image.png");
      check(pastedFileName(name: "..", mimeType: "image/heic"))
          .equals("image.heic");
      check(pastedFileName(name: "")).equals("attachment");
    });

    test(
      "converts KeyboardInsertedContent and rejects empty/unsupported",
      () async {
        final XFile? ok = xFileFromInsertedContent(
          KeyboardInsertedContent(
            mimeType: "image/png",
            uri: "content://com.samsung.android.honeyboard/clip/shot.png",
            data: _png,
          ),
        );
        check(ok).isNotNull();
        check(ok!.name).equals("shot.png");
        check(ok.mimeType).equals("image/png");
        check(await ok.readAsBytes()).deepEquals(_png);

        check(
          xFileFromInsertedContent(
            const KeyboardInsertedContent(
              mimeType: "image/png",
              uri: "content://example/empty",
            ),
          ),
        ).isNull();
        check(
          xFileFromInsertedContent(
            KeyboardInsertedContent(
              mimeType: "image/png",
              uri: "content://example/zero",
              data: Uint8List(0),
            ),
          ),
        ).isNull();
        check(
          xFileFromInsertedContent(
            KeyboardInsertedContent(
              mimeType: "text/plain",
              uri: "content://example/note.txt",
              data: Uint8List.fromList(utf8.encode("hello")),
            ),
          ),
        ).isNull();
      },
    );

    test("selectTransferFiles prefers items, falls back to files, skips empty on paste", () {
      const ({String name, int size}) a = (name: "a.png", size: 120);
      const ({String name, int size}) b = (name: "b.png", size: 0);
      const ({String name, int size}) c = (name: "c.jpg", size: 64);

      // Paste with both items and files populated does not duplicate.
      check(
        selectTransferFiles<({String name, int size})>(
          items: [a],
          files: [a],
          sizeOf: (f) => f.size,
          skipEmpty: true,
        ),
      ).deepEquals([a]);

      // Paste where clipboardData.files is empty still takes items.
      check(
        selectTransferFiles<({String name, int size})>(
          items: [a, b, c],
          files: const [],
          sizeOf: (f) => f.size,
          skipEmpty: true,
        ),
      ).deepEquals([a, c]);

      // Fallback to files when items yields nothing.
      check(
        selectTransferFiles<({String name, int size})>(
          items: const [],
          files: [b, c],
          sizeOf: (f) => f.size,
          skipEmpty: true,
        ),
      ).deepEquals([c]);

      // Drop preserves 0-byte files.
      check(
        selectTransferFiles<({String name, int size})>(
          items: const [],
          files: [b],
          sizeOf: (f) => f.size,
          skipEmpty: false,
        ),
      ).deepEquals([b]);
    });
  });

  Future<void> openChat(
    WidgetTester t,
    _RecordingSession session, {
    Widget? beside,
  }) async {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel("com.llfbandit.record/messages"),
      (_) async => null,
    );
    final Contact person = session.book.contacts.firstWhere(
      (p) => p.id == "ines",
    );
    final Widget conversation = Conversation(
      person: person,
      initialRoom: person.routes.first.roomId,
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          ...previewOverrides(session),
          mergedConversationProvider(
            session,
            person.id,
          ).overrideWithValue(const AsyncData(IListConst([]))),
        ],
        child: MaterialApp(
          home: beside == null
              ? conversation
              : Row(
                  children: [
                    SizedBox(width: 240, child: beside),
                    Expanded(child: conversation),
                  ],
                ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  group("Android keyboard rich content insertion", () {
    testWidgets("stages pasted keyboard image and sends with caption", (
      t,
    ) async {
      final session = _RecordingSession();
      await openChat(t, session);

      final TextField field = t.widget(find.byType(TextField));
      final ContentInsertionConfiguration? config =
          field.contentInsertionConfiguration;
      check(config).isNotNull();
      check(config!.allowedMimeTypes)
        ..contains("image/png")
        ..contains("image/jpeg")
        ..contains("image/gif")
        ..contains("image/webp")
        ..contains("image/*");

      t
          .state<EditableTextState>(find.byType(EditableText))
          .insertContent(
            KeyboardInsertedContent(
              mimeType: "image/png",
              uri: "content://com.samsung.android.honeyboard/clip/100",
              data: _png,
            ),
          );
      await t.pumpAndSettle();

      check(find.byType(StagedPicks)).findsOne();
      check(find.byTooltip("Remove image.png")).findsOne();
      check(find.text("Add a caption")).findsOne();

      await t.enterText(find.byType(TextField), "From clipboard");
      await t.tap(find.byTooltip("Send message"));
      await t.pumpAndSettle();

      check(session.sent).deepEquals([
        (
          filename: "image.png",
          mimetype: "image/png",
          caption: "From clipboard",
          size: _png.length,
        ),
      ]);
      check(find.byType(StagedPicks)).findsNothing();
    });

    testWidgets("reports error on empty image data and ignores non-images", (
      t,
    ) async {
      final session = _RecordingSession();
      await openChat(t, session);

      final Composer composer = chatContainer(t).read(composerProvider.notifier)
        ..insertContent(
          KeyboardInsertedContent(
            mimeType: "text/plain",
            uri: "content://example/plain.txt",
            data: Uint8List.fromList(utf8.encode("text")),
          ),
        );
      await t.pumpAndSettle();
      check(find.byType(StagedPicks)).findsNothing();
      check(find.text("Could not paste this image.")).findsNothing();

      composer.insertContent(
        const KeyboardInsertedContent(
          mimeType: "image/png",
          uri: "content://example/missing",
        ),
      );
      await t.pumpAndSettle();
      check(find.byType(StagedPicks)).findsNothing();
      check(find.text("Could not paste this image.")).findsOne();
    });

    testWidgets("disables rich content insertion while editing a message", (
      t,
    ) async {
      final session = _RecordingSession();
      await openChat(t, session);

      final Composer composer = chatContainer(t).read(composerProvider.notifier)
        ..edit(
          Event(
            id: "edit-1",
            roomId: session.book.contacts
                .firstWhere((p) => p.id == "ines")
                .routes
                .first
                .roomId,
            body: "Original text",
            time: DateTime(2026),
            delivery: Delivery.sent,
          ),
        );
      await t.pumpAndSettle();

      final TextField field = t.widget(find.byType(TextField));
      check(field.contentInsertionConfiguration).isNull();

      composer.insertContent(
        KeyboardInsertedContent(
          mimeType: "image/png",
          uri: "content://example/shot.png",
          data: _png,
        ),
      );
      await t.pumpAndSettle();
      check(find.byType(StagedPicks)).findsNothing();
    });
  });

  group("Android system clipboard image paste", () {
    final android = TargetPlatformVariant.only(TargetPlatform.android);

    testWidgets(
      "context menu shows Paste for image-only clipboard and stages it",
      (t) async {
        t.binding.defaultBinaryMessenger
          ..setMockMethodCallHandler(
            clipboardImageChannel,
            (call) async => switch (call.method) {
              "hasImage" => true,
              "read" => [
                {"bytes": _png, "mime": "image/png", "name": "screenshot.png"},
              ],
              _ => null,
            },
          )
          ..setMockMethodCallHandler(
            SystemChannels.platform,
            (call) async => switch (call.method) {
              "Clipboard.hasStrings" => {"value": false},
              "Clipboard.getData" => null,
              _ => null,
            },
          );
        addTearDown(() {
          t.binding.defaultBinaryMessenger
            ..setMockMethodCallHandler(clipboardImageChannel, null)
            ..setMockMethodCallHandler(SystemChannels.platform, null);
        });

        final session = _RecordingSession();
        await openChat(t, session);

        final Finder field = find.byType(TextField);
        await t.tap(field);
        await t.pumpAndSettle();
        t.state<EditableTextState>(find.byType(EditableText)).showToolbar();
        await t.pumpAndSettle();

        check(find.text("Paste")).findsOne();
        await t.tap(find.text("Paste"));
        await t.pumpAndSettle();

        check(find.byType(StagedPicks)).findsOne();
        check(find.byTooltip("Remove screenshot.png")).findsOne();
      },
      variant: android,
    );

    testWidgets(
      "PasteTextIntent stages clipboard image or falls back to text paste",
      (t) async {
        List<Map<String, Object?>>? clipboardImages = [
          {"bytes": _png, "mime": "image/png", "name": null},
        ];
        t.binding.defaultBinaryMessenger
          ..setMockMethodCallHandler(
            clipboardImageChannel,
            (call) async => switch (call.method) {
              "hasImage" => clipboardImages != null,
              "read" => clipboardImages,
              _ => null,
            },
          )
          ..setMockMethodCallHandler(
            SystemChannels.platform,
            (call) async => switch (call.method) {
              "Clipboard.getData" => {"text": "plain text"},
              _ => null,
            },
          );
        addTearDown(() {
          t.binding.defaultBinaryMessenger
            ..setMockMethodCallHandler(clipboardImageChannel, null)
            ..setMockMethodCallHandler(SystemChannels.platform, null);
        });

        final session = _RecordingSession();
        await openChat(t, session);

        await t.tap(find.byType(TextField));
        await t.pumpAndSettle();
        final BuildContext editableContext = t.element(
          find.byType(EditableText),
        );
        Actions.invoke(
          editableContext,
          const PasteTextIntent(SelectionChangedCause.keyboard),
        );
        await t.pumpAndSettle();
        check(find.byType(StagedPicks)).findsOne();
        check(find.byTooltip("Remove image.png")).findsOne();

        // With no image on the clipboard, PasteTextIntent pastes plain text.
        clipboardImages = null;
        Actions.invoke(
          editableContext,
          const PasteTextIntent(SelectionChangedCause.keyboard),
        );
        await t.pumpAndSettle();
        check(t.widget<TextField>(find.byType(TextField)).controller!.text)
            .equals("plain text");
      },
      variant: android,
    );

    testWidgets("reports error when Android clipboard image fails to read", (
      t,
    ) async {
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        clipboardImageChannel,
        (call) async => switch (call.method) {
          "hasImage" => true,
          "read" => const <Object?>[],
          _ => null,
        },
      );
      addTearDown(() {
        t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          clipboardImageChannel,
          null,
        );
      });

      final session = _RecordingSession();
      await openChat(t, session);

      final bool handled = await chatContainer(t)
          .read(composerProvider.notifier)
          .pasteClipboardImage();
      await t.pumpAndSettle();
      check(handled).isTrue();
      check(find.byType(StagedPicks)).findsNothing();
      check(find.text("Could not paste this image.")).findsOne();
    }, variant: android);
  });

  group("Web paste attachment listener", () {
    testWidgets(
      "accepts paste with field focused or unfocused, but not in another text field",
      (t) async {
        final session = _RecordingSession();
        final otherFocus = FocusNode();
        addTearDown(otherFocus.dispose);
        await openChat(
          t,
          session,
          beside: Material(
            child: TextField(
              focusNode: otherFocus,
              decoration: const InputDecoration(hintText: "Search"),
            ),
          ),
        );

        check(attachmentListeners).length.equals(1);
        final AttachmentListener listener = attachmentListeners.single;

        // No text field focused: open chat still accepts pasted images.
        FocusManager.instance.primaryFocus?.unfocus();
        await t.pump();
        check(listener.accepts(null)).isTrue();

        // Another EditableText focused (e.g. sidebar search): do not hijack.
        otherFocus.requestFocus();
        await t.pump();
        check(listener.accepts(null)).isFalse();

        // Composer focused: accepts paste and stages image.
        await t.tap(find.widgetWithText(TextField, "Message"));
        await t.pump();
        check(listener.accepts(null)).isTrue();

        listener.onFiles([
          XFile.fromData(
            _png,
            name: "pasted.png",
            path: "pasted.png",
            mimeType: "image/png",
          ),
        ]);
        await t.pumpAndSettle();
        check(find.byType(StagedPicks)).findsOne();
        check(find.byTooltip("Remove pasted.png")).findsOne();
      },
    );
  });
}
