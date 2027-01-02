import "dart:async";
import "dart:convert";

import "package:checks/checks.dart";
import "package:clock/clock.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart" hide setUp, test, testWidgets;
import "package:hooks_riverpod/experimental/mutation.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:image_picker/image_picker.dart" show XFile;
import "package:loom_ui_shell/src/features/composer/application/room_drafts.dart";
import "package:loom_ui_shell/src/features/composer/presentation/attach_panel.dart";
import "package:loom_ui_shell/src/features/conversation/application/composer.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_parts.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/network_chips.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/send_label.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/timeline_divider.dart";
import "package:loom_ui_shell/src/features/media/data/media_drafts.dart";
import "package:loom_ui_shell/src/features/media/data/staged_drafts.dart";
import "package:loom_ui_shell/src/features/media/data/voice_recorder.dart";
import "package:loom_ui_shell/src/features/networks/chat_adapter.dart";
import "package:loom_ui_shell/src/features/networks/matrix_chat.dart";
import "package:loom_ui_shell/src/features/networks/registry.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/contacts.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/network.dart";
import "package:loom_ui_shell/src/features/openbubbles/presentation/local_page.dart";
import "package:loom_ui_shell/src/features/people/application/people.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:material_ui/material_ui.dart";
import "package:riverpod_annotation/experimental/scope.dart";

import "chat_scope.dart";
import "fixed_clock.dart";
import "imessage_fake.dart";

final String _room = localRoomId(robin, login);
const _peer = "@imessage_robin:imessage.loom.localhost";

/// Whose the words of [_HeldChat]'s drafts are.
const _words = "held:text";

/// A file that is saved at once, but takes until [ready] to read for sending.
class _SlowFile extends XFile {
  new(this.ready, String name)
    : super.fromData(
        Uint8List(8),
        path: name,
        name: name,
        mimeType: "application/pdf",
      );

  final Future<void> ready;
  bool _saving = false;

  // Only a draft looks at the length first.
  @override
  Future<int> length() {
    _saving = true;
    return super.length();
  }

  @override
  Future<Uint8List> readAsBytes() async {
    if (!_saving) await ready;
    _saving = false;
    return await super.readAsBytes();
  }
}

/// An iMessage chat as the core has it, and what is asked of that.
class _Chat extends DeviceLoom {
  /// With [held], its network answers for a message only once that is sent.
  /// With [stores], files are kept on the device, as with a signed-in login.
  new({this.held = false, this.stores = false});
  final bool held;
  final bool stores;

  @override
  bool get storesOnDevice => stores;

  final calls = <Wire>[];

  /// While set, whatever is asked fails.
  String? code;

  /// While set, the answer to a send or change waits for it.
  Future<void>? hold;

  /// What [_HeldChat] keeps of its messages until they are sent, or their
  /// words are back in a saved draft. Each is under its ID.
  final copies = <String, String>{};

  late final rows = <TimelineEntry>[
    row("one", "Mine", mine: true),
    row("two", "Theirs"),
  ];

  TimelineEntry row(
    String id,
    String body, {
    bool mine = false,
    MediaInfo? media,
    String state = "sent",
    Map<String, List<String>> reactions = const {},
  }) => TimelineEntry(
    id: id,
    eventId: id,
    sender: mine ? userId() : _peer,
    senderName: mine ? null : "+14155550123",
    body: body,
    ts: BigInt.from(clock.now().millisecondsSinceEpoch),
    isOwn: mine,
    kind: media == null ? "text" : "file",
    media: media,
    edited: false,
    delivery: mine ? state : null,
    sendState: mine ? state : null,
    reactions: reactions,
    myReactions: [
      for (final MapEntry(:key, :value) in reactions.entries)
        if (value.contains(userId())) key,
    ],
    reactionStates: {
      for (final MapEntry(:key, :value) in reactions.entries)
        if (value.contains(userId())) key: "sent",
    },
    reactionBridge: const {},
    tapbacks: const {},
    readBy: const [],
    readReceipts: const [],
  );

  final _news = StreamController<void>.broadcast();

  @override
  Stream<List<TimelineEntry>> timeline({required String roomId}) async* {
    if (roomId != list.first.id) {
      yield* super.timeline(roomId: roomId);
      return;
    }
    yield [...rows];
    yield* _news.stream.map((_) => [...rows]);
  }

  /// Has the chat show [entry], or no longer show the message [id].
  void _change(String id, [TimelineEntry? entry]) {
    final int at = rows.indexWhere((row) => row.id == id);
    if (at >= 0) rows.removeAt(at);
    if (entry != null) rows.insert(at < 0 ? rows.length : at, entry);
    _news.add(null);
  }

  Future<void> _tail = Future.value();

  /// Takes one request at a time, and answers it.
  Future<void> _ask(Wire call) {
    final Future<void> done = _tail.then((_) async {
      calls.add(call);
      await hold;
      if (code case final String code) throw StateError(code);
    });
    _tail = done.catchError((Object _) {});
    return done;
  }

  @override
  Future<void> sendText({required String roomId, required String body}) =>
      _ask({"type": "send", "room": roomId, "text": body});
  @override
  Future<void> reply({
    required String roomId,
    required String itemId,
    required String body,
  }) => _ask({"type": "send", "room": roomId, "text": body, "replyTo": itemId});
  @override
  Future<void> react({
    required String roomId,
    required String itemId,
    required String key,
  }) => _ask({
    "type": "reaction",
    "room": roomId,
    "targetId": itemId,
    "reaction": key,
  });
  @override
  Future<void> edit({
    required String roomId,
    required String itemId,
    required String body,
  }) =>
      _ask({"type": "edit", "room": roomId, "targetId": itemId, "text": body});
  @override
  Future<void> redact({required String roomId, required String itemId}) =>
      _ask({"type": "unsend", "room": roomId, "targetId": itemId});

  Future<void> open(
    WidgetTester t, {
    bool unified = false,
    bool split = false,
    RoomSummary? archive,
    RoomSummary? replacement,
    bool restore = false,
  }) async {
    final network = OpenBubblesNetwork();
    addTearDown(network.dispose);
    const record = MethodChannel("com.llfbandit.record/messages");
    final TestDefaultBinaryMessenger messenger =
        t.binding.defaultBinaryMessenger
          ..setMockMethodCallHandler(record, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(record, null));
    if (restore) await network.request("restore");
    list = [archive ?? appleRoom(robin, last: "Theirs", time: clock.now())];
    final String room = list.single.id;
    if (replacement != null) list = [...list, replacement];
    final Contact original = book.contacts.firstWhere((p) => p.id == "ines");
    final person = Contact(
      id: original.id,
      name: original.name,
      kind: original.kind,
      routes: [
        if (unified) ...original.routes,
        if (replacement != null)
          Endpoint(
            roomId: replacement.id,
            network: Network.imessage,
            handle: robin.peer,
          ),
        Endpoint(roomId: room, network: Network.imessage, handle: robin.peer),
      ],
    );
    final Control? splitPrefs = split ? Control(userId(), null) : null;
    await splitPrefs?.set("combined", false);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          ...previewOverrides(this),
          if (splitPrefs != null)
            controlProvider(this).overrideWith((_) => splitPrefs),
          networkRegistryProvider(this).overrideWith((ref) {
            final Control prefs = ref.read(controlProvider(this));
            return NetworkRegistry([
              MatrixAdapter(this, prefs),
              if (held)
                _HeldAdapter(this, prefs, network)
              else
                ImessageAdapter(this, prefs, network, null),
            ]);
          }),
          openBubblesProvider.overrideWithValue(network),
          contactsProvider(this).overrideWithValue(AsyncData([person].lock)),
        ],
        child: MaterialApp(
          home: Conversation(person: person, initialRoom: room),
        ),
      ),
    );
    await t.pumpAndSettle();
  }
}

/// A network that answers for a message only once it is sent, and shows it
/// until then. It keeps its drafts in the encrypted store, which takes a
/// while to read, and a copy of each message until that is somewhere else.
class _HeldAdapter extends ImessageAdapter {
  new(this._chat, Control prefs, OpenBubblesNetwork network)
    : super(_chat, prefs, network, null);
  final _Chat _chat;
  late final _held = _HeldChat(_chat);
  @override
  ChatAdapter get chat => _held;
}

final class _HeldChat extends ChatAdapter {
  new(this.chat);
  final _Chat chat;
  late final _core = MatrixChatAdapter(chat);
  int _sent = 0;

  @override
  bool get showsBeforeConfirmed => true;

  Future<String?> _send(String id, TimelineEntry echo, Wire call) async {
    chat
      ..copies[id] = echo.body
      .._change(id, echo);
    try {
      await chat._ask(call);
      chat
        ..copies.remove(id)
        .._change(id, chat.row(id, echo.body, mine: true, media: echo.media));
      return null;
    } on Object {
      chat._change(id);
      return "Reconnect before trying again.";
    }
  }

  @override
  Future<String?> send(
    MutationTarget ref,
    String room,
    String plain,
    String markdown,
    Event? reply,
  ) {
    final id = "text-${_sent++}";
    return _send(id, chat.row(id, plain, mine: true, state: "sending"), {
      "type": "send",
      "text": plain,
      "replyTo": ?reply?.id,
    });
  }

  @override
  Future<String?> media(String room, ChatAttachment item, Event? reply) =>
      _send(
        item.id,
        chat.row(
          item.id,
          item.caption,
          mine: true,
          state: "sending",
          media: MediaInfo(
            source: item.id,
            filename: item.name,
            mimetype: item.mime,
            caption: item.caption,
          ),
        ),
        {"type": "sendMedia", "name": item.name, "caption": item.caption},
      );

  @override
  void handedBack(String room, String plain) {
    for (final MapEntry(:key, :value) in chat.copies.entries) {
      if (key.startsWith("text-") && value == plain) {
        chat.copies.remove(key);
        return;
      }
    }
  }

  @override
  void handedBackFile(String room, ChatAttachment file) =>
      chat.copies.remove(file.id);

  @override
  Future<ChatDraft> load(RoomDrafts cache, String room) async {
    final List<DraftItem> saved = await MediaDrafts.load(_words, room);
    return (text: saved.firstOrNull?.caption ?? "", reply: null);
  }

  @override
  Future<void> save(RoomDrafts cache, String room, ChatDraft draft) =>
      MediaDrafts.save(_words, room, [
        if (draft.text.isNotEmpty)
          (
            id: null,
            name: "",
            mime: "text/plain",
            bytes: Uint8List(0),
            caption: draft.text,
            voiceMs: null,
            voiceBars: null,
          ),
      ]);
  @override
  Future<void> syncDraft(RoomDrafts cache, String room) async {}

  // The rest is as with any room.
  @override
  bool get members => false;
  @override
  bool get linkPreviews => false;
  @override
  bool get canRetry => _core.canRetry;
  @override
  bool nativeVoice(Network service) => true;
  @override
  bool showBadge(Network service) => _core.showBadge(service);
  @override
  String removalNotice(Network service) => _core.removalNotice(service);
  @override
  String get draftOwner => _core.draftOwner;
  @override
  Widget? visibility(String room) => null;
  @override
  VoidCallback listenConnection(Ref ref, ValueChanged<Link> report) =>
      _core.listenConnection(ref, report);
  @override
  Future<bool> older(String room) => _core.older(room);
  @override
  bool canReply(Event event) => true;
  @override
  bool canChange(Event event, {required bool unsend}) => true;
  @override
  bool canReact(Event event) => true;
  @override
  List<String>? reactions(Network service) => _core.reactions(service);
  @override
  bool multipleReactions(Network service) => _core.multipleReactions(service);
  @override
  Future<void> react(Event event, String emoji) => _core.react(event, emoji);
  @override
  Future<void> retry(Event event, {String? reaction}) =>
      _core.retry(event, reaction: reaction);
  @override
  Future<void> hide(Control prefs, Event event) => _core.hide(prefs, event);
  @override
  Future<void> remove(Event event) => _core.remove(event);
  @override
  Future<bool> edit(
    MutationTarget ref,
    Event event,
    String plain,
    String markdown,
  ) => _core.edit(ref, event, plain, markdown);
  @override
  Future<String?> location(String room, String body, String geo) =>
      _core.location(room, body, geo);
  @override
  String? mediaIssue(String room, Event? reply) =>
      _core.mediaIssue(room, reply);
}

@Dependencies([Composer])
void main() {
  testWidgets(
    "choosing a new recipient opens Loom before any message is sent",
    (t) async {
      final phone = ApplePhone()..scope = login;
      final session = DeviceLoom();
      final network = OpenBubblesNetwork();
      addTearDown(network.dispose);
      await network.loadHistory();
      await network.request("restore");
      const record = MethodChannel("com.llfbandit.record/messages");
      final TestDefaultBinaryMessenger messenger =
          t.binding.defaultBinaryMessenger
            ..setMockMethodCallHandler(record, (_) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(record, null));
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            accountProvider.overrideWithBuild((_, _) => session),
            cacheStorageProvider.overrideWithValue(null),
            openBubblesProvider.overrideWithValue(network),
          ],
          child: Consumer(
            builder: (context, ref, child) {
              ref.watch(accountProvider);
              return MaterialApp(home: DirectPage(sender: robin.sender));
            },
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), robin.peer);
      await t.tap(find.text("Continue"));
      await t.pumpAndSettle();
      check(find.byType(Conversation)).findsOne();
      check(session.list.map((r) => r.id)).deepEquals([_room]);
      check(session.asked).contains("chat ${robin.peer}");
      await t.pumpWidget(const SizedBox.shrink());
      // Its files are looked for first, which takes real time.
      for (var i = 0; i < 20 && session.list.isNotEmpty; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await t.pump();
      }
      // Nothing was written, so nothing is left of it.
      check(session.list).isEmpty();
      check(phone.requests.map((r) => r["type"])).deepEquals(["restore"]);
    },
  );

  Future<void> menu(WidgetTester t, String text) async {
    await t.longPress(find.text(text));
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, String text) async {
    await t.tap(find.text(text));
    await t.pumpAndSettle();
  }

  testWidgets(
    "opening a merged chat at previous history uses the live sender",
    (t) async {
      final chat = _Chat();
      await chat.open(
        t,
        archive: appleRoom(robin, scope: "b" * 32, readOnly: true),
        replacement: appleRoom(robin),
      );
      check(find.text("Theirs")).findsOne();
      check(find.text("Continue chat")).findsNothing();
      check(find.byType(EditableText)).findsOne();
      await t.enterText(find.byType(EditableText), "Still here");
      await t.pumpAndSettle();
      await t.tap(find.byTooltip("Send message"));
      await t.pumpAndSettle();
      check(chat.calls.single["room"]).equals(_room);
    },
  );

  testWidgets(
    "split networks keep previous login messages under one live iMessage sender",
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(390, 844);
      addTearDown(t.view.reset);
      final chat = _Chat();
      chat.rows.add(
        chat.row(
          "old",
          "Earlier failed send",
          mine: true,
          state: "failed_permanent",
        ),
      );
      await chat.open(
        t,
        unified: true,
        split: true,
        archive: appleRoom(robin, scope: "b" * 32, readOnly: true),
        replacement: appleRoom(robin),
      );
      final NetworkChips chips = t.widget(find.byType(NetworkChips));
      check(
        chips.routes.where((r) => r.network == Network.imessage).single.roomId,
      ).equals(_room);
      check(chips.routes.length).isGreaterThan(1);
      check(chips.current.roomId).equals(_room);
      final SendLabel picker = t.widget(find.byType(SendLabel));
      check(
        picker.routes.where((r) => r.network == Network.imessage).single.roomId,
      ).equals(_room);
      check(picker.names[_room]).equals("iMessage");
      check(find.text("Earlier failed send")).findsOne();
      check(find.text("Continue chat")).findsNothing();
      check(chat.calls).isEmpty();
      await t.enterText(find.byType(EditableText), "New message");
      await t.pumpAndSettle();
      await t.tap(find.byTooltip("Send message"));
      await t.pumpAndSettle();
      check(chat.calls.single["room"]).equals(_room);
      check(chat.calls.single["text"]).equals("New message");
    },
  );

  testWidgets("an old login offers a reviewed new chat without sending", (
    t,
  ) async {
    final phone = ApplePhone()..scope = "b" * 32;
    final chat = _Chat();
    await chat.open(
      t,
      archive: appleRoom(robin, readOnly: true),
      restore: true,
    );
    await tap(t, "Continue chat");
    check(find.text("New iMessage")).findsOne();
    check(t.widget<TextField>(find.byType(TextField)).controller!.text)
        .equals(robin.peer);
    check(phone.requests.map((r) => r["type"])).deepEquals(["restore"]);
  });

  testWidgets(
    "A backup uses the shared history without exposing a composer or live actions",
    (t) async {
      final chat = _Chat();
      final String room = archiveRoom(
        "!${"c" * 64}:imessage.loom.localhost",
        "History",
      ).id;
      await chat.open(t, archive: archiveRoom(room, "History", last: "Mine"));
      check(find.text("Read-only history")).findsOne();
      check(find.byType(EditableText)).findsNothing();
      await menu(t, "Theirs");
      check(find.text("Copy")).findsOne();
      check(find.text("Reply")).findsNothing();
      check(chat.calls).isEmpty();
    },
  );

  testWidgets("Combined chat sends, replies and reacts in the room picked", (
    t,
  ) async {
    final chat = _Chat();
    await chat.open(t, unified: true);
    check(find.text("Theirs")).findsOne();
    await menu(t, "Theirs");
    check(find.text("More reactions")).findsNothing();
    await tap(t, "👍");
    check(chat.calls.last["type"]).equals("reaction");
    check(chat.calls.last["reaction"]).equals("👍");
    check(chat.calls.last["targetId"]).equals("two");
    await menu(t, "Theirs");
    await tap(t, "Reply");
    await t.enterText(find.byType(EditableText), "Reply here");
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("Send message"));
    await t.pumpAndSettle();
    check(chat.calls.last["type"]).equals("send");
    check(chat.calls.last["room"]).equals(_room);
    check(chat.calls.last["replyTo"]).equals("two");
    check(chat.calls.last["text"]).equals("Reply here");
    await menu(t, "Mine");
    await tap(t, "Edit");
    await t.enterText(find.byType(EditableText), "Edited here");
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("Send message"));
    await t.pumpAndSettle();
    check(chat.calls.last["type"]).equals("edit");
    check(chat.calls.last["targetId"]).equals("one");
    check(chat.calls.last["text"]).equals("Edited here");
  });

  Future<void> write(WidgetTester t, String text) async {
    await t.enterText(find.byType(EditableText), text);
    await t.pump();
    await t.tap(find.byTooltip("Send message"));
    await t.pumpAndSettle();
  }

  String bar(WidgetTester t) =>
      t.widget<EditableText>(find.byType(EditableText)).controller.text;

  testWidgets("an iMessage chat offers no thread", (t) async {
    final chat = _Chat();
    await chat.open(t);
    await menu(t, "Theirs");
    check(find.text("Reply")).findsOne();
    check(find.text("Reply in thread")).findsNothing();
  });

  testWidgets("sends that fail one after another all return to the bar", (
    t,
  ) async {
    final chat = _Chat(held: true);
    await chat.open(t);
    final gate = Completer<void>();
    chat.hold = gate.future;
    await write(t, "First thought");
    await write(t, "Second thought");
    // Both show in the chat while they wait, and the bar is free.
    check(find.text("First thought")).findsOne();
    check(find.text("Second thought")).findsOne();
    check(bar(t)).equals("");
    chat.code = "offline";
    gate.complete();
    await t.pumpAndSettle();
    check(chat.calls.where((c) => c["type"] == "send").map((c) => c["text"]))
        .deepEquals(["First thought", "Second thought"]);
    // Neither stays in the chat, and neither is lost.
    check(chat.rows.map((r) => r.id)).deepEquals(["one", "two"]);
    check(bar(t)).equals("First thought\nSecond thought");
  });

  testWidgets("a send that fails under a message being typed keeps both", (
    t,
  ) async {
    final chat = _Chat(held: true);
    await chat.open(t);
    final gate = Completer<void>();
    chat.hold = gate.future;
    await write(t, "First thought");
    await write(t, "Second thought");
    await t.enterText(find.byType(EditableText), "Still typing");
    await t.pump();
    chat.code = "offline";
    gate.complete();
    await t.pumpAndSettle();
    check(bar(t)).equals("First thought\nSecond thought\nStill typing");
    // The caret is still at the end of what was being typed.
    check(
      t
          .widget<EditableText>(find.byType(EditableText))
          .controller
          .selection
          .extentOffset,
    ).equals(bar(t).length);
  });

  testWidgets("a send that fails during an edit returns after the edit", (
    t,
  ) async {
    final chat = _Chat(held: true);
    await chat.open(t);
    final gate = Completer<void>();
    chat.hold = gate.future;
    await write(t, "First thought");
    await t.enterText(find.byType(EditableText), "Still typing");
    await menu(t, "Mine");
    await tap(t, "Edit");
    await t.enterText(find.byType(EditableText), "Revised");
    chat.code = "offline";
    gate.complete();
    await t.pumpAndSettle();
    check(bar(t)).equals("Revised");
    chat.code = null;
    await t.tap(find.byTooltip("Send message"));
    await t.pumpAndSettle();
    check(chat.calls.last["type"]).equals("edit");
    check(chat.calls.last["text"]).equals("Revised");
    check(bar(t)).equals("First thought\nStill typing");
  });

  XFile pdf(String name) => XFile.fromData(
    Uint8List(8),
    path: name,
    name: name,
    mimeType: "application/pdf",
  );

  @Dependencies([Composer])
  Composer composer(WidgetTester t) =>
      chatContainer(t).read(composerProvider.notifier);

  @Dependencies([Composer])
  Future<void> attach(
    WidgetTester t,
    List<String> names,
    String caption,
  ) async {
    composer(t).addPhotos(names.map(pdf).toList());
    await t.pump();
    await t.enterText(find.byType(EditableText), caption);
    await t.pump();
    await t.tap(find.byTooltip("Send message"));
    await t.pumpAndSettle();
  }

  List<Object?> sent(_Chat chat) => [
    for (final c in chat.calls)
      if (c["type"] == "send")
        c["text"]
      else if (c["type"] == "sendMedia")
        c["name"],
  ];

  testWidgets("messages can follow a file that is still uploading", (t) async {
    final chat = _Chat(held: true);
    await chat.open(t);
    final gate = Completer<void>();
    chat.hold = gate.future;
    await attach(t, ["a.pdf"], "The lease");
    // It is in the chat, and the bar is free.
    check(find.text("The lease")).findsOne();
    check(find.byType(StagedPicks)).findsNothing();
    check(find.byTooltip("Record voice").hitTestable()).findsOne();
    await write(t, "Have a look");
    await attach(t, ["b.pdf"], "And the keys");
    check(find.text("Have a look")).findsOne();
    check(sent(chat)).deepEquals(["a.pdf"]);
    gate.complete();
    await t.pumpAndSettle();
    check(sent(chat)).deepEquals(["a.pdf", "Have a look", "b.pdf"]);
    check(bar(t)).equals("");
  });

  testWidgets("files that fail return with what was typed since", (t) async {
    final chat = _Chat(held: true);
    await chat.open(t);
    final gate = Completer<void>();
    chat.hold = gate.future;
    await attach(t, ["a.pdf", "b.pdf"], "The lease");
    await t.enterText(find.byType(EditableText), "Still typing");
    await t.pump();
    chat.code = "offline";
    gate.complete();
    await t.pumpAndSettle();
    check(chat.rows.map((r) => r.id)).deepEquals(["one", "two"]);
    check(composer(t).staged().map((f) => (f.file.name, f.caption)))
        .deepEquals([("a.pdf", "The lease\nStill typing"), ("b.pdf", "")]);
    check(find.text("Retry failed attachments")).findsOne();
    chat.code = null;
    await t.tap(find.text("Retry failed attachments"));
    await t.pumpAndSettle();
    check(sent(chat)).deepEquals(["a.pdf", "b.pdf", "a.pdf", "b.pdf"]);
    check(composer(t).staged()).isEmpty();
  });

  testWidgets("a file that fails waits for a voice note to leave the bar", (
    t,
  ) async {
    final chat = _Chat(held: true);
    await chat.open(t);
    final gate = Completer<void>();
    chat.hold = gate.future;
    await attach(t, ["a.pdf"], "The lease");
    composer(t).show(
      ComposerState(
        voice: VoiceDraft(file: pdf("voice.m4a"), durationMs: 4000),
      ),
    );
    await t.pump();
    chat.code = "offline";
    gate.complete();
    await t.pumpAndSettle();
    check(composer(t).staged().single.file.name).equals("voice.m4a");
    await t.tap(find.byTooltip("Discard voice note"));
    await t.pumpAndSettle();
    check(composer(t).staged().single)
        .has((f) => (f.file.name, f.caption), "file")
        .equals(("a.pdf", "The lease"));
  });

  testWidgets("a file that fails once its chat is closed is kept for it", (
    t,
  ) async {
    const drafts = MethodChannel("dev.petalnet.loom/media_drafts");
    final kept = <Object?, Object?>{};
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(drafts, (
      call,
    ) async {
      if (call.method == "load") return kept[call.arguments];
      final [Object? key, Object? value] = call.arguments as List<Object?>;
      kept[key] = value;
      return null;
    });
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        drafts,
        null,
      ),
    );
    // Drafts are packed on another isolate, which needs real time to pass.
    MediaDrafts.reset();
    final chat = _Chat(held: true, stores: true);
    Future<List<(String, String)>> saved() async {
      List<(String, String)>? files;
      unawaited(
        StagedDrafts.load(chat.userId(), _room).then(
          (draft) =>
              files = [for (final f in draft.items) (f.file.name, f.caption)],
        ),
      );
      for (var i = 0; i < 100 && files == null; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await t.pump();
      }
      return files!;
    }

    await chat.open(t);
    final gate = Completer<void>();
    chat.hold = gate.future;
    await attach(t, ["a.pdf"], "The lease");
    await t.pumpWidget(const SizedBox());
    check(await saved()).isEmpty();
    chat.code = "offline";
    gate.complete();
    await t.pumpAndSettle();
    check(await saved()).deepEquals([("a.pdf", "The lease")]);
  });

  testWidgets("words on their way are in the draft or with the network", (
    t,
  ) async {
    const drafts = MethodChannel("dev.petalnet.loom/media_drafts");
    final kept = <String, Uint8List>{};
    var typed = false;
    var lost = false;
    final chat = _Chat(held: true, stores: true);
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(drafts, (
      call,
    ) async {
      if (call.method == "load") return kept[call.arguments];
      final [Object? key, Object? value] = call.arguments as List<Object?>;
      if (value == null) {
        kept.remove(key);
      } else {
        kept[key! as String] = value as Uint8List;
      }
      // At no moment are the words in neither the draft nor the copy.
      final bool there =
          chat.copies.containsValue("Second thought") ||
          kept.values.any(
            (bytes) => latin1.decode(bytes).contains("Second thought"),
          );
      typed |= there;
      lost |= typed && !there;
      return null;
    });
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        drafts,
        null,
      ),
    );
    MediaDrafts.reset();
    await chat.open(t);
    final gate = Completer<void>();
    chat.hold = gate.future;
    await write(t, "First thought");
    await t.enterText(find.byType(EditableText), "Second thought");
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.byTooltip("Send message"));
    await t.pumpAndSettle();
    await write(t, "Third thought");
    await t.enterText(find.byType(EditableText), "Still typing");
    await t.pump(const Duration(seconds: 1));
    check(chat.calls).length.equals(1);
    check(typed).isTrue();
    check(lost).isFalse();

    chat.code = "offline";
    gate.complete();
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 1));
    check(lost).isFalse();
    check(chat.copies).isEmpty();
    check(bar(t))
        .equals("First thought\nSecond thought\nThird thought\nStill typing");
  });

  group("an unsent draft", () {
    const drafts = MethodChannel("dev.petalnet.loom/media_drafts");
    late Map<String, Uint8List> kept;

    /// Whose the files of the drafts are.
    final String files = _Chat().userId();

    /// While set, nothing saved can be read.
    Completer<void>? reading;

    /// Whose saved drafts the phone fails to read.
    String? broken;

    /// Whether the phone has no room for a draft's words.
    late bool full;

    /// Drafts moved out of the way.
    late Map<String, Uint8List> aside;
    setUp(() {
      aside = {};
      full = false;
      kept = {};
      reading = null;
      broken = null;
    });

    Future<_Chat> run(WidgetTester t) async {
      // The phone closed the app: what the old run does as it goes is lost.
      final Map<String, Uint8List> before = Map.of(kept);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
      kept
        ..clear()
        ..addAll(before);
      MediaDrafts.reset();
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(drafts, (
        call,
      ) async {
        if (call.method == "load") {
          await reading?.future;
          final key = call.arguments! as String;
          if ((jsonDecode(key) as List<Object?>)[1] == broken) {
            throw PlatformException(code: "draft_unavailable");
          }
          return kept[key];
        }
        final [Object? key, Object? value] = call.arguments as List<Object?>;
        if (full && value != null && "$key".contains(_words)) {
          throw PlatformException(code: "full");
        }
        if (call.method == "replace") {
          aside.putIfAbsent(key! as String, () => kept[key]!);
        }
        value == null
            ? kept.remove(key)
            : kept[key! as String] = value as Uint8List;
        return null;
      });
      addTearDown(
        () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          drafts,
          null,
        ),
      );
      final chat = _Chat(held: true, stores: true);
      await chat.open(t);
      return chat;
    }

    /// Closed on two texts and a file still to be sent, then opened again with
    /// what was saved of them still to be read.
    @Dependencies([Composer])
    Future<_Chat> closedOn(WidgetTester t, {bool file = false}) async {
      await run(t);
      if (file) composer(t).addPhotos([pdf("a.pdf")]);
      await t.enterText(
        find.byType(EditableText),
        "Second thought\nThird thought${file ? "\nThe lease" : ""}",
      );
      await t.pump(const Duration(seconds: 1));
      reading = Completer();
      return await run(t);
    }

    Future<void> read(WidgetTester t) async {
      reading!.complete();
      reading = null;
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 1));
    }

    testWidgets("that can't be saved is sent, and nothing says otherwise", (
      t,
    ) async {
      final _Chat chat = await run(t);
      full = true;
      await write(t, "On my way");
      await t.pump(const Duration(seconds: 1));
      check(chat.calls.map((c) => c["text"])).deepEquals(["On my way"]);
      check(bar(t)).equals("");
      check(find.text("Could not save this draft.")).findsNothing();
    });

    testWidgets("joins what was typed before it could be read", (t) async {
      await closedOn(t);
      check(bar(t)).equals("");
      await t.enterText(find.byType(EditableText), "Still typing");
      await t.pump(const Duration(seconds: 1));
      await read(t);
      check(bar(t)).equals("Second thought\nThird thought\nStill typing");
      await run(t);
      check(bar(t)).equals("Second thought\nThird thought\nStill typing");
    });

    testWidgets("comes back after an edit started before it was read", (
      t,
    ) async {
      await closedOn(t);
      await menu(t, "Mine");
      await tap(t, "Edit");
      await read(t);
      check(bar(t)).equals("Mine");
      await t.tap(find.byTooltip("Cancel edit"));
      await t.pumpAndSettle();
      check(bar(t)).equals("Second thought\nThird thought");
    });

    testWidgets("is kept when the chat is left before it was read", (t) async {
      await closedOn(t);
      await t.enterText(find.byType(EditableText), "Still typing");
      await t.pump(const Duration(seconds: 1));
      await t.pumpWidget(const SizedBox());
      await read(t);
      await run(t);
      check(bar(t)).equals("Second thought\nThird thought\nStill typing");
    });

    testWidgets("with files joins what was picked before it was read", (
      t,
    ) async {
      await closedOn(t, file: true);
      composer(t).addPhotos([pdf("b.pdf")]);
      await t.enterText(find.byType(EditableText), "The keys");
      await t.pump(const Duration(seconds: 1));
      await read(t);
      const lease = "Second thought\nThird thought\nThe lease";
      @Dependencies([Composer])
      List<(String, String)> staged() => [
        for (final f in composer(t).staged()) (f.file.name, f.caption),
      ];
      check(staged()).deepEquals([("b.pdf", "The keys"), ("a.pdf", lease)]);
      // Neither failed here, so nothing says so.
      check(find.text("Retry failed attachments")).findsNothing();
      await run(t);
      check(staged()).deepEquals([("b.pdf", "The keys"), ("a.pdf", lease)]);
    });

    testWidgets("keeps a file that failed while the bar was taken", (t) async {
      final _Chat chat = await run(t);
      final gate = Completer<void>();
      chat.hold = gate.future;
      await write(t, "First thought");
      await attach(t, ["a.pdf", "b.pdf"], "The lease");
      await menu(t, "Mine");
      await tap(t, "Edit");
      chat.code = "offline";
      gate.complete();
      await t.pumpAndSettle();
      check(bar(t)).equals("Mine");
      // Only the draft holds them now, and the app is closed on the edit.
      check(chat.copies).isEmpty();
      await run(t);
      check(composer(t).staged().map((f) => (f.file.name, f.caption)))
          .deepEquals([("a.pdf", "The lease\nFirst thought"), ("b.pdf", "")]);
    });

    /// Sends a file that isn't read until the answer is completed.
    @Dependencies([Composer])
    Future<Completer<void>> upload(
      WidgetTester t, [
      String name = "a.pdf",
    ]) async {
      final ready = Completer<void>();
      composer(t).addPhotos([_SlowFile(ready.future, name)]);
      await t.enterText(find.byType(EditableText), "The lease");
      await t.pump(const Duration(seconds: 1));
      await t.tap(find.byTooltip("Send message"));
      await t.pump(const Duration(seconds: 1));
      check(chatContainer(t).read(composerProvider).uploading).isTrue();
      return ready;
    }

    /// Leaves the chat, then fails the message it was left on.
    Future<_Chat> failOnceLeft(WidgetTester t) async {
      final _Chat chat = await run(t);
      final gate = Completer<void>();
      chat.hold = gate.future;
      await write(t, "First thought");
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
      chat.code = "offline";
      // The draft it goes back to takes a while to read.
      reading = Completer();
      gate.complete();
      await t.pump(const Duration(seconds: 1));
      check(chat.copies).isNotEmpty();
      await read(t);
      return chat;
    }

    testWidgets("is found again if it failed once its chat was left", (
      t,
    ) async {
      final _Chat left = await failOnceLeft(t);
      check(left.copies).isEmpty();
      // More than one start later, too.
      for (var i = 0; i < 2; i++) {
        final _Chat chat = await run(t);
        check(bar(t)).equals("First thought");
        check(chat.calls).isEmpty();
      }
    });

    testWidgets("is kept apart while the draft it goes to can't be read", (
      t,
    ) async {
      broken = _words;
      final _Chat left = await failOnceLeft(t);
      // Its network is not told to let go of what is saved nowhere else.
      check(left.copies.values).deepEquals(["First thought"]);
    });

    testWidgets("is kept apart until its draft could be saved", (t) async {
      final _Chat chat = await run(t);
      chat.code = "offline";
      full = true;
      await write(t, "First thought");
      await t.pump(const Duration(seconds: 1));
      check(bar(t)).equals("First thought");
      check(chat.copies).isNotEmpty();
      full = false;
      await t.enterText(find.byType(EditableText), "First thought again");
      await t.pump(const Duration(seconds: 1));
      check(chat.copies).isEmpty();
      await run(t);
      check(bar(t)).equals("First thought again");
    });

    testWidgets("holds a text that failed while files were being sent", (
      t,
    ) async {
      final _Chat chat = await run(t);
      final gate = Completer<void>();
      chat.hold = gate.future;
      await write(t, "First thought");
      await write(t, "Second thought");
      final Completer<void> ready = await upload(t);
      chat.code = "offline";
      gate.complete();
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 1));
      check(chatContainer(t).read(composerProvider).uploading).isTrue();
      // The network let go of them, so the draft has them already.
      check(chat.copies).isEmpty();
      check(
        kept.entries
            .where((e) => e.key.contains(_words))
            .map((e) => latin1.decode(e.value)),
      ).single.contains("First thought\nSecond thought");
      chat.code = null;
      ready.complete();
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 1));
      check(sent(chat).last).equals("a.pdf");
      check(composer(t).staged()).isEmpty();
      check(bar(t)).equals("First thought\nSecond thought");
      await run(t);
      check(bar(t)).equals("First thought\nSecond thought");
    });

    testWidgets("is not lost when it is read while files are being sent", (
      t,
    ) async {
      final _Chat chat = await closedOn(t);
      final Completer<void> ready = await upload(t);
      await read(t);
      ready.complete();
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 1));
      check(sent(chat)).deepEquals(["a.pdf"]);
      check(bar(t)).equals("Second thought\nThird thought");
      await run(t);
      check(bar(t)).equals("Second thought\nThird thought");
    });

    testWidgets("outlives a visit during which it can't be read", (t) async {
      await closedOn(t);
      await read(t);
      broken = _words;
      await run(t);
      check(bar(t)).equals("");
      check(find.text("Could not restore this draft.")).findsOne();
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
      broken = null;
      await run(t);
      check(bar(t)).equals("Second thought\nThird thought");
    });

    testWidgets("joins what was typed once it can be read again", (t) async {
      await closedOn(t);
      await read(t);
      broken = _words;
      await run(t);
      await t.enterText(find.byType(EditableText), "Still");
      await t.pump(const Duration(seconds: 1));
      check(bar(t)).equals("Still");
      broken = null;
      await t.enterText(find.byType(EditableText), "Still typing");
      await t.pump(const Duration(seconds: 1));
      await t.pumpAndSettle();
      const all = "Second thought\nThird thought\nStill typing";
      check(bar(t)).equals(all);
      check(find.text("Could not restore this draft.")).findsNothing();
      await t.pump(const Duration(seconds: 1));
      await run(t);
      check(bar(t)).equals(all);
    });

    testWidgets("with files outlives a visit during which it can't be read", (
      t,
    ) async {
      await closedOn(t, file: true);
      await read(t);
      broken = files;
      await run(t);
      check(composer(t).staged()).isEmpty();
      composer(t).addPhotos([pdf("b.pdf")]);
      await t.pumpAndSettle();
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
      broken = null;
      await run(t);
      const lease = "Second thought\nThird thought\nThe lease";
      check(composer(t).staged().map((f) => (f.file.name, f.caption)))
          .deepEquals([("a.pdf", lease)]);
      // Picked while they can't be read, it joins them once they can.
      broken = files;
      await run(t);
      composer(t).addPhotos([pdf("b.pdf")]);
      await t.pumpAndSettle();
      broken = null;
      await t.enterText(find.byType(EditableText), "The keys");
      await t.pump(const Duration(seconds: 1));
      await t.pumpAndSettle();
      final both = [("b.pdf", "The keys"), ("a.pdf", lease)];
      check(composer(t).staged().map((f) => (f.file.name, f.caption)))
          .deepEquals(both);
      await run(t);
      check(composer(t).staged().map((f) => (f.file.name, f.caption)))
          .deepEquals(both);
      check(aside).isEmpty();
    });

    /// Damages every saved draft of [use], as losing its key does.
    void damage(String use) {
      for (final String key in kept.keys.toList()) {
        if ((jsonDecode(key) as List<Object?>)[1] == use) {
          kept[key] = Uint8List.fromList([0]);
        }
      }
    }

    testWidgets("that can never be read makes way for what is typed", (
      t,
    ) async {
      await run(t);
      await t.enterText(find.byType(EditableText), "Before");
      await t.pump(const Duration(seconds: 1));
      damage(_words);
      await run(t);
      check(find.text("Could not restore this draft.")).findsOne();
      await t.enterText(find.byType(EditableText), "After");
      await t.pump(const Duration(seconds: 1));
      check(aside.values).single.deepEquals([0]);
      await run(t);
      check(bar(t)).equals("After");
    });

    testWidgets("that can never be read makes way when the chat is left", (
      t,
    ) async {
      await run(t);
      await t.enterText(find.byType(EditableText), "Before");
      await t.pump(const Duration(seconds: 1));
      damage(_words);
      await run(t);
      await t.enterText(find.byType(EditableText), "After");
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
      await run(t);
      check(bar(t)).equals("After");
      check(aside).length.equals(1);
    });

    testWidgets("with files that can never be read makes way for others", (
      t,
    ) async {
      @Dependencies([Composer])
      List<String> names() => [
        for (final f in composer(t).staged()) f.file.name,
      ];
      await run(t);
      composer(t).addPhotos([pdf("a.pdf")]);
      await t.pump(const Duration(seconds: 1));
      damage(files);
      await run(t);
      composer(t).addPhotos([pdf("b.pdf")]);
      await t.pump();
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
      await run(t);
      check(names()).deepEquals(["b.pdf"]);
      damage(files);
      await run(t);
      composer(t).addPhotos([pdf("c.pdf")]);
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(seconds: 1));
      }
      await run(t);
      check(names()).deepEquals(["c.pdf"]);
    });

    /// Leaves the chat, does [meanwhile], and opens it again in the same run.
    Future<void> reopen(
      WidgetTester t, [
      FutureOr<void> Function()? meanwhile,
    ]) async {
      final Conversation page = t.widget(find.byType(Conversation));
      final NavigatorState navigator = t.state(find.byType(Navigator).first);
      // The inbox stays under the chat, and goes on following the rooms.
      final ProviderContainer app = ProviderScope.containerOf(
        navigator.context,
      );
      final ProviderSubscription<Object?> inbox = app.listen(
        unifiedRoomsProvider(app.read(currentSessionProvider)),
        (_, _) {},
      );
      navigator.pushReplacement(
        MaterialPageRoute<void>(builder: (_) => const SizedBox()),
      );
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 1));
      check(find.byType(Conversation)).findsNothing();
      await meanwhile?.call();
      navigator.pushReplacement(MaterialPageRoute<void>(builder: (_) => page));
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 1));
      inbox.close();
    }

    /// Opens the chat a second time over itself, and returns what closes it.
    Future<Future<void> Function()> over(WidgetTester t) async {
      final Conversation page = t.widget(find.byType(Conversation));
      final NavigatorState navigator = t.state(find.byType(Navigator).first);
      final route = MaterialPageRoute<void>(builder: (_) => page);
      navigator.push(route).ignore();
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 1));
      return () async {
        navigator.pop();
        await t.pumpAndSettle();
        await t.pump(const Duration(seconds: 1));
      };
    }

    testWidgets("outlives a brief failure as the chat is left", (t) async {
      await run(t);
      await t.enterText(find.byType(EditableText), "Before");
      await t.pump(const Duration(seconds: 1));
      broken = _words;
      await run(t);
      await t.enterText(find.byType(EditableText), "After");
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(seconds: 1));
      }
      await reopen(t, () => broken = null);
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(seconds: 1));
      }
      check(aside).isEmpty();
      check(bar(t)).equals("Before\nAfter");
      await run(t);
      check(bar(t)).equals("Before\nAfter");
    });

    testWidgets("with files outlives a brief failure as the chat is left", (
      t,
    ) async {
      await run(t);
      composer(t).addPhotos([pdf("a.pdf")]);
      await t.pump(const Duration(seconds: 1));
      broken = files;
      await run(t);
      composer(t).addPhotos([pdf("b.pdf")]);
      await t.pump(const Duration(seconds: 1));
      await reopen(t, () => broken = null);
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(seconds: 1));
      }
      check(aside).isEmpty();
      check(composer(t).staged().map((f) => f.file.name))
          .deepEquals(["a.pdf", "b.pdf"]);
    });

    testWidgets("typed as saving fails is saved once the phone can", (t) async {
      await run(t);
      await t.enterText(find.byType(EditableText), "After");
      full = true;
      await reopen(t, () => full = false);
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(seconds: 1));
      }
      check(bar(t)).equals("After");
    });

    testWidgets("leaves out files a closed bar is still sending", (t) async {
      final _Chat chat = await run(t);
      final Completer<void> ready = await upload(t);
      await reopen(t);
      check(composer(t).staged()).isEmpty();
      composer(t).addPhotos([pdf("b.pdf")]);
      await t.pump(const Duration(seconds: 1));
      // Closed on it, the app has them both.
      final Map<String, Uint8List> midway = Map.of(kept);
      await reopen(t);
      check(composer(t).staged().map((f) => f.file.name)).deepEquals(["b.pdf"]);
      ready.complete();
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 1));
      check(sent(chat)).deepEquals(["a.pdf"]);
      check(composer(t).staged().map((f) => f.file.name)).deepEquals(["b.pdf"]);
      await reopen(t);
      check(composer(t).staged().map((f) => f.file.name)).deepEquals(["b.pdf"]);
      await run(t);
      check(composer(t).staged().map((f) => f.file.name)).deepEquals(["b.pdf"]);
      kept = midway;
      await run(t);
      check(composer(t).staged().map((f) => (f.file.name, f.caption)))
          .deepEquals([("a.pdf", "The lease"), ("b.pdf", "")]);
    });

    testWidgets("gets a file that can't go out back once", (t) async {
      final _Chat chat = await run(t);
      final Completer<void> ready = await upload(t);
      await reopen(t);
      check(composer(t).staged()).isEmpty();
      chat.code = "offline";
      ready.complete();
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 1));
      check(composer(t).staged().map((f) => (f.file.name, f.caption)))
          .deepEquals([("a.pdf", "The lease")]);
      check(chat.copies).isEmpty();
      await reopen(t);
      check(composer(t).staged()).length.equals(1);
      await run(t);
      check(composer(t).staged()).length.equals(1);
    });

    testWidgets("comes back once when its file can't be read to send", (
      t,
    ) async {
      await run(t);
      final Completer<void> ready = await upload(t);
      await reopen(t);
      ready.completeError(StateError("gone"));
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 1));
      check(composer(t).staged()).length.equals(1);
      await reopen(t);
      check(composer(t).staged()).length.equals(1);
    });

    testWidgets("keeps a returned file's copy until the draft has it", (
      t,
    ) async {
      final _Chat chat = await run(t);
      final gate = Completer<void>();
      chat.hold = gate.future;
      await attach(t, ["a.pdf"], "The lease");
      await reopen(t, () => broken = files);
      chat.code = "offline";
      gate.complete();
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 1));
      check(chat.copies).isNotEmpty();
      broken = null;
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(seconds: 1));
      }
      check(chat.copies).isEmpty();
      check(composer(t).staged().map((f) => (f.file.name, f.caption)))
          .deepEquals([("a.pdf", "The lease")]);
      await run(t);
      check(composer(t).staged()).length.equals(1);
    });

    testWidgets("in a second bar on the chat goes to the first as it closes", (
      t,
    ) async {
      final _Chat chat = await run(t);
      // Sent underneath, and returned while the other is open.
      final gate = Completer<void>();
      chat.hold = gate.future;
      await write(t, "First thought");
      Future<void> Function() back = await over(t);
      chat.code = "offline";
      gate.complete();
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 1));
      check(bar(t)).equals("First thought");
      await back();
      check(bar(t)).equals("First thought");
      // Emptied in the other, it is empty in both.
      back = await over(t);
      await t.enterText(find.byType(EditableText), "");
      composer(t).addPhotos([pdf("a.pdf")]);
      await t.pump(const Duration(seconds: 1));
      await back();
      check(bar(t)).equals("");
      check(composer(t).staged()).length.equals(1);
      await run(t);
      check(bar(t)).equals("");
      check(composer(t).staged()).length.equals(1);
    });

    testWidgets("keeps files picked before a closed bar's were sent", (
      t,
    ) async {
      final _Chat chat = await run(t);
      final Completer<void> ready = await upload(t);
      await reopen(t);
      composer(t).addPhotos([pdf("b.pdf")]);
      await t.pump(const Duration(seconds: 1));
      await reopen(t, ready.complete);
      check(sent(chat)).deepEquals(["a.pdf"]);
      check(composer(t).staged().map((f) => f.file.name)).deepEquals(["b.pdf"]);
      // Closed as the file goes out, with none open to say so.
      final Completer<void> again = await upload(t, "c.pdf");
      await reopen(t);
      composer(t).addPhotos([pdf("d.pdf")]);
      await t.pump(const Duration(seconds: 1));
      await reopen(t, () async {
        again.complete();
        await t.pump(const Duration(seconds: 1));
        await t.pump(const Duration(seconds: 1));
        check(sent(chat)).deepEquals(["a.pdf", "b.pdf", "c.pdf"]);
      });
      check(composer(t).staged().map((f) => f.file.name)).deepEquals(["d.pdf"]);
    });

    testWidgets("returned to a chat that is closed outlives other files sent", (
      t,
    ) async {
      final _Chat chat = await run(t);
      final gate = Completer<void>();
      chat.hold = gate.future;
      await attach(t, ["a.pdf"], "The lease");
      final Completer<void> ready = await upload(t, "b.pdf");
      await reopen(t, () async {
        chat.code = "offline";
        gate.complete();
        await t.pump(const Duration(seconds: 1));
        chat.code = null;
        ready.complete();
        await t.pump(const Duration(seconds: 1));
        await t.pump(const Duration(seconds: 1));
      });
      check(composer(t).staged().map((f) => f.file.name)).deepEquals(["a.pdf"]);
      await run(t);
      check(composer(t).staged().map((f) => f.file.name)).deepEquals(["a.pdf"]);
    });

    testWidgets("returned while the phone can't save joins what was typed", (
      t,
    ) async {
      final _Chat chat = await run(t);
      final gate = Completer<void>();
      chat.hold = gate.future;
      await write(t, "First thought");
      await t.enterText(find.byType(EditableText), "Later");
      full = true;
      await reopen(t, () {
        chat.code = "offline";
        gate.complete();
        full = false;
      });
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(seconds: 1));
      }
      check(bar(t)).equals("First thought\nLater");
      await run(t);
      check(bar(t)).equals("First thought\nLater");
    });

    testWidgets("goes to the bar on top when one under it can't send", (
      t,
    ) async {
      await run(t);
      final Completer<void> ready = await upload(t);
      final Future<void> Function() back = await over(t);
      check(composer(t).staged()).isEmpty();
      composer(t).addPhotos([pdf("b.pdf")]);
      await t.pump(const Duration(seconds: 1));
      final Map<String, Uint8List> midway = Map.of(kept);
      ready.completeError(StateError("gone"));
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 1));
      check(composer(t).staged().map((f) => f.file.name))
          .deepEquals(["b.pdf", "a.pdf"]);
      await back();
      check(composer(t).staged().map((f) => f.file.name))
          .deepEquals(["b.pdf", "a.pdf"]);
      kept = midway;
      await run(t);
      check(composer(t).staged().map((f) => f.file.name))
          .deepEquals(["a.pdf", "b.pdf"]);
    });

    testWidgets("reaches the chat opened again since it was sent", (t) async {
      final _Chat chat = await run(t);
      final gate = Completer<void>();
      chat.hold = gate.future;
      await write(t, "First thought");
      await write(t, "Second thought");
      await reopen(t);
      check(bar(t)).equals("");
      await t.enterText(find.byType(EditableText), "Still typing");
      await t.pump(const Duration(seconds: 1));
      chat.code = "offline";
      gate.complete();
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 1));
      const all = "First thought\nSecond thought\nStill typing";
      check(bar(t)).equals(all);
      check(chat.copies).isEmpty();
      await reopen(t);
      check(bar(t)).equals(all);
      await run(t);
      check(bar(t)).equals(all);
      check(sent(chat)).deepEquals(["First thought", "Second thought"]);
    });

    testWidgets("is not saved over by a chat opened as it comes back", (
      t,
    ) async {
      final _Chat chat = await run(t);
      final gate = Completer<void>();
      chat.hold = gate.future;
      await write(t, "First thought");
      await reopen(t, () {
        chat.code = "offline";
        reading = Completer();
        gate.complete();
        Timer(const Duration(milliseconds: 500), () => reading!.complete());
      });
      check(bar(t)).equals("First thought");
      await reopen(t);
      check(bar(t)).equals("First thought");
      await run(t);
      check(bar(t)).equals("First thought");
    });

    testWidgets("with a file reaches the chat opened again since", (t) async {
      final _Chat chat = await run(t);
      final gate = Completer<void>();
      chat.hold = gate.future;
      await attach(t, ["a.pdf"], "The lease");
      await reopen(t);
      composer(t).addPhotos([pdf("b.pdf")]);
      await t.enterText(find.byType(EditableText), "The keys");
      await t.pump(const Duration(seconds: 1));
      chat.code = "offline";
      gate.complete();
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 1));
      final both = [("b.pdf", "The keys"), ("a.pdf", "The lease")];
      @Dependencies([Composer])
      List<(String, String)> staged() => [
        for (final f in composer(t).staged()) (f.file.name, f.caption),
      ];
      check(staged()).deepEquals(both);
      await reopen(t);
      check(staged()).deepEquals(both);
      check(sent(chat)).deepEquals(["a.pdf"]);
    });
  });

  testWidgets(
    "iMessage uses Loom's chat controls, and a tap opens nothing under a bubble",
    (t) async {
      final chat = _Chat();
      await chat.open(t);
      check(find.byType(TimelineDivider)).findsOne();
      check(find.byType(SwipeToReply)).findsExactly(2);
      check(find.byTooltip("Call")).findsOne();
      check(find.byTooltip("More options")).findsOne();
      await t.tap(find.byTooltip("More options"));
      await t.pumpAndSettle();
      check(find.text("Contact info")).findsNothing();
      check(find.text("Shared media")).findsOne();
      check(find.text("Ghost Mode")).findsOne();
      check(find.text("Chat settings")).findsOne();
      await t.tapAt(const Offset(10, 10));
      await t.pumpAndSettle();
      check(find.text("Message")).findsOne();
      check(find.textContaining("Submitted")).findsNothing();
      // #400: times come from a sideways swipe, never a tap.
      final Rect before = t.getRect(find.text("Mine"));
      await tap(t, "Mine");
      await t.pump(const Duration(milliseconds: 400));
      // What became of it waits with its time, past the edge.
      check(find.textContaining("Sent").hitTestable()).findsNothing();
      check(t.getRect(find.text("Mine"))).equals(before);
      check(chat.calls).isEmpty();
    },
  );

  testWidgets(
    "reply targets the selected incoming message and original route",
    (t) async {
      final chat = _Chat();
      await chat.open(t);
      await menu(t, "Theirs");
      check(find.text("Edit")).findsNothing();
      check(find.text("Undo send")).findsNothing();
      await tap(t, "Reply");
      check(find.byTooltip("Cancel reply")).findsOne();
      await t.enterText(find.byType(EditableText), "Reply body");
      await t.pump();
      await t.tap(find.byTooltip("Send message"));
      await t.pumpAndSettle();
      final Wire call = chat.calls.single;
      check(call["type"]).equals("send");
      check(call["room"]).equals(_room);
      check(call["replyTo"]).equals("two");
      check(call["text"]).equals("Reply body");
      check(find.byTooltip("Cancel reply")).findsNothing();
    },
  );

  testWidgets(
    "the iMessage header uses the inbox contact over the raw handle",
    (t) async {
      final chat = _Chat();
      await chat.open(t);
      check(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.text("Inés Park"),
        ),
      ).findsOne();
    },
  );

  testWidgets(
    "holding a shared tapback shows both people without changing it",
    (t) async {
      final chat = _Chat();
      chat.rows.last = chat.row(
        "two",
        "Theirs",
        reactions: {
          "❤️": [chat.userId(), _peer],
        },
      );
      await chat.open(t);
      await menu(t, "❤️");
      // Your own row is a person like any other, by your account's name,
      // never the word "You" (#401).
      check(find.text("You")).findsNothing();
      check(find.text("avery")).findsOne();
      check(find.text("+14155550123")).findsOne();
      check(find.text("Reply")).findsNothing();
      check(chat.calls).isEmpty();
    },
  );

  testWidgets("holding a tapback shows only that emoji’s sender", (t) async {
    final chat = _Chat();
    chat.rows.last = chat.row(
      "two",
      "Theirs",
      reactions: {
        "❤️": [chat.userId()],
        "👍": [_peer],
      },
    );
    await chat.open(t);
    await menu(t, "👍");
    check(find.text("+14155550123")).findsOne();
    check(find.text("You")).findsNothing();
    check(chat.calls).isEmpty();
  });

  testWidgets(
    "double tap adds love once without re-toggling on a stale snapshot",
    (t) async {
      final chat = _Chat();
      await chat.open(t);
      for (var pair = 0; pair < 2; pair++) {
        await t.tap(find.text("Theirs"));
        await t.pump(const Duration(milliseconds: 80));
        await t.tap(find.text("Theirs"));
        await t.pumpAndSettle();
      }
      check(chat.calls.single["reaction"]).equals("❤️");
    },
  );

  testWidgets(
    "double tap offers choices before replacing an existing tapback",
    (t) async {
      final chat = _Chat();
      chat.rows.last = chat.row(
        "two",
        "Theirs",
        reactions: {
          "👍": [chat.userId()],
        },
      );
      await chat.open(t);
      await t.tap(find.text("Theirs"));
      await t.pump(const Duration(milliseconds: 80));
      await t.tap(find.text("Theirs"));
      await t.pumpAndSettle();
      check(find.byType(Dialog)).findsOne();
      check(chat.calls).isEmpty();
    },
  );

  testWidgets("a tapback that was not confirmed is never tried again", (
    t,
  ) async {
    final chat = _Chat();
    chat.rows.last = chat.row(
      "two",
      "Theirs",
      reactions: {
        "❤️": [chat.userId()],
      },
    );
    await chat.open(t);
    await menu(t, "Theirs");
    chat.code = "send_uncertain";
    await t.tap(find.text("❤️").last);
    await t.pumpAndSettle();
    final Wire call = chat.calls.single;
    check(call["type"]).equals("reaction");
    check(call["targetId"]).equals("two");
    check(call["reaction"]).equals("❤️");
    check(find.textContaining("Reaction not confirmed")).findsOne();
    await t.pump(const Duration(seconds: 10));
    check(chat.calls).length.equals(1);
  });

  testWidgets("edit preserves the composer, and unsend requires confirmation", (
    t,
  ) async {
    final chat = _Chat();
    await chat.open(t);
    await t.enterText(find.byType(EditableText), "Unrelated draft");
    await menu(t, "Mine");
    await tap(t, "Edit");
    await t.enterText(find.byType(EditableText), "Revised");
    await t.pump();
    await t.tap(find.byTooltip("Send message"));
    await t.pumpAndSettle();
    check(chat.calls.single["text"]).equals("Revised");
    check(chat.calls.single["targetId"]).equals("one");
    check(find.text("Unrelated draft")).findsOne();
    await menu(t, "Mine");
    await tap(t, "Delete");
    await tap(t, "Cancel");
    check(chat.calls).length.equals(1);
    await menu(t, "Mine");
    await tap(t, "Delete");
    await tap(t, "Delete");
    check(chat.calls.last["type"]).equals("unsend");
    check(chat.calls.last["targetId"]).equals("one");
  });

  testWidgets("an edit sent twice while it waits goes out once", (t) async {
    final chat = _Chat();
    await chat.open(t);
    await t.enterText(find.byType(EditableText), "Unrelated draft");
    await menu(t, "Mine");
    await tap(t, "Edit");
    final gate = Completer<void>();
    chat.hold = gate.future;
    await t.enterText(find.byType(EditableText), "Revised");
    await t.pump();
    await t.tap(find.byTooltip("Send message"));
    await t.pump();
    await t.tap(find.byTooltip("Send message"));
    await t.pump();
    gate.complete();
    await t.pumpAndSettle();
    check(chat.calls.map((c) => c["type"])).deepEquals(["edit"]);
    check(bar(t)).equals("Unrelated draft");
  });

  testWidgets("a refused edit can be sent again", (t) async {
    final chat = _Chat();
    await chat.open(t);
    await menu(t, "Mine");
    await tap(t, "Edit");
    chat.code = "offline";
    await write(t, "Revised");
    check(find.textContaining("Edit not confirmed")).findsOne();
    check(bar(t)).equals("Revised");
    chat.code = null;
    await t.tap(find.byTooltip("Send message"));
    await t.pumpAndSettle();
    check(chat.calls.map((c) => c["type"])).deepEquals(["edit", "edit"]);
    check(bar(t)).equals("");
  });

  testWidgets("an edit's late answer leaves the edit started since alone", (
    t,
  ) async {
    final chat = _Chat();
    chat.rows.add(chat.row("three", "Also mine", mine: true));
    await chat.open(t);
    await t.enterText(find.byType(EditableText), "Unrelated draft");
    await menu(t, "Mine");
    await tap(t, "Edit");
    final gate = Completer<void>();
    chat.hold = gate.future;
    await write(t, "Revised");
    await t.tap(find.byTooltip("Cancel edit"));
    await t.pumpAndSettle();
    await menu(t, "Also mine");
    await tap(t, "Edit");
    await t.enterText(find.byType(EditableText), "Another");
    gate.complete();
    await t.pumpAndSettle();
    check(bar(t)).equals("Another");
    chat.hold = null;
    await t.tap(find.byTooltip("Send message"));
    await t.pumpAndSettle();
    check(chat.calls.map((c) => (c["targetId"], c["text"])))
        .deepEquals([("one", "Revised"), ("three", "Another")]);
    check(bar(t)).equals("Unrelated draft");
  });

  testWidgets("words changed while an edit waits stay to be sent", (t) async {
    final chat = _Chat();
    await chat.open(t);
    await menu(t, "Mine");
    await tap(t, "Edit");
    final gate = Completer<void>();
    chat.hold = gate.future;
    await write(t, "Revised");
    await t.enterText(find.byType(EditableText), "Revised again");
    gate.complete();
    await t.pumpAndSettle();
    check(bar(t)).equals("Revised again");
    chat.hold = null;
    await t.tap(find.byTooltip("Send message"));
    await t.pumpAndSettle();
    check(chat.calls.map((c) => c["text"]))
        .deepEquals(["Revised", "Revised again"]);
    check(bar(t)).equals("");
  });

  testWidgets("an edit on its way shows, and other words can follow it", (
    t,
  ) async {
    final chat = _Chat();
    await chat.open(t);
    VoidCallback? button() => t
        .widget<IconButton>(
          find.ancestor(
            of: find.byTooltip("Send message"),
            matching: find.byType(IconButton),
          ),
        )
        .onPressed;
    final Finder saving = find.bySemanticsLabel(RegExp("Saving edit"));
    await menu(t, "Mine");
    await tap(t, "Edit");
    check(saving).findsNothing();
    final gate = Completer<void>();
    chat.hold = gate.future;
    await write(t, "Revised");
    check(saving).findsOne();
    check(button()).isNull();
    await t.enterText(find.byType(EditableText), "Revised again");
    await t.pump();
    check(button()).isNotNull();
    await write(t, "Revised again");
    check(button()).isNull();
    // Back to how it was, which the first edit is about to change.
    await write(t, "Mine");
    check(chat.calls.map((c) => c["text"])).deepEquals(["Revised"]);
    gate.complete();
    await t.pumpAndSettle();
    check(chat.calls.map((c) => c["text"]))
        .deepEquals(["Revised", "Revised again", "Mine"]);
    check(saving).findsNothing();
    check(bar(t)).equals("");
    check(find.textContaining("Edit not confirmed")).findsNothing();
  });
}
