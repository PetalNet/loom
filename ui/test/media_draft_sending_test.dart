import "dart:async";

import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:image_picker/image_picker.dart" show XFile;
import "package:loom_ui_shell/src/features/conversation/application/composer.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/media/data/media_drafts.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";
import "package:riverpod_annotation/experimental/scope.dart";

import "chat_scope.dart";

/// A phone's login whose uploads take until they are let through.
class _Uploads extends MockLoom {
  new([this._user = "@lena:example.org"]);
  final String _user;

  @override
  String userId() => _user;

  final started = <String>[];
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
    return answer.future;
  }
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
  setUp(() {
    kept = {};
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
  Future<(_Uploads, Widget)> run(WidgetTester t, Network network) async {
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
          if (call.method == "load") return kept[call.arguments];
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
