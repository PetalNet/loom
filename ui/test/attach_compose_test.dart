import "dart:async";
import "dart:convert";
import "dart:io";

import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:image_picker/image_picker.dart" show XFile;
import "package:loom_ui_shell/src/features/composer/presentation/attach_panel.dart";
import "package:loom_ui_shell/src/features/composer/presentation/mentions.dart";
import "package:loom_ui_shell/src/features/conversation/application/composer.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/chat_controls.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart"
    show Contact, Delivery, Event, MediaInfo, MediaThumbnail;
import "package:material_ui/material_ui.dart";
import "package:riverpod_annotation/experimental/scope.dart";

import "chat_scope.dart";

/// Records media sends instead of refusing them like the preview does.
class _Sends extends MockLoom {
  final sent = <(String, String?)>[];
  final attempts = <(String, String?)>[];
  final failOnce = <String>{};
  final replies = <(String, String?)>[];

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
    attempts.add((filename, caption));
    if (failOnce.remove(filename)) throw StateError("Upload failed");
    sent.add((filename, caption));
    replies.add((filename, replyTo));
  }
}

/// A real 1×1 PNG, so thumbnails and the send path can decode it.
final Uint8List _png = base64Decode(
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==",
);

@Dependencies([Composer, chatControls])
void main() {
  testWidgets("three picks stage in the composer; one dropped, two sent", (
    t,
  ) async {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel("com.llfbandit.record/messages"),
      (_) async => null,
    );
    final session = _Sends();
    final Contact person = session.book.contacts.firstWhere(
      (p) => p.id == "ines",
    );
    final Directory? dir = await t.runAsync(
      () => Directory.systemTemp.createTemp(),
    );
    addTearDown(() => dir!.deleteSync(recursive: true));
    final List<XFile> files = [
      for (final name in ["a.png", "b.png", "c.png"])
        XFile(
          (File("${dir!.path}/$name")..writeAsBytesSync(_png)).path,
          name: name,
          mimeType: "image/png",
        ),
    ];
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
          home: Conversation(
            person: person,
            initialRoom: person.routes.first.roomId,
          ),
        ),
      ),
    );
    await t.pump();
    // The same entry point Browse, the camera, paste and drop use.
    chatContainer(t).read(composerProvider.notifier).addPhotos(files);
    // The row opens over a moment (#390).
    await t.pump();
    await t.pump(const Duration(milliseconds: 200));
    final Finder staged = find.byType(StagedPicks);
    check(staged).findsOne();
    for (final name in ["a.png", "b.png", "c.png"]) {
      check(find.byTooltip("Remove $name")).findsOne();
    }
    check(find.text("Add a caption")).findsOne();

    await t.tap(find.byTooltip("Remove b.png"));
    await t.pump();
    check(find.byTooltip("Remove b.png")).findsNothing();
    check(find.byTooltip("Remove a.png")).findsOne();
    check(find.byTooltip("Remove c.png")).findsOne();

    await t.enterText(find.byType(TextField), "trip");
    await t.tap(find.byTooltip("Send message"));
    for (var i = 0; i < 20 && session.sent.length < 2; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await t.pump();
    }
    // The caption rides on the first photo only.
    check(session.sent).deepEquals([("a.png", "trip"), ("c.png", null)]);
    // The row closes over a moment (#390).
    await t.pump();
    await t.pump(const Duration(milliseconds: 200));
    check(staged).findsNothing();
  });

  testWidgets(
    "a failed upload keeps its caption and only that file retries after reorder",
    (t) async {
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel("com.llfbandit.record/messages"),
        (_) async => null,
      );
      final session = _Sends();
      session.failOnce.add("a.pdf");
      final Contact person = session.book.contacts.firstWhere(
        (p) => p.id == "ines",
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
            home: Conversation(
              person: person,
              initialRoom: person.routes.first.roomId,
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      chatContainer(t).read(composerProvider.notifier).addPhotos([
        for (final name in ["a.pdf", "b.pdf", "c.pdf"])
          XFile.fromData(
            Uint8List(1),
            path: name,
            name: name,
            mimeType: "application/pdf",
          ),
      ]);
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), "First");
      await t.tap(find.byTooltip("Review attachments"));
      await t.pumpAndSettle();
      final Finder captions = find.descendant(
        of: find.byType(ReorderableListView),
        matching: find.byType(TextField),
      );
      await t.enterText(captions.at(1), "Second");
      await t.enterText(captions.at(2), "Third");
      await t.tap(find.byTooltip("Move b.pdf up"));
      await t.pumpAndSettle();
      await t.tap(find.text("Done"));
      await t.pumpAndSettle();

      await t.tap(find.byTooltip("Send message"));
      await t.pumpAndSettle();
      const first = ("a.pdf", "First");
      const second = ("b.pdf", "Second");
      const third = ("c.pdf", "Third");
      check(session.attempts).deepEquals([second, first, third]);
      check(session.sent).deepEquals([second, third]);
      check(t.widget<TextField>(find.byType(TextField)).controller!.text)
          .equals("First");
      check(
        t.widget<StagedPicks>(find.byType(StagedPicks)).picks.single.file.name,
      ).equals("a.pdf");

      final Finder retry = find.text("Retry failed attachments");
      await t.tap(retry);
      await t.pumpAndSettle();
      check(session.attempts).deepEquals([second, first, third, first]);
      check(session.sent).deepEquals([second, third, first]);
      check(retry).findsNothing();
      check(find.byType(StagedPicks)).findsNothing();
    },
  );

  // #328: a pick that can't be read before its upload said only
  // "Attachment not sent."; the console now says which file and why.
  testWidgets("a pick that can't be read logs its name and error", (t) async {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel("com.llfbandit.record/messages"),
      (_) async => null,
    );
    final session = _Sends();
    final Contact person = session.book.contacts.firstWhere(
      (p) => p.id == "ines",
    );
    final printed = <String>[];
    await runZoned(
      () async {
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
              home: Conversation(
                person: person,
                initialRoom: person.routes.first.roomId,
              ),
            ),
          ),
        );
        await t.pump();
        final Directory? dir = await t.runAsync(
          () => Directory.systemTemp.createTemp(),
        );
        final file = File("${dir!.path}/gone.png")..writeAsBytesSync(_png);
        chatContainer(t).read(composerProvider.notifier).addPhotos([
          XFile(file.path, name: "gone.png", mimeType: "image/png"),
        ]);
        await t.pump();
        // Gone between picking and sending.
        dir.deleteSync(recursive: true);
        await t.tap(find.byTooltip("Send message"));
        for (var i = 0; i < 20 && printed.isEmpty; i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await t.pump();
        }
      },
      zoneSpecification: ZoneSpecification(
        print: (_, _, _, line) => printed.add(line),
      ),
    );
    check(session.sent).isEmpty();
    check(find.text("Attachment not sent.")).findsOne();
    check(printed.join("\n"))
      ..contains("Attachment not read: gone.png (image/png)")
      ..contains("PathNotFoundException");
  });

  Future<void> open(WidgetTester t, _Sends session) async {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel("com.llfbandit.record/messages"),
      (_) async => null,
    );
    final Contact person = session.book.contacts.firstWhere(
      (p) => p.id == "ines",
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
          home: Conversation(
            person: person,
            initialRoom: person.routes.first.roomId,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  XFile pdf(String name) => XFile.fromData(
    Uint8List(1),
    path: name,
    name: name,
    mimeType: "application/pdf",
  );

  String bar(WidgetTester t) =>
      t.widget<TextField>(find.byType(TextField)).controller!.text;

  testWidgets("dropping the first pick keeps the caption typed", (t) async {
    final session = _Sends();
    await open(t, session);
    chatContainer(t)
        .read(composerProvider.notifier)
        .addPhotos([pdf("a.pdf"), pdf("b.pdf")]);
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), "trip");
    await t.tap(find.byTooltip("Remove a.pdf"));
    await t.pumpAndSettle();
    check(bar(t)).equals("trip");
    await t.tap(find.byTooltip("Remove b.pdf"));
    await t.pumpAndSettle();
    check(bar(t)).equals("trip");
  });

  testWidgets("the first file to go out answers the message quoted", (t) async {
    final session = _Sends()..failOnce.add("a.pdf");
    await open(t, session);
    final Composer composer = chatContainer(t).read(composerProvider.notifier)
      ..startReply(
        Event(
          id: "7",
          eventId: r"$asked",
          roomId: session.book.contacts
              .firstWhere((p) => p.id == "ines")
              .routes
              .first
              .roomId,
          body: "Got the tickets?",
          time: DateTime(2026),
          delivery: Delivery.received,
        ),
      );
    await t.pumpAndSettle();
    composer.addPhotos([pdf("a.pdf")]);
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("Send message"));
    await t.pumpAndSettle();
    // The failed file still answers it.
    check(session.sent).isEmpty();
    check(find.text("Got the tickets?")).findsOne();
    composer.addPhotos([pdf("b.pdf")]);
    await t.pumpAndSettle();
    await t.tap(find.text("Retry failed attachments"));
    await t.pumpAndSettle();
    check(session.replies).deepEquals([("a.pdf", r"$asked"), ("b.pdf", null)]);
    check(find.text("Got the tickets?")).findsNothing();
  });

  testWidgets("a mention in a caption goes out as a link to the person", (
    t,
  ) async {
    final session = _Sends();
    await open(t, session);
    final ProviderContainer chat = chatContainer(t);
    chat.read(composerProvider.notifier).addPhotos([pdf("a.pdf")]);
    await t.pumpAndSettle();
    final MentionController draft = chat.read(chatControlsProvider).text.draft;
    final String pill = draft.add((
      userId: "@ann:example.org",
      label: "Ann",
      avatar: null,
    ));
    await t.enterText(find.byType(TextField), "$pill look");
    await t.pump();
    await t.tap(find.byTooltip("Send message"));
    await t.pumpAndSettle();
    check(session.sent).deepEquals([
      ("a.pdf", "[Ann](https://matrix.to/#/@ann:example.org) look"),
    ]);
  });

  testWidgets("editing a photo edits its caption, not its file name", (
    t,
  ) async {
    final session = _Sends();
    await open(t, session);
    final Composer composer = chatContainer(t).read(composerProvider.notifier);
    for (final String? caption in [null, "Sunset"]) {
      composer.edit(
        Event(
          id: "photo",
          roomId: session.book.contacts
              .firstWhere((p) => p.id == "ines")
              .routes
              .first
              .roomId,
          body: caption ?? "IMG_1.jpg",
          time: DateTime(2026),
          delivery: Delivery.sent,
          media: MediaInfo(
            source: "camera",
            filename: "IMG_1.jpg",
            caption: caption,
          ),
        ),
      );
      await t.pumpAndSettle();
      check(bar(t)).equals(caption ?? "");
    }
  });

  testWidgets("nothing attaches to a message being edited", (t) async {
    final session = _Sends();
    await open(t, session);
    final Composer composer = chatContainer(t).read(composerProvider.notifier);
    final sent = Event(
      id: "mine",
      roomId: session.book.contacts
          .firstWhere((p) => p.id == "ines")
          .routes
          .first
          .roomId,
      body: "On my way",
      time: DateTime(2026),
      delivery: Delivery.sent,
    );
    composer.edit(sent);
    await t.pumpAndSettle();
    check(
      t
          .widget<IconButton>(
            find.ancestor(
              of: find.byTooltip("Attachments"),
              matching: find.byType(IconButton),
            ),
          )
          .onPressed,
    ).isNull();
    composer.togglePick(pdf("a.pdf"));
    await t.pumpAndSettle();
    check(find.byType(StagedPicks)).findsNothing();
    check(bar(t)).equals(sent.body);
  });
}
