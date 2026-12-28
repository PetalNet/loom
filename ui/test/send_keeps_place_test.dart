import "dart:async";

import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart" hide testWidgets;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:image_picker/image_picker.dart" show XFile;
import "package:loom_ui_shell/src/features/conversation/application/composer.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/media/data/voice_recorder.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";
import "package:riverpod_annotation/experimental/scope.dart";

import "chat_scope.dart";
import "fixed_clock.dart";

/// A login where the test says what becomes of a message: by itself a send
/// puts nothing in the chat, and [echo], [confirm] and [fail] do, as a send
/// queue does.
class _Queue extends MockLoom implements ReadMarkers {
  final sent = <String>[];

  /// The last message the account has read, if not all of them.
  String? readTo;

  @override
  Future<ReadMarker?> fullyRead({required String roomId}) async =>
      readTo == null ? null : (eventId: readTo!, time: null);

  /// What each message's send has come to, by the preview's ID for it.
  final _state = <String, String>{};
  final _changed = StreamController<void>.broadcast(sync: true);

  @override
  Future<void> sendText({required String roomId, required String body}) async =>
      sent.add(body);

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
  }) async => sent.add(filename);

  String echo(String room, String body) {
    final String id = post(room, body);
    _state[id] = "sending";
    _changed.add(null);
    return id;
  }

  /// The server took it: the local ID gives way to the event's.
  void confirm(String id) {
    _state[id] = "sent";
    _changed.add(null);
  }

  void fail(String id) {
    _state[id] = "failed";
    _changed.add(null);
  }

  @override
  Stream<List<TimelineEntry>> timeline({required String roomId}) =>
      Stream.multi((sink) {
        List<TimelineEntry> last = const [];
        void show() => sink.add([
          for (final TimelineEntry e in last) _as(e, _state[e.id]),
        ]);
        final StreamSubscription<List<TimelineEntry>> from = super
            .timeline(roomId: roomId)
            .listen((all) {
              last = all;
              show();
            });
        final StreamSubscription<void> again = _changed.stream.listen(
          (_) => show(),
        );
        sink.onCancel = () async {
          await from.cancel();
          await again.cancel();
        };
      });

  TimelineEntry _as(TimelineEntry e, String? state) => state == null
      ? e
      : TimelineEntry(
          // As the core does, the row keeps its ID: the event gets its own.
          id: e.id,
          sender: e.sender,
          senderName: e.senderName,
          senderAvatar: e.senderAvatar,
          body: e.body,
          ts: e.ts,
          isOwn: e.isOwn,
          kind: e.kind,
          sendState: state,
          eventId: state == "sent" ? "\$${e.id}" : null,
          edited: false,
          reactions: e.reactions,
          myReactions: e.myReactions,
          reactionStates: e.reactionStates,
          reactionBridge: e.reactionBridge,
          tapbacks: e.tapbacks,
          readBy: const [],
          readReceipts: const [],
          media: e.media,
          replyTo: e.replyTo,
          reply: e.reply,
        );
}

typedef _Chat = ({_Queue session, String room, ScrollController scroll});

final Finder _list = find.byWidgetPredicate(
  (w) => w is ScrollView && w.reverse,
);

final Finder _latest = find.byTooltip("Jump to latest");

/// Whether the jump-down button can be tapped.
bool _offered() => _latest.hitTestable().evaluate().isNotEmpty;

/// A chat with a screenful of history and more, its newest message this
/// account's own.
Future<_Chat> _open(WidgetTester t, {int unread = 0}) async {
  await t.binding.setSurfaceSize(const Size(440, 700));
  addTearDown(() => t.binding.setSurfaceSize(null));
  t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel("com.llfbandit.record/messages"),
    (_) async => null,
  );
  final session = _Queue();
  final Contact person = session.book.contacts.firstWhere(
    (p) => p.id == "ines",
  );
  final String room = person.routes.first.roomId;
  for (var i = 1; i <= 30; i++) {
    final String id = session.post(
      room,
      "Earlier message number $i",
      own: unread > 0 ? i <= 30 - unread : i.isEven,
    );
    if (unread > 0 && i == 30 - unread) session.readTo = id;
  }
  await t.pumpWidget(
    ProviderScope(
      overrides: [...previewOverrides(session)],
      child: MaterialApp(
        home: Conversation(person: person, initialRoom: room),
      ),
    ),
  );
  await t.pumpAndSettle();
  return (
    session: session,
    room: room,
    scroll: t.widget<ScrollView>(_list).controller!,
  );
}

Future<void> _scrollUp(WidgetTester t, _Chat chat, double by) async {
  chat.scroll.jumpTo(chat.scroll.position.minScrollExtent + by);
  await t.pumpAndSettle();
}

/// Messages wholly on screen, clear of the header and the message bar, and
/// where each one is.
Map<String, double> _reading(WidgetTester t) {
  final Rect view = t.getRect(_list);
  final double bar = t.getRect(find.byType(TextField)).top;
  return {
    for (var i = 1; i <= 30; i++)
      if (find.text("Earlier message number $i", findRichText: true)
          case final f when f.evaluate().length == 1)
        if (t.getRect(f) case final r
            when r.top > view.top + 80 && r.bottom < bar - 80)
          "Earlier message number $i": r.top,
  };
}

/// Pumps frames until nothing moves, with every message in [was] staying
/// where it is on each of them.
Future<void> _holds(WidgetTester t, Map<String, double> was) async {
  check(was).isNotEmpty();
  for (var frame = 0; frame < 90; frame++) {
    await t.pump(const Duration(milliseconds: 16));
    for (final MapEntry(:key, :value) in was.entries) {
      check(because: "$key on frame $frame", t.getTopLeft(find.text(
        key,
        findRichText: true,
      )).dy).isCloseTo(value, .1);
    }
  }
  await t.pumpAndSettle();
}

Future<void> _type(WidgetTester t, String text) async {
  await t.enterText(find.byType(TextField), text);
  await t.pumpAndSettle();
}

@Dependencies([Composer])
void main() {
  for (final double up in [600, 150]) {
    testWidgets("a send from ${up.toInt()} dp up leaves the reader there", (
      t,
    ) async {
      final _Chat chat = await _open(t);
      await _scrollUp(t, chat, up);
      await _type(t, "On my way");
      final Map<String, double> was = _reading(t);
      await t.tap(find.byTooltip("Send message"));
      await t.pump();
      check(chat.session.sent).deepEquals(["On my way"]);
      // The echo, then the server's answer.
      final String id = chat.session.echo(chat.room, "On my way");
      await _holds(t, was);
      chat.session.confirm(id);
      await _holds(t, was);

      // The button says it went, and one tap gets there.
      check(_offered()).isTrue();
      check(
        find
            .descendant(of: _latest, matching: find.bySemanticsLabel("Sent"))
            .evaluate(),
      ).isNotEmpty();
      await t.tap(_latest);
      await t.pumpAndSettle();
      check(chat.scroll.position.pixels)
          .equals(chat.scroll.position.minScrollExtent);
      check(t.getRect(find.text("On my way", findRichText: true)).bottom)
          .isLessOrEqual(t.getRect(find.byType(TextField)).top);
      check(_offered()).isFalse();
    });
  }

  testWidgets("a tall draft folding away moves nothing", (t) async {
    final _Chat chat = await _open(t);
    await _scrollUp(t, chat, 300);
    await _type(t, "one\ntwo\nthree\nfour\nfive\nsix");
    final Map<String, double> was = _reading(t);
    await t.tap(find.byTooltip("Send message"));
    await _holds(t, was);
    chat.session.echo(chat.room, "one two three four five six");
    await _holds(t, was);
  });

  testWidgets("a tall draft sent from just above the newest moves nothing", (
    t,
  ) async {
    final _Chat chat = await _open(t);
    await _type(t, "one\ntwo\nthree\nfour\nfive\nsix");
    await _scrollUp(t, chat, 40);
    final Map<String, double> was = _reading(t);
    await t.tap(find.byTooltip("Send message"));
    await t.pump(const Duration(milliseconds: 16));
    chat.session.echo(chat.room, "one\ntwo\nthree\nfour\nfive\nsix");
    await _holds(t, was);
  });

  testWidgets("sending folds the New line away without moving the reader", (
    t,
  ) async {
    final _Chat chat = await _open(t, unread: 4);
    check(find.text("New").evaluate()).isNotEmpty();
    // Out of sight below, near enough to still be laid out.
    await _scrollUp(t, chat, 380);
    await _type(t, "Caught up");
    final Map<String, double> was = _reading(t);
    await t.tap(find.byTooltip("Send message"));
    await t.pump();
    chat.session.echo(chat.room, "Caught up");
    await _holds(t, was);
  });

  testWidgets("a reply leaves the reader there", (t) async {
    final _Chat chat = await _open(t);
    await _scrollUp(t, chat, 500);
    final String quoted = _reading(t).keys.first;
    await t.drag(
      find.text(quoted, findRichText: true),
      const Offset(-160, 0),
    );
    await t.pumpAndSettle();
    await _type(t, "Yes, that one");
    final Map<String, double> was = _reading(t);
    await t.tap(find.byTooltip("Send message"));
    await _holds(t, was);
  });

  testWidgets("a voice note leaves the reader there", (t) async {
    final _Chat chat = await _open(t);
    await _scrollUp(t, chat, 500);
    final ProviderContainer scope = chatContainer(t);
    scope
        .read(composerProvider.notifier)
        .show(
          ComposerState(
            voice: VoiceDraft(
              file: XFile.fromData(
                Uint8List.fromList([1, 2, 3]),
                path: "voice.m4a",
                name: "voice.m4a",
                mimeType: "audio/mp4",
              ),
              durationMs: 4000,
              bars: const [.3, 1, .6],
            ),
          ),
        );
    await t.pumpAndSettle();
    final Map<String, double> was = _reading(t);
    await t.tap(find.byTooltip("Send voice note"));
    await t.pump();
    if (find.text("Send audio").evaluate().isNotEmpty) {
      await t.tap(find.text("Send audio"));
    }
    await _holds(t, was);
    check(chat.session.sent).deepEquals(["voice.m4a"]);
    chat.session.echo(chat.room, "Voice note");
    await _holds(t, was);
  });

  testWidgets("a reaction to what is being read leaves it there", (t) async {
    final _Chat chat = await _open(t);
    await _scrollUp(t, chat, 500);
    final Map<String, double> was = _reading(t);
    // Under the lowest of them, so the ones above are what must not move.
    final String last = (was.entries.toList()
          ..sort((a, b) => a.value.compareTo(b.value)))
        .last
        .key;
    await t.longPress(find.text(last, findRichText: true));
    await t.pumpAndSettle();
    await t.tap(find.text("👍").hitTestable());
    await t.pumpAndSettle();
    check(chat.scroll.position.pixels - chat.scroll.position.minScrollExtent)
        .isGreaterThan(400);
  });

  testWidgets("a send that fails below says so on the button", (t) async {
    final _Chat chat = await _open(t);
    await _scrollUp(t, chat, 500);
    await _type(t, "Did you see this");
    final Map<String, double> was = _reading(t);
    await t.tap(find.byTooltip("Send message"));
    await t.pump();
    final String id = chat.session.echo(chat.room, "Did you see this");
    await _holds(t, was);
    chat.session.fail(id);
    await _holds(t, was);
    check(
      find
          .descendant(of: _latest, matching: find.bySemanticsLabel("Not sent"))
          .evaluate(),
    ).isNotEmpty();
  });

  testWidgets("at the newest message a send still comes into view", (t) async {
    final _Chat chat = await _open(t);
    await _type(t, "Here now");
    await t.tap(find.byTooltip("Send message"));
    await t.pump();
    final String id = chat.session.echo(chat.room, "Here now");
    await t.pumpAndSettle();
    chat.session.confirm(id);
    await t.pumpAndSettle();
    check(t.getRect(find.text("Here now", findRichText: true)).bottom)
        .isLessOrEqual(t.getRect(find.byType(TextField)).top);
    check(_offered()).isFalse();
  });
}
