import "dart:async";

import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:image_picker/image_picker.dart" show XFile;
import "package:loom_ui_shell/src/features/conversation/application/chat.dart";
import "package:loom_ui_shell/src/features/conversation/application/composer.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/thread_header.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/thread_summary.dart";
import "package:loom_ui_shell/src/features/media/data/media_drafts.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:material_ui/material_ui.dart";
import "package:riverpod_annotation/experimental/scope.dart";
import "package:shared_preferences/shared_preferences.dart";

import "chat_scope.dart";

// What is written and staged in a thread, on a login that keeps such things on
// the device (#236).
const _room = "!theo-matrix:example.org";

class _Loom extends MockLoom {
  @override
  bool get storesOnDevice => true;

  /// The answer to each file or text sent to a thread.
  final answers = <Completer<void>>[];

  @override
  MockThread inThread(String root) => _Thread(this, root);
}

class _Thread extends MockThread {
  const new(_Loom super.loom, super.root);

  Future<void> _answer() {
    final answer = Completer<void>();
    (loom as _Loom).answers.add(answer);
    return answer.future;
  }

  @override
  Future<void> sendText({required String roomId, required String body}) =>
      _answer();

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
  }) => _answer();
}

XFile _pdf(String name) => XFile.fromData(
  Uint8List(8),
  path: name,
  name: name,
  mimeType: "application/pdf",
);

@Dependencies([Composer, currentChat, shownTimeline])
void main() {
  late Map<Object?, Uint8List> kept;
  late SharedPreferences prefs;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    kept = {};
  });

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(milliseconds: 500));
    }
  }

  @Dependencies([Composer])
  Composer composer(WidgetTester t) =>
      chatContainer(t).read(composerProvider.notifier);
  @Dependencies([Composer])
  List<(String, String)> staged(WidgetTester t) => [
    for (final f in composer(t).staged()) (f.file.name, f.caption),
  ];
  String field(WidgetTester t) =>
      t.widget<EditableText>(find.byType(EditableText)).controller.text;

  /// Opens the chat, afresh, on [loom].
  Future<void> chat(WidgetTester t, _Loom loom) async {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel("dev.petalnet.loom/media_drafts"),
      (call) async {
        if (call.method == "load") return kept[call.arguments];
        final [Object? key, Object? data] = call.arguments as List<Object?>;
        data == null ? kept.remove(key) : kept[key] = data as Uint8List;
        return null;
      },
    );
    await t.pumpWidget(const SizedBox());
    await settle(t);
    MediaDrafts.reset();
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          ...previewOverrides(loom),
          deviceSettingsProvider.overrideWithValue(prefs),
        ],
        child: MaterialApp(
          home: Conversation(
            person: loom.book.contacts.firstWhere((p) => p.id == "theo"),
            initialRoom: _room,
          ),
        ),
      ),
    );
    await settle(t);
  }

  @Dependencies([currentChat, shownTimeline])
  Future<void> thread(WidgetTester t) async {
    await t.tap(
      find.descendant(
        of: find.byType(ThreadSummaryPill),
        matching: find.text("1 reply"),
      ),
    );
    await settle(t);
    check(find.byType(ThreadHeader)).findsOne();
  }

  @Dependencies([currentChat, shownTimeline])
  Future<void> back(WidgetTester t) async {
    await t.pageBack();
    await settle(t);
    check(find.byType(ThreadHeader)).findsNothing();
  }

  _Loom seed() {
    final loom = _Loom();
    final String root = loom.post(_room, "Where do we eat?", own: false);
    loom.post(_room, "Noodles", thread: root, own: false);
    return loom;
  }

  testWidgets("files staged in a chat and in its thread stay apart", (t) async {
    final _Loom loom = seed();
    await chat(t, loom);
    composer(t).addPhotos([_pdf("chat.pdf")]);
    await t.enterText(find.byType(EditableText), "For all");
    await settle(t);
    await thread(t);
    check(staged(t)).isEmpty();
    composer(t).addPhotos([_pdf("thread.pdf")]);
    await t.enterText(find.byType(EditableText), "For the thread");
    await settle(t);
    await back(t);
    check(staged(t)).deepEquals([("chat.pdf", "For all")]);
    // The app is closed, and both are opened again.
    await chat(t, loom);
    check(staged(t)).deepEquals([("chat.pdf", "For all")]);
    await thread(t);
    check(staged(t)).deepEquals([("thread.pdf", "For the thread")]);
  });

  for (final file in [true, false]) {
    testWidgets("${file ? "a file" : "a text"} that fails after its thread "
        "closed comes back there, once", (t) async {
      final _Loom loom = seed();
      await chat(t, loom);
      await thread(t);
      if (file) composer(t).addPhotos([_pdf("menu.pdf")]);
      await t.enterText(find.byType(EditableText), "This one");
      await settle(t);
      await t.tap(find.byTooltip("Send message"));
      await settle(t);
      check(loom.answers).length.equals(1);
      await back(t);
      loom.answers.single.completeError(StateError("offline"));
      await settle(t);
      // Not in the chat.
      check(field(t)).isEmpty();
      check(staged(t)).isEmpty();
      for (var i = 0; i < 2; i++) {
        await thread(t);
        check(field(t)).equals("This one");
        check(staged(t)).deepEquals([if (file) ("menu.pdf", "This one")]);
        await back(t);
      }
      // Nor is it in what the app starts with again.
      await chat(t, loom);
      check(field(t)).isEmpty();
      check(staged(t)).isEmpty();
      await thread(t);
      check(field(t)).equals("This one");
      check(staged(t)).deepEquals([if (file) ("menu.pdf", "This one")]);
    });
  }
}
