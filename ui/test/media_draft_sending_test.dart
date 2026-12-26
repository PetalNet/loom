import "dart:async";
import "dart:math";

import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:image_picker/image_picker.dart" show XFile;
import "package:loom_ui_shell/src/features/composer/application/room_drafts.dart";
import "package:loom_ui_shell/src/features/conversation/application/composer.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/media/data/media_drafts.dart";
import "package:loom_ui_shell/src/features/media/data/staged_drafts.dart";
import "package:loom_ui_shell/src/features/media/data/voice_recorder.dart";
import "package:loom_ui_shell/src/features/networks/chat_adapter.dart";
import "package:loom_ui_shell/src/features/networks/matrix_chat.dart";
import "package:loom_ui_shell/src/features/networks/registry.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:material_ui/material_ui.dart";
import "package:riverpod_annotation/experimental/scope.dart";
import "package:shared_preferences/shared_preferences.dart";

import "chat_scope.dart";

/// A phone's login whose uploads take until they are let through.
class _Uploads extends MockLoom {
  new([this._user = "@lena:example.org"]);
  final String _user;

  @override
  String userId() => _user;

  final started = <String>[];

  /// How long each file that was started plays, for a voice note.
  final lengths = <String, int?>{};

  /// Set to have each upload answered by itself, by its caption.
  Map<String, Completer<void>>? each;
  Completer<void> answer = Completer();

  @override
  bool get storesOnDevice => true;

  @override
  Future<void> sendText({required String roomId, required String body}) =>
      answer.future;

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
  }) {
    started.add(filename);
    lengths[filename] = durationMs;
    if (each case final each?) {
      final String id = caption ?? "";
      check(because: "$id is sent once", each.containsKey(id)).isFalse();
      return (each[id] = Completer()).future;
    }
    return answer.future;
  }
}

/// A network that shows a file at once and answers for it later.
class _Early extends MatrixAdapter {
  new(super.session, super.prefs);
  late final _early = _EarlyChat(session);
  @override
  ChatAdapter get chat => _early;
}

final class _EarlyChat extends MatrixChatAdapter {
  new(super.session);
  @override
  bool get showsBeforeConfirmed => true;
}

XFile _pdf(String name) => XFile.fromData(
  Uint8List(8),
  path: name,
  name: name,
  mimeType: "application/pdf",
);

@Dependencies([Composer])
void main() {
  late Map<String, Uint8List> kept;

  /// While set, saved drafts take this long to read.
  Completer<void>? slow;

  late SharedPreferences prefs;

  /// While true, nothing can be saved.
  late bool full;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    kept = {};
    slow = null;
    full = false;
    MediaDrafts.reset();
  });

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 500));
    }
  }

  NavigatorState navigator(WidgetTester t) =>
      t.state(find.byType(Navigator).first);

  /// Who can be signed in to instead.
  late _Uploads other;

  /// Starts the app on no chat, with what is [kept], and opens [network]'s.
  Future<(_Uploads, Widget)> run(
    WidgetTester t,
    Network network, {
    bool early = false,
  }) async {
    final Map<String, Uint8List> before = Map.of(kept);
    await t.pumpWidget(const SizedBox());
    await t.pump();
    kept = before;
    MediaDrafts.reset();
    t.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(
        const MethodChannel("com.llfbandit.record/messages"),
        (_) async => null,
      )
      ..setMockMethodCallHandler(
        const MethodChannel("dev.petalnet.loom/media_drafts"),
        (call) async {
          if (call.method == "load") {
            await slow?.future;
            return kept[call.arguments];
          }
          if (call.method == "discardAll") {
            kept.clear();
            return null;
          }
          if (full) throw PlatformException(code: "write_failed");
          final [Object? key, Object? data] = call.arguments as List<Object?>;
          data == null
              ? kept.remove(key)
              : kept[key! as String] = data as Uint8List;
          return null;
        },
      );
    final session = _Uploads();
    other = _Uploads("@milo:example.org");
    final Contact person = session.book.contacts.firstWhere(
      (p) => p.routes.first.network == network,
    );
    final page = Conversation(
      person: person,
      initialRoom: person.routes.first.roomId,
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          ...previewOverrides(session),
          deviceSettingsProvider.overrideWithValue(prefs),
          if (early)
            networkRegistryProvider.overrideWith(
              (ref, login) => NetworkRegistry([
                _Early(login, ref.watch(controlProvider(login))),
              ]),
            ),
          for (final login in [session, other])
            mergedConversationProvider(
              login,
              person.id,
            ).overrideWithValue(const AsyncData(IListConst([]))),
        ],
        child: const MaterialApp(home: SizedBox()),
      ),
    );
    navigator(t).push(MaterialPageRoute<void>(builder: (_) => page)).ignore();
    await settle(t);
    return (session, page);
  }

  @Dependencies([Composer])
  Composer composer(WidgetTester t) =>
      chatContainer(t).read(composerProvider.notifier);
  @Dependencies([Composer])
  List<(String, String)> staged(WidgetTester t) => [
    for (final f in composer(t).staged()) (f.file.name, f.caption),
  ];
  Future<void> leave(WidgetTester t, {bool toChat = false}) async {
    navigator(t).pop();
    await settle(t);
    check(find.byType(Conversation).evaluate()).length.equals(toChat ? 1 : 0);
  }

  Future<void> open(WidgetTester t, Widget page) async {
    navigator(t).push(MaterialPageRoute<void>(builder: (_) => page)).ignore();
    await settle(t);
  }

  @Dependencies([Composer])
  Future<void> upload(WidgetTester t) async {
    composer(t).addPhotos([_pdf("a.pdf")]);
    await t.enterText(find.byType(EditableText), "The lease");
    await settle(t);
    await t.tap(find.byTooltip("Send message"));
    await settle(t);
    check(chatContainer(t).read(composerProvider).uploading).isTrue();
  }

  testWidgets("what fails late never reaches another login", (t) async {
    final (_Uploads session, Widget page) = await run(t, Network.matrix);
    await t.enterText(find.byType(EditableText), "The lease");
    await settle(t);
    await t.tap(find.byTooltip("Send message"));
    await settle(t);
    ProviderScope.containerOf(navigator(t).context)
        .read(accountProvider.notifier)
        .replace(other);
    await settle(t);
    await open(t, page);
    session.answer.completeError(StateError("offline"));
    await settle(t);
    check(composer(t).staged()).isEmpty();
    check(t.widget<EditableText>(find.byType(EditableText)).controller.text)
        .equals("");
    check(chatContainer(t).read(composerProvider).error).isNull();
    await leave(t, toChat: true);
    check(t.widget<EditableText>(find.byType(EditableText)).controller.text)
        .equals("The lease");
  });

  testWidgets("what is sent after switching accounts isn't staged again", (
    t,
  ) async {
    final (_Uploads session, _) = await run(t, Network.matrix);
    await upload(t);
    await leave(t);
    check(kept).isNotEmpty();
    ProviderScope.containerOf(navigator(t).context)
        .read(accountProvider.notifier)
        .replace(other);
    await settle(t);
    session.answer.complete();
    await settle(t);
    check(kept).isEmpty();
  });

  testWidgets("a photo sent before can be staged and kept again", (t) async {
    final (_Uploads session, Widget page) = await run(t, Network.matrix);
    await upload(t);
    session.answer.complete();
    await settle(t);
    check(staged(t)).isEmpty();
    final XFile photo = chatContainer(t).read(composerProvider).library.first;
    composer(t).togglePick(photo);
    await t.enterText(find.byType(EditableText), "Signed");
    await settle(t);
    await leave(t);
    await open(t, page);
    check(staged(t)).deepEquals([("a.pdf", "Signed")]);
    await run(t, Network.matrix);
    check(staged(t)).deepEquals([("a.pdf", "Signed")]);
  });

  testWidgets("what is sent before the draft is read is saved", (t) async {
    final (_Uploads session, Widget page) = await run(t, Network.matrix);
    await leave(t);
    slow = Completer();
    await open(t, page);
    await upload(t);
    slow!.complete();
    slow = null;
    await settle(t);
    // The app is closed on it.
    await run(t, Network.matrix);
    check(staged(t)).deepEquals([("a.pdf", "The lease")]);
    check(session.started).deepEquals(["a.pdf"]);
  });

  for (final read in [false, true]) {
    testWidgets("what is sent before the draft is read comes back from a chat "
        "closed ${read ? "after" : "before"} that", (t) async {
      final (_Uploads session, Widget page) = await run(t, Network.matrix);
      await leave(t);
      final Completer<void> reading = slow = Completer();
      await open(t, page);
      await upload(t);
      if (!read) await leave(t);
      reading.complete();
      slow = null;
      await settle(t);
      if (read) await leave(t);
      session.answer.completeError(StateError("offline"));
      await settle(t);
      await open(t, page);
      check(staged(t)).deepEquals([("a.pdf", "The lease")]);
    });
  }

  testWidgets("two files of one name from two bars are both kept", (t) async {
    final (_, Widget page) = await run(t, Network.matrix);
    composer(t).addPhotos([_pdf("image.png")]);
    await settle(t);
    // The draft can't be read yet, so neither bar has the other's file.
    slow = Completer();
    await open(t, page);
    composer(t).addPhotos([_pdf("image.png")]);
    await settle(t);
    check(staged(t)).length.equals(1);
    await leave(t, toChat: true);
    slow!.complete();
    slow = null;
    await settle(t);
    check(staged(t)).length.equals(2);
    await run(t, Network.matrix);
    check(staged(t)).length.equals(2);
  });

  testWidgets("a voice note beside another file is one still", (t) async {
    final (_Uploads session, Widget page) = await run(t, Network.matrix);
    await leave(t);
    DraftItem item(String name, String mime, int? voiceMs) => (
      id: name,
      name: name,
      mime: mime,
      bytes: Uint8List(8),
      caption: "",
      voiceMs: voiceMs,
      voiceBars: voiceMs == null ? null : Uint8List.fromList([0, 255]),
    );
    // As both come back from a send that failed.
    await MediaDrafts.save(
      session.userId(),
      session.book.contacts
          .firstWhere((p) => p.routes.first.network == Network.matrix)
          .routes
          .first
          .roomId,
      [
        item("note.m4a", "audio/mp4", 4000),
        item("a.pdf", "application/pdf", null),
      ],
    );
    await open(t, page);
    check(staged(t)).deepEquals([("note.m4a", ""), ("a.pdf", "")]);
    // Saved again with a caption, and once more by the next start.
    await t.enterText(find.byType(EditableText), "The lease");
    await settle(t);
    await leave(t);
    final (_Uploads after, _) = await run(t, Network.matrix);
    check(staged(t)).deepEquals([("note.m4a", "The lease"), ("a.pdf", "")]);
    after.answer.complete();
    await t.tap(find.byTooltip("Send message"));
    await settle(t);
    check(after.lengths).deepEquals({"note.m4a": 4000, "a.pdf": null});
  });

  testWidgets("a recording that comes back beside a photo is one still", (
    t,
  ) async {
    final (_Uploads session, _) = await run(t, Network.matrix, early: true);
    composer(t).show(
      ComposerState(
        voice: VoiceDraft(
          file: XFile.fromData(
            Uint8List(8),
            path: "note.m4a",
            name: "note.m4a",
            mimeType: "audio/mp4",
          ),
          durationMs: 4000,
        ),
      ),
    );
    await settle(t);
    unawaited(composer(t).sendMedia((_) async => true));
    await settle(t);
    composer(t).addPhotos([_pdf("a.pdf")]);
    await settle(t);
    session.answer.completeError(StateError("offline"));
    await settle(t);
    check(staged(t)).deepEquals([("a.pdf", ""), ("note.m4a", "")]);
    final (_Uploads after, _) = await run(t, Network.matrix, early: true);
    after.answer.complete();
    await t.tap(find.byTooltip("Send message"));
    await settle(t);
    check(after.lengths).deepEquals({"a.pdf": null, "note.m4a": 4000});
  });

  group("a draft under an edit, with another bar on the chat,", () {
    String field(WidgetTester t) =>
        t.widget<EditableText>(find.byType(EditableText)).controller.text;

    /// Two bars on one chat, the lower one editing over the draft "A".
    @Dependencies([Composer])
    Future<(_Uploads, Composer)> both(WidgetTester t) async {
      final (_Uploads session, Widget page) = await run(t, Network.matrix);
      await t.enterText(find.byType(EditableText), "A");
      await settle(t);
      final Composer lower = composer(t)
        ..edit(
          Event(
            id: "mine",
            roomId: session.book.contacts
                .firstWhere((p) => p.routes.first.network == Network.matrix)
                .routes
                .first
                .roomId,
            body: "On my way",
            time: DateTime(2026),
            delivery: Delivery.sent,
          ),
        );
      await settle(t);
      check(field(t)).equals("On my way");
      await open(t, page);
      check(field(t)).equals("A");
      return (session, lower);
    }

    testWidgets("is there once", (t) async {
      final (_, Composer lower) = await both(t);
      await leave(t, toChat: true);
      check(field(t)).equals("On my way");
      lower.cancelEdit();
      await settle(t);
      check(field(t)).equals("A");
      await run(t, Network.matrix);
      check(field(t)).equals("A");
    });

    testWidgets("takes what was typed since", (t) async {
      final (_, Composer lower) = await both(t);
      await t.enterText(find.byType(EditableText), "A longer one");
      await settle(t);
      await leave(t, toChat: true);
      lower.cancelEdit();
      await settle(t);
      check(field(t)).equals("A longer one");
    });

    for (final first in ["the bar closes", "the edit ends"]) {
      testWidgets("does not return once it is sent, when $first first", (
        t,
      ) async {
        final (_Uploads session, Composer lower) = await both(t);
        session.answer.complete();
        await t.tap(find.byTooltip("Send message"));
        await settle(t);
        check(field(t)).equals("");
        if (first == "the edit ends") {
          lower.cancelEdit();
          await settle(t);
          await leave(t, toChat: true);
        } else {
          await leave(t, toChat: true);
          lower.cancelEdit();
        }
        await settle(t);
        check(field(t)).equals("");
        await run(t, Network.matrix);
        check(field(t)).equals("");
      });
    }
  });

  testWidgets("what is sent while nothing can be saved is saved after, under "
      "another bar too", (t) async {
    final (_, Widget page) = await run(t, Network.matrix);
    full = true;
    await upload(t);
    await open(t, page);
    full = false;
    await t.pump(const Duration(minutes: 1));
    await settle(t);
    await run(t, Network.matrix);
    check(staged(t)).deepEquals([("a.pdf", "The lease")]);
  });

  testWidgets("a file that can't be saved goes along to a bar opened over it", (
    t,
  ) async {
    final (_, Widget page) = await run(t, Network.matrix);
    full = true;
    composer(t).addPhotos([_pdf("a.pdf")]);
    await t.enterText(find.byType(EditableText), "The lease");
    await settle(t);
    await open(t, page);
    check(staged(t)).deepEquals([("a.pdf", "The lease")]);
    await leave(t, toChat: true);
    check(staged(t)).deepEquals([("a.pdf", "The lease")]);
    full = false;
    await t.pump(const Duration(minutes: 1));
    await settle(t);
    await run(t, Network.matrix);
    check(staged(t)).deepEquals([("a.pdf", "The lease")]);
  });

  testWidgets("nothing is written once the login's drafts were erased", (
    t,
  ) async {
    final (_Uploads session, Widget page) = await run(t, Network.matrix);
    composer(t).addPhotos([_pdf("a.pdf")]);
    await settle(t);
    full = true;
    await leave(t);
    await open(t, page);
    await t.enterText(find.byType(EditableText), "The lease");
    await settle(t);
    // As sign-out does, with a save still to be tried again and a chat open.
    RoomDrafts.end(session);
    await MediaDrafts.discardAll();
    for (final String key in prefs.getKeys().toList()) {
      if (isAccountDraft(key, session.userId())) await prefs.remove(key);
    }
    full = false;
    await t.pump(const Duration(minutes: 3));
    composer(t).addPhotos([_pdf("b.pdf")]);
    await settle(t);
    await leave(t);
    await t.pump(const Duration(minutes: 3));
    check(kept).isEmpty();
    check(prefs.getKeys().where((key) => isAccountDraft(key, session.userId())))
        .isEmpty();
    // The next login's drafts are its own.
    ProviderScope.containerOf(navigator(t).context)
        .read(accountProvider.notifier)
        .replace(other);
    await settle(t);
    await open(t, page);
    composer(t).addPhotos([_pdf("c.pdf")]);
    await settle(t);
    check(kept).isNotEmpty();
  });

  // Picks, sends, answers, chats and storage in any order. Whatever happens, a
  // file is staged or saved, being sent, or sent: one of them, and once.
  for (final early in [false, true]) {
    // --dart-define=seeds=500 tries more.
    for (
      var seed = 0;
      seed < const int.fromEnvironment("seeds", defaultValue: 12);
      seed++
    ) {
      testWidgets("no file is lost or sent twice "
          "(${early ? "shown at once" : "confirmed first"}, seed $seed)", (
        t,
      ) async {
        final random = Random(seed);
        final files = <XFile>[];
        // Every file by its ID, which is its caption too.
        final waiting = <String>{};
        final sent = <String>{};
        // The files sent together, which come back together.
        final batches = <Map<String, bool?>>[];
        final steps = <String>[];
        var bars = 1;
        var (_Uploads session, Widget page) = await run(
          t,
          Network.matrix,
          early: early,
        );
        session.each = {};

        @Dependencies([Composer])
        List<String> ids() => [for (final f in composer(t).staged()) f.id];
        List<String> saved() => [
          for (final data in kept.values)
            if (const StandardMessageCodec().decodeMessage(
                  ByteData.sublistView(data),
                )
                case [_, final List<Object?> items])
              for (final item in items) (item! as List<Object?>)[6]! as String,
        ];
        Set<String> sending() => {for (final batch in batches) ...batch.keys};
        @Dependencies([Composer])
        bool uploading() =>
            bars > 0 && chatContainer(t).read(composerProvider).uploading;

        @Dependencies([Composer])
        void verify() {
          final because = "seed $seed: ${steps.join(", ")}";
          if (bars > 0) {
            final List<String> now = ids();
            check(because: because, now.toSet()).length.equals(now.length);
            // While storage doesn't work, a bar can still be waiting to read
            // what is held for it. It has that once storage works.
            if (!uploading()) {
              check(
                because: because,
                now.toSet().difference(waiting),
              ).isEmpty();
              if (slow == null && !full) {
                check(because: because, now.toSet()).deepEquals(waiting);
              }
            }
            for (final (:id, file: _, :caption) in composer(t).staged()) {
              check(because: because, caption).equals(id);
            }
          }
          if (slow != null || full) return;
          final held = <String>[...saved()];
          check(because: because, held.toSet()).length.equals(held.length);
          check(because: because, held.toSet()).deepEquals({
            ...waiting,
            // Shown at once, the network has its own copy.
            if (!early)
              for (final batch in batches)
                for (final MapEntry(:key, :value) in batch.entries)
                  if (value != true) key,
          });
          check(because: because, held.toSet().intersection(sent)).isEmpty();
        }

        void answered() {
          for (final batch in [...batches]) {
            if (batch.containsValue(null)) continue;
            batches.remove(batch);
            for (final MapEntry(:key, :value) in batch.entries) {
              if (value!) sent.add(key);
              if (!value) {
                waiting.add(key);
                // It can go out again.
                session.each!.remove(key);
              }
            }
          }
        }

        Future<void> healthy() async {
          full = false;
          slow?.complete();
          slow = null;
          // What couldn't be saved is tried again within a minute.
          for (var i = 0; i < 4; i++) {
            await t.pump(const Duration(seconds: 61));
          }
          await settle(t);
        }

        for (var step = 0; step < 24; step++) {
          final int op = random.nextInt(12);
          switch (op) {
            case 0 || 1 || 2 when bars > 0 && !uploading() && slow == null:
              final Composer bar = composer(t);
              final List<DraftPick> before = bar.staged();
              final XFile file;
              if (op == 2 && files.isNotEmpty) {
                file = files[random.nextInt(files.length)];
                steps.add("toggle ${file.name}");
                bar.togglePick(file);
              } else {
                file = _pdf(random.nextBool() ? "a.pdf" : "b.pdf");
                files.add(file);
                steps.add("pick");
                bar.addPhotos([file]);
              }
              // What is expected follows from the file that was picked, not
              // from whatever the bar has now: that is what is checked.
              final Set<String> had = {for (final f in before) f.id};
              int at = before.indexWhere((f) => f.file == file);
              // One that was saved and read again is known by its path.
              if (at < 0) {
                at = before.indexWhere((f) => f.file.path == file.path);
              }
              if (op == 2 && at >= 0) {
                final String gone = before[at].id;
                waiting.remove(gone);
                check(ids()).not((it) => it.contains(gone));
              } else {
                final List<String> picked = [
                  for (final f in bar.staged())
                    if (f.file == file && !had.contains(f.id)) f.id,
                ];
                check(
                  because: "seed $seed: ${steps.join(", ")}",
                  picked,
                ).length.equals(1);
                final String id = picked.single;
                // A new pick is a file no draft has held.
                check({...waiting, ...sent, ...sending()})
                    .not((it) => it.contains(id));
                waiting.add(id);
              }
              bar
                ..review([
                  for (final f in bar.staged())
                    (id: f.id, file: f.file, caption: f.id),
                ])
                ..saveDraft();
            case 3 || 4 when bars > 0 && !uploading() && ids().isNotEmpty:
              steps.add("send");
              final batch = <String>[...ids()];
              waiting.removeAll(batch);
              if (early) {
                batches.addAll([
                  for (final id in batch) {id: null},
                ]);
              } else {
                batches.add({for (final id in batch) id: null});
              }
              unawaited(composer(t).sendMedia((_) async => true));
            case 5 || 6 || 7:
              final List<String> open = [
                for (final batch in batches)
                  for (final MapEntry(:key, :value) in batch.entries)
                    if (value == null && session.each!.containsKey(key)) key,
              ];
              if (open.isEmpty) continue;
              final String id = open[random.nextInt(open.length)];
              final works = op != 7;
              steps.add(works ? "succeed" : "fail");
              for (final batch in batches) {
                if (batch.containsKey(id)) batch[id] = works;
              }
              final Completer<void> answer = session.each![id]!;
              answered();
              works
                  ? answer.complete()
                  : answer.completeError(StateError("offline"));
            case 8 when bars > 0:
              steps.add("leave");
              navigator(t).pop();
              bars--;
            case 9 when bars < 2:
              steps.add("open");
              bars++;
              navigator(t)
                  .push(MaterialPageRoute<void>(builder: (_) => page))
                  .ignore();
            case 10:
              if (slow != null || full) {
                steps.add("storage works");
                await healthy();
              } else if (random.nextBool()) {
                steps.add("storage is slow");
                slow = Completer();
              } else {
                steps.add("storage is full");
                full = true;
              }
            case 11 when random.nextInt(3) == 0:
              // What storage didn't take can't outlive the app.
              if (slow != null || full) {
                steps.add("storage works");
                await healthy();
                verify();
              }
              steps.add("kill");
              if (!early) waiting.addAll(sending().difference(sent));
              for (final batch in batches) {
                batch.forEach((id, works) {
                  if (!(works ?? false)) return;
                  waiting.remove(id);
                  sent.add(id);
                });
              }
              batches.clear();
              (session, page) = await run(t, Network.matrix, early: early);
              // What had no answer can go out again. What was sent can't,
              // whichever run of the app sent it.
              session.each = {for (final id in sent) id: Completer()};
              bars = 1;
            default:
              continue;
          }
          await settle(t);
          verify();
        }
        steps.add("storage works");
        await healthy();
        verify();
        if (bars == 0) await open(t, page);
        bars = max(bars, 1);
        steps.add("open");
        verify();
        // Ends the pending answers.
        slow = null;
      });
    }
  }

  for (final Network network in [Network.matrix, Network.discord]) {
    group("a file on its way to ${network.name}", () {
      testWidgets("is not staged again, and is kept until it is there", (
        t,
      ) async {
        final (_Uploads session, Widget page) = await run(t, network);
        await upload(t);
        await leave(t);
        await open(t, page);
        check(staged(t)).isEmpty();
        // Closed on it, the app still has it.
        final Map<String, Uint8List> midway = Map.of(kept);
        session.answer.complete();
        await settle(t);
        check(staged(t)).isEmpty();
        check(session.started).deepEquals(["a.pdf"]);
        check(kept).isEmpty();
        kept = midway;
        await run(t, network);
        check(staged(t)).deepEquals([("a.pdf", "The lease")]);
      });

      testWidgets("comes back once if it fails", (t) async {
        final (_Uploads session, Widget page) = await run(t, network);
        await upload(t);
        await leave(t);
        await open(t, page);
        session.answer.completeError(StateError("offline"));
        await settle(t);
        check(staged(t)).deepEquals([("a.pdf", "The lease")]);
        await run(t, network);
        check(staged(t)).deepEquals([("a.pdf", "The lease")]);
      });

      testWidgets("comes back once if it fails with the chat closed", (
        t,
      ) async {
        final (_Uploads session, Widget page) = await run(t, network);
        await upload(t);
        await leave(t);
        session.answer.completeError(StateError("offline"));
        await settle(t);
        await open(t, page);
        check(staged(t)).deepEquals([("a.pdf", "The lease")]);
      });

      testWidgets("leaves what was picked since in the closed chat", (t) async {
        final (_Uploads session, Widget page) = await run(t, network);
        await upload(t);
        await leave(t);
        await open(t, page);
        composer(t).addPhotos([_pdf("b.pdf")]);
        await t.enterText(find.byType(EditableText), "The keys");
        await settle(t);
        await leave(t);
        session.answer.complete();
        await settle(t);
        await open(t, page);
        check(staged(t)).deepEquals([("b.pdf", "The keys")]);
        await run(t, network);
        check(staged(t)).deepEquals([("b.pdf", "The keys")]);
      });
    });
  }
}
