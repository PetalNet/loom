import "dart:async";

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:file_selector/file_selector.dart" show openFiles;
import "package:flutter/foundation.dart"
    show TargetPlatform, defaultTargetPlatform, kIsWeb, visibleForTesting;
import "package:flutter/gestures.dart" show kDoubleTapTimeout;
import "package:flutter/services.dart";
import "package:flutter/widgets.dart"
    show AppLifecycleListener, FocusNode, TextEditingController, WidgetsBinding;
import "package:freezed_annotation/freezed_annotation.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:image_picker/image_picker.dart";
import "package:riverpod_annotation/experimental/scope.dart";
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../../shared/storage.dart";
import "../../composer/application/room_drafts.dart";
import "../../composer/data/load_attachment.dart";
import "../../composer/data/location.dart";
import "../../ghost/ghost_store.dart";
import "../../media/data/staged_drafts.dart";
import "../../media/data/voice_recorder.dart";
import "../../media/presentation/review.dart" show ReviewPick;
import "../../networks/chat_adapter.dart";
import "../../networks/registry.dart";
import "../../session/application/account.dart";
import "../../session/data/saved_identity.dart"
    if (dart.library.js_interop) "../../session/data/saved_identity_web.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";
import "../../settings/application/preferences.dart";
import "../presentation/chat_controls.dart";
import "chat.dart";
import "outgoing_typing.dart";

part "composer.freezed.dart";
part "composer.g.dart";

/// What the composer shows besides the text in its field.
@freezed
abstract class ComposerState with _$ComposerState {
  const factory({
    /// The red line above the message bar.
    String? error,

    /// Picked photos waiting for a caption, in pick order.
    @Default(IListConst<XFile>([])) IList<XFile> picks,

    /// Web and desktop: photos browsed in this chat, newest first.
    @Default(IListConst<XFile>([])) IList<XFile> library,
    VoiceDraft? voice,
    @Default(false) bool recording,

    /// Starting or stopping the microphone, or finding the location.
    @Default(false) bool capturing,

    /// Sending attachments, [processed] of [total] done; [retry] offers the
    /// ones that failed again.
    @Default(false) bool uploading,
    @Default(0) int processed,
    @Default(0) int total,
    @Default(false) bool retry,

    /// The attach panel (stock2b, 5) in the keyboard's place.
    @Default(false) bool attaching,

    /// The attach panel just closed for the keyboard, which is still on its
    /// way: its space is kept, so a second tap still hits the toggle.
    @Default(false) bool handoff,

    /// The emoji panel in the keyboard's place (stock1, 3). When [reactTo]
    /// is set, it picks a reaction for that message instead of typing.
    @Default(false) bool panel,
    Event? reactTo,

    /// The message the composer replies to (reply bar A1).
    Event? reply,

    /// Edit happens in the composer: the bar above the field says what is
    /// being edited, the draft holds its text, and send saves it.
    Event? editing,

    /// The words last submitted for [editing], while their answer is still
    /// to come. Sending those again does nothing; others go out after them.
    String? savingEdit,
  }) = _ComposerState;

  const new _();

  bool get hasMedia => voice != null || picks.isNotEmpty;

  /// The bar can't change network now, nor take a reply or an edit.
  bool get busy => uploading || recording || capturing;
}

/// A file for the bar that found it taken, and the recording it was if it was
/// one: its send failed, or it was in a draft that took a while to read.
typedef _Returned = ({ReviewPick pick, VoiceDraft? voice, bool failed});

/// The message bars open now, for a failed send to find its chat's whichever
/// bar it was sent from, and what they share about the rooms (#447).
class _Bars {
  final open = <Composer>[];

  /// The failed sends stacked at the top of each room's bar, to tell them from
  /// what was typed there since.
  final handedBack = <String, String>{};

  /// What is still being added to a room's saved draft. A bar that opens on
  /// the room reads the draft after it, or it would save over it.
  final _adding = <String, Future<void>>{};

  Composer? at(String room) =>
      open.where((bar) => bar._route.roomId == room).lastOrNull;

  Future<void>? adding(String room) => _adding[room];

  /// One at a time: each reads the saved draft the one before it wrote.
  Future<void> add(String room, Future<void> Function() write) async {
    final Future<void>? before = _adding[room];
    final done = Completer<void>();
    _adding[room] = done.future;
    await before;
    try {
      await write();
    } finally {
      if (identical(_adding[room], done.future)) {
        unawaited(_adding.remove(room));
      }
      done.complete();
    }
  }
}

final Provider<_Bars> _barsProvider = Provider((_) => _Bars());

/// The open chat's composer: its draft in the network being sent on, what is
/// staged beside it, and sending.
@Riverpod(
  dependencies: [currentChat, PickedRoute, chatRoute, shownRoom, chatControls],
)
class Composer extends _$Composer {
  late LoomSession _session;
  late ChatControls _controls;
  late NetworkRegistry _registry;
  late Endpoint _route;

  /// The rooms of on-device bridges. Kept here because the draft is saved
  /// while the chat closes, when no provider can be read.
  late ISet<String> _onDevice;
  late RoomDrafts _drafts;
  late _Bars _bars;
  late bool _persistMedia;
  late ProviderSubscription<Control> _policy;

  /// What was last set, which stays readable while the chat closes.
  ComposerState _now = const ComposerState();
  final _typing = OutgoingTyping();

  @override
  ComposerState build() {
    _session = ref.read(currentSessionProvider);
    _controls = ref.watch(chatControlsProvider);
    ref
      ..listen(
        networkRegistryProvider(_session),
        fireImmediately: true,
        (_, next) => _registry = next,
      )
      ..listen(
        chatRouteProvider,
        fireImmediately: true,
        (_, next) => _route = next,
      )
      ..listen(
        roomMapProvider(_session).select(
          (rooms) => ISet({
            for (final r in rooms.value?.values ?? const <RoomSummary>[])
              if (r.localBridge) r.id,
          }),
        ),
        fireImmediately: true,
        (_, next) => _onDevice = next,
      );
    // Opened again on another room, or the person's routes changed. Providers
    // can't change while widgets build.
    ref.listen(currentChatProvider, (was, next) {
      final String? room = next.room == was?.room ? null : next.room;
      scheduleMicrotask(() {
        if (ref.mounted) _follow(room);
      });
    });
    _drafts = RoomDrafts(ref.read(deviceSettingsProvider), _session.userId());
    _persistMedia =
        _session.storesOnDevice &&
        (kIsWeb || defaultTargetPlatform == TargetPlatform.android);
    // Ghost Mode or the typing setting turning off stops a typing notice
    // already sent.
    _policy = ref.listen(controlProvider(_session), (_, policy) {
      if (!_typingAllowed(policy)) _typing.stop();
    });
    ref
      ..listen(ghostProvider(_session), (_, ghost) {
        if (ghost.isRoomProtected(_route.roomId)) _typing.stop();
      })
      ..listen(typingPreferenceProvider, (_, enabled) {
        if (!enabled) _typing.stop();
      });
    _bars = ref.read(_barsProvider)..open.add(this);
    final Event? reply = _loadDraft();
    _controls.text.follow();
    _draft.addListener(queueDraft);
    _controls.text.field.addListener(_stopTypingOffField);
    final lifecycle = AppLifecycleListener(
      onInactive: _typing.stop,
      onHide: () {
        _typing.stop();
        if ((_draftTimer?.isActive ?? false) || _draftFailed || _mediaFailed) {
          saveDraft(last: true);
        }
        _syncDrafts();
      },
    );
    final void Function() stopPageListener = onPageExit(() {
      _typing.stop();
      saveDraft(last: true);
    });
    ref.onDispose(() {
      _typing.stop();
      lifecycle.dispose();
      _handoff?.cancel();
      _draft.removeListener(queueDraft);
      _controls.text.field.removeListener(_stopTypingOffField);
      _bars.open.remove(this);
      _leave();
      _syncDrafts();
      stopPageListener();
    });
    // Both look at the state, which is there once this returns.
    scheduleMicrotask(() {
      if (!ref.mounted) return;
      unawaited(_restoreMedia());
      unawaited(_preferDraft());
    });
    return _now = ComposerState(reply: reply);
  }

  void _set(ComposerState next) {
    _now = next;
    if (ref.mounted) state = next;
    if (_returned.isNotEmpty) scheduleMicrotask(_takeBack);
  }

  /// Shows [next], as a test's stand-in for the microphone or an upload.
  @visibleForTesting
  void show(ComposerState next) => _set(next);

  /// The red line above the message bar.
  void report(String? error) => _set(_now.copyWith(error: error));

  TextEditingController get _draft => _controls.text.draft;
  FocusNode get _field => _controls.text.field;
  ChatAdapter _chat(String room) => _registry.forRoom(room).chat;
  bool get _readOnly => _cannotSend(_route.roomId);

  /// Imported history, or an on-device bridge's room: that bridge's messages
  /// never pass through the server, so nothing can be sent from here (#146).
  bool _cannotSend(String room) =>
      _chat(room).readOnly || _onDevice.contains(room);
  void _tick() => ref.read(preferencesProvider.notifier).tick();

  bool _carries(String room, bool Function(RoomSummary) feature) =>
      ref.read(roomMapProvider(_session)).carries(room, feature);

  // Typing notices.

  void _stopTypingOffField() {
    if (!_field.hasFocus) _typing.stop();
  }

  /// Ghost Mode and the typing setting (device-wide or this room's) allow
  /// sending typing notices here.
  bool _typingAllowed(Control policy) =>
      !ref.read(ghostProvider(_session)).isRoomProtected(_route.roomId) &&
      policy.value(
        "typing",
        ref.read(typingPreferenceProvider),
        scope: roomScope(_route.roomId),
      );

  /// The user typed, rather than a draft loading.
  void typed(String value) {
    _touched++;
    if (_readOnly) return;
    if (_now.editing != null ||
        _now.recording ||
        _now.uploading ||
        value.trim().isEmpty ||
        !_typingAllowed(_policy.read())) {
      _typing.stop();
      return;
    }
    _typing.input(_registry.forRoom(_route.roomId), _route.roomId);
  }

  // Drafts.

  /// Counts what the user did, so a delayed draft read never overrides it.
  int _touched = 0;
  Timer? _draftTimer;

  // Rooms whose saved draft has yet to go to the account. It follows a pause
  // in typing rather than every save, and goes at once on leaving the chat.
  final _unsynced = <String>{};
  Timer? _syncTimer;
  final _draftTickets = <String, Object>{};

  /// The room's saved draft is still to be read. Nothing is saved over it
  /// until then: it can hold messages already sent off once, which are
  /// nowhere else (#447).
  bool _loadingDraft = false;

  /// Reading it failed, [_draftTries] times since the room was opened. It is
  /// read again once there is something to save, and set aside for that if it
  /// can't be read then either: the bar could never save anything otherwise.
  bool _draftFailed = false;
  int _draftTries = 0;
  static const _unreadDraft = "Could not restore this draft.";

  /// Failed sends that came back while files were being sent. The bar is set
  /// anew when those are done, and gets this then.
  ChatDraft? _held;

  /// What belongs in the room's saved draft, whatever has the bar just now.
  ChatDraft get _words => _now.editing != null
      ? (text: _beforeEdit?.$1.text ?? "", reply: _beforeEdit?.$2)
      : _sending != null
      ? _held ?? (text: "", reply: null)
      : (text: _now.hasMedia ? "" : _draft.text, reply: _now.reply);

  // Probe existing route-scoped drafts only on first opening a combined
  // contact. A user interaction always wins over a delayed storage read.
  Future<void> _preferDraft() async {
    final List<Endpoint> routes = ref.read(currentChatProvider).person.routes;
    if (ref.read(shownRoomProvider) != null ||
        routes.length < 2 ||
        _now.reply != null ||
        _draft.text.isNotEmpty) {
      return;
    }
    final int touched = _touched;
    @Dependencies([shownRoom])
    bool untouched() =>
        ref.mounted &&
        touched == _touched &&
        ref.read(shownRoomProvider) == null &&
        !_field.hasFocus &&
        _now.editing == null &&
        _draft.text.isEmpty &&
        _now.reply == null &&
        !_now.hasMedia &&
        !_now.busy &&
        !_now.attaching &&
        !_now.panel;
    for (final Endpoint candidate in [
      _route,
      ...routes.where((r) => r.roomId != _route.roomId),
    ]) {
      if (!untouched()) return;
      final String room = candidate.roomId;
      final ChatAdapter adapter = _chat(room);
      if (_cannotSend(room)) continue;
      try {
        final ChatDraft saved = await adapter.load(_drafts, room);
        if (!untouched()) return;
        if (saved.text.isEmpty &&
            saved.reply == null &&
            (!_persistMedia ||
                (await StagedDrafts.load(
                  adapter.draftOwner,
                  room,
                )).items.isEmpty)) {
          continue;
        }
        if (untouched() &&
            room != _route.roomId &&
            ref
                .read(currentChatProvider)
                .person
                .routes
                .any((r) => r.roomId == room)) {
          _activate(candidate);
        }
        return;
      } on Object {
        // Never replace an unreadable draft. A manual switch can retry it.
        return;
      }
    }
  }

  /// Has an unreadable draft, tried [tries] times, read again while the bar
  /// has something to save, so that needn't wait for more typing.
  void _readAgain(int tries) {
    if (tries > 2 ||
        (_draftTimer?.isActive ?? false) ||
        !(_says(_words) || _now.hasMedia || _returned.isNotEmpty)) {
      return;
    }
    _draftTimer = Timer(const Duration(seconds: 2), saveDraft);
  }

  /// Saves what the bar holds. A draft that couldn't be read is set aside for
  /// it on the second try, or at once if this may be the [last] chance.
  void saveDraft({bool last = false}) {
    _draftTimer?.cancel();
    if (_now.editing != null || _now.uploading) return;
    final String room = _route.roomId;
    if (_cannotSend(room)) return;
    _saveWords(last: last);
    if (!_loadingDraft) {
      _unsynced.add(room);
      _syncTimer?.cancel();
      _syncTimer = Timer(const Duration(seconds: 2), _syncDrafts);
    }
    unawaited(_storeMedia(last: last));
  }

  static bool _says(ChatDraft draft) =>
      draft.text.trim().isNotEmpty || draft.reply != null;

  /// Failed sends that are back in the bar and yet to be saved with its
  /// draft. Their network keeps a copy of each until then (#447).
  List<String> _owed = [];

  /// Lets the network go of the [owed] texts the saved draft now holds.
  void _settle(String room, List<String> owed, List<String> held) {
    for (final text in held) {
      if (owed.remove(text)) _chat(room).handedBack(room, text);
    }
  }

  /// Saves [_words], or first reads the draft they would replace.
  void _saveWords({bool last = false}) {
    final String room = _route.roomId;
    final ChatDraft words = _words;
    if (!_loadingDraft) {
      // Files have the bar's words with them, which [_storeMedia] saves.
      final bool apart =
          _now.hasMedia && _now.editing == null && _sending == null;
      unawaited(_saveText(room, words.text, words.reply, apart ? null : _owed));
    } else if (_draftFailed && _says(words)) {
      _draftFailed = false;
      final Object ticket = _draftTickets[room] = Object();
      unawaited(
        _finishRestore(
          room,
          Future.sync(
            () =>
                _chat(room)
                    .load(_drafts, room, orAside: last || _draftTries > 1),
          ),
          ticket,
        ),
      );
    }
  }

  /// Saves the bar as its room is left. What is in it joins a draft that is
  /// still to be read, as it would have in the bar.
  void _leave() {
    // Joining it below reads it again, so saving needn't.
    _draftFailed = _mediaFailed = false;
    saveDraft();
    final String room = _route.roomId;
    if (!_cannotSend(room)) {
      final ChatDraft words = _words;
      if (_loadingDraft && _says(words)) {
        final List<String> owed = _owed;
        unawaited(
          _bars.add(room, () => _addText(room, words.text, words.reply, owed)),
        );
      }
      if (_loadingMedia) {
        final VoiceDraft? voice = _now.voice;
        _keep(room, [
          // Those being sent are still to be handed over, or handed back.
          if (_sending == null)
            for (final pick in staged())
              (pick: pick, voice: voice, failed: false),
          ..._returned,
        ]);
        _returned.clear();
      }
    }
    // They are saved with what is staged, and with every file still to go out
    // of a batch being sent.
    if (_sending == null) _returned.clear();
  }

  void _syncDrafts() {
    _syncTimer?.cancel();
    for (final String room in _unsynced) {
      // A draft that can't sync now stays on this device and is retried.
      unawaited(_chat(room).syncDraft(_drafts, room).catchError((Object _) {}));
    }
    _unsynced.clear();
  }

  void queueDraft() {
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(milliseconds: 300), saveDraft);
  }

  /// Saves [text] as the room's draft, with what it is [owed] in it.
  Future<void> _saveText(
    String room,
    String text,
    Event? reply, [
    List<String>? owed,
  ]) async {
    final held = <String>[...?owed];
    try {
      await _chat(room).save(_drafts, room, (text: text, reply: reply));
      if (owed != null) _settle(room, owed, held);
    } on Object {
      if (ref.mounted && _route.roomId == room) {
        report("Could not save this draft.");
      }
    }
  }

  Future<void> _finishRestore(
    String room,
    Future<ChatDraft> loading,
    Object ticket,
  ) async {
    bool here() =>
        ref.mounted && _route.roomId == room && _draftTickets[room] == ticket;
    final ChatDraft saved;
    try {
      saved = await loading;
    } on Object {
      if (!here()) return;
      _draftFailed = true;
      report(_unreadDraft);
      return _readAgain(++_draftTries);
    }
    if (!here()) return;
    _loadingDraft = false;
    if (_now.error == _unreadDraft) report(null);
    if (_draft.text.isEmpty && _now.editing == null && !_now.hasMedia) {
      _draft.text = saved.text;
      _set(_now.copyWith(reply: _now.reply ?? saved.reply));
    } else if (saved.text.trim().isNotEmpty) {
      // Older than what was typed or picked meanwhile, so it goes above.
      _takeText(saved.text, saved.reply);
    } else if (_now.editing != null || _sending != null) {
      _saveWords();
    } else {
      saveDraft();
    }
  }

  /// Puts this room's saved draft in the field and returns its reply. What
  /// takes longer to read follows.
  Event? _loadDraft() {
    final String room = _route.roomId;
    _loadingDraft = _draftFailed = false;
    _draftTries = 0;
    // What the last bar still owed stays with its network.
    _owed = [];
    final Event? pending = ref.read(pendingRepliesProvider).remove(room);
    final ChatAdapter adapter = _chat(room);
    if (_cannotSend(room)) {
      _draft.clear();
      return pending;
    }
    final FutureOr<ChatDraft> saved =
        _bars.adding(room)?.then((_) => adapter.load(_drafts, room)) ??
        adapter.load(_drafts, room);
    final Object ticket = _draftTickets[room] = Object();
    if (saved is Future<ChatDraft>) {
      _draft.clear();
      _loadingDraft = true;
      unawaited(_finishRestore(room, saved, ticket));
      return pending;
    }
    _draft.text = saved.text;
    final Event? reply = pending ?? saved.reply;
    unawaited(_takeNewer(room, adapter, saved.text, reply, ticket));
    return reply;
  }

  /// Swaps in a newer draft from beyond this device, unless the composer has
  /// been touched since it opened on [text] and [reply].
  Future<void> _takeNewer(
    String room,
    ChatAdapter adapter,
    String text,
    Event? reply,
    Object ticket,
  ) async {
    final ChatDraft? newer;
    try {
      newer = await adapter.newerDraft(_drafts, room);
    } on Object {
      return;
    }
    if (newer == null ||
        !ref.mounted ||
        _route.roomId != room ||
        _draftTickets[room] != ticket ||
        _draft.text != text ||
        !identical(_now.reply, reply) ||
        _now.editing != null ||
        _now.uploading ||
        _now.hasMedia) {
      return;
    }
    _draft.text = newer.text;
    _set(_now.copyWith(reply: newer.reply));
  }

  // Staged attachments.

  final _captions = Map<XFile, String>.identity();
  bool _storedMedia = false;

  /// The same as [_loadingDraft], for the files.
  bool _loadingMedia = false;
  bool _mediaFailed = false;
  int _mediaTries = 0;
  static const _unreadMedia = "Could not restore attachments.";
  int _generation = 0;
  String get _draftOwner => _chat(_route.roomId).draftOwner;

  /// What is staged, each with its caption: the field holds the first's.
  List<ReviewPick> staged() => [
    if (_now.voice case final v?) (file: v.file, caption: _draft.text),
    for (final (i, file) in _now.picks.indexed)
      (file: file, caption: i == 0 ? _draft.text : _captions[file] ?? ""),
  ];

  /// Stages what the room's draft holds, or tries that [again].
  Future<void> _restoreMedia({bool again = false, bool last = false}) async {
    _loadingMedia = _mediaFailed = false;
    if (!again) _mediaTries = 0;
    if (!_persistMedia || _readOnly) return;
    final int version = ++_generation;
    final String room = _route.roomId;
    final String text = _draft.text;
    _loadingMedia = true;
    try {
      final StagedMedia saved = await StagedDrafts.load(
        _draftOwner,
        room,
        orAside: last || _mediaTries > 1,
      );
      if (!ref.mounted || version != _generation) return;
      _loadingMedia = false;
      if (_now.error == _unreadMedia) report(null);
      final VoiceDraft? voice = switch (saved.voiceMs) {
        final int ms => VoiceDraft(
          file: saved.items.single.file,
          durationMs: ms,
          bars: saved.voiceBars,
        ),
        null => null,
      };
      if (saved.items.isEmpty) {
        // What was picked meanwhile is still to be saved.
        if (_now.hasMedia || _returned.isNotEmpty) saveDraft();
        return;
      }
      _storedMedia = true;
      if (_now.hasMedia ||
          _now.editing != null ||
          _now.recording ||
          _now.capturing ||
          _draft.text != text) {
        // The bar was used meanwhile, so they join what it holds.
        _returned.insertAll(0, [
          for (final pick in saved.items)
            (pick: pick, voice: voice, failed: false),
        ]);
        _takeBack();
        if (_returned.isNotEmpty) unawaited(_storeMedia());
      } else if (voice != null) {
        _set(_now.copyWith(voice: voice));
        _draft.text = saved.items.single.caption;
      } else {
        stage(saved.items);
      }
    } on Object {
      if (ref.mounted && version == _generation) {
        _mediaFailed = true;
        report(_unreadMedia);
        _readAgain(++_mediaTries);
      }
    }
  }

  /// The files being sent that are still to be handed over.
  List<ReviewPick>? _sending;

  /// Saves the bar's files, and those waiting for the bar with them.
  Future<void> _storeMedia({bool last = false}) async {
    final bool holds = _now.hasMedia || _returned.isNotEmpty;
    if (!_persistMedia || (!_storedMedia && !holds)) return;
    if (_loadingMedia) {
      if (_mediaFailed && holds) {
        await _restoreMedia(again: true, last: last);
      }
      return;
    }
    final int version = ++_generation;
    _storedMedia = holds;
    final String room = _route.roomId;
    final List<String> owed = _owed;
    final held = <String>[if (_now.hasMedia && _sending == null) ...owed];
    try {
      await _saveStaged(_draftOwner, room, _sending ?? staged(), _now.voice);
      _settle(room, owed, held);
    } on Object {
      if (ref.mounted && version == _generation) {
        _storedMedia = true;
        report(
          "Could not save this draft. Keep the chat open. The limit is 32 MB.",
        );
      }
    }
  }

  Future<void> _saveStaged(
    String owner,
    String room,
    List<ReviewPick> items, [
    VoiceDraft? voice,
  ]) {
    // One recording by itself comes back as one.
    final VoiceDraft? only =
        voice ?? (items.isEmpty ? _returned.singleOrNull?.voice : null);
    return StagedDrafts.save(
      owner,
      room,
      [...items, for (final file in _returned) file.pick],
      only?.durationMs,
      only?.bars,
    );
  }

  /// Stages exactly [items], the first's caption in the field.
  void stage(List<ReviewPick> items) {
    _captions
      ..clear()
      ..addEntries(items.map((item) => MapEntry(item.file, item.caption)));
    _set(_now.copyWith(picks: items.map((item) => item.file).toIList()));
    _draft.text = items.firstOrNull?.caption ?? "";
  }

  bool get _canPick =>
      !_readOnly &&
      !_now.uploading &&
      !_now.recording &&
      _now.voice == null &&
      _now.editing == null;

  void togglePick(XFile x) {
    if (!_canPick) return;
    final IList<XFile> picks = _now.picks;
    final int i = picks.contains(x)
        ? picks.indexOf(x)
        : picks.indexWhere((p) => p.path == x.path);
    if (i >= 0) {
      final String typed = _draft.text;
      stage(staged()..removeAt(i));
      // What was typed captions the next photo, unless it has its own.
      if (i == 0 && _draft.text.isEmpty) _draft.text = typed;
      if (_now.picks.isEmpty) _set(_now.copyWith(retry: false));
    } else {
      _set(_now.copyWith(picks: picks.add(x)));
    }
    saveDraft();
  }

  void addPhotos(List<XFile> files) {
    if (!_canPick) return;
    _set(
      _now.copyWith(
        library: _now.library.insertAll(0, files),
        picks: _now.picks.addAll(files),
      ),
    );
    saveDraft();
  }

  Future<void> browse() async {
    if (_readOnly) return;
    try {
      final List<XFile> files = await ImagePicker().pickMultipleMedia();
      if (ref.mounted && files.isNotEmpty) addPhotos(files);
    } on Object {
      if (ref.mounted) report("Could not open these photos.");
    }
  }

  Future<void> takePhoto() async {
    if (_readOnly) return;
    try {
      final XFile? f = await ImagePicker().pickImage(
        source: ImageSource.camera,
      );
      if (ref.mounted && f != null) addPhotos([f]);
    } on Object {
      if (ref.mounted) report("Could not open the camera.");
    }
  }

  Future<void> pickFiles() async {
    if (_readOnly) return;
    try {
      final List<XFile> picked = await openFiles();
      if (ref.mounted && picked.isNotEmpty && _canPick) {
        _set(_now.copyWith(picks: _now.picks.addAll(picked), attaching: false));
        saveDraft();
      }
    } on Object {
      if (ref.mounted) report("Could not open this file.");
    }
  }

  void insert(String value) {
    if (!_readOnly) _controls.text.insert(value);
  }

  /// Location from the attach panel: the browser or Android asks for
  /// permission on this tap, then [confirm] shows exactly what Loom will
  /// send and where: it goes to that chat even if another is picked
  /// meanwhile.
  Future<void> shareLocation(
    Future<bool> Function(GeoPoint point, Endpoint route) confirm,
  ) async {
    final Endpoint route = _route;
    if (_readOnly || !_carries(route.roomId, (r) => r.locations)) return;
    if (_now.capturing) return;
    _set(_now.copyWith(capturing: true, error: null));
    try {
      final GeoPoint point = await currentLocation();
      if (!ref.mounted) return;
      if (!await confirm(point, route) || !ref.mounted) return;
      final String? issue = await _chat(route.roomId)
          .location(route.roomId, "Location: ${coords(point)}", geoUri(point));
      if (!ref.mounted) return;
      _set(_now.copyWith(error: issue ?? _now.error, attaching: false));
    } on LocationUnavailable catch (e) {
      if (ref.mounted) report(e.reason);
    } on Object {
      if (ref.mounted) report("Could not get your location.");
    } finally {
      if (ref.mounted) _set(_now.copyWith(capturing: false));
    }
  }

  /// Starts [poll] in [room], the chat its form was opened for (#237). False
  /// when it was not taken, which the form says.
  Future<bool> sendPoll(String room, PollDraft poll) async {
    final ChatAdapter chat = _chat(room);
    if (!chat.canPoll(ref.read(roomMapProvider(_session)).value?[room])) {
      return false;
    }
    try {
      await chat.poll(room, poll);
    } on Object {
      return false;
    }
    if (ref.mounted) _set(_now.copyWith(error: null, attaching: false));
    return true;
  }

  /// Starts the microphone, stops it into a draft, or drops both.
  Future<void> record({bool discard = false}) async {
    if (_readOnly) return;
    if (_now.capturing ||
        _now.uploading ||
        _now.editing != null ||
        _now.picks.isNotEmpty) {
      return;
    }
    _typing.stop();
    _set(_now.copyWith(capturing: true, error: null, attaching: false));
    try {
      if (discard) {
        if (_now.recording) await _controls.recorder.cancel();
        if (!ref.mounted) return;
        _set(_now.copyWith(voice: null, recording: false));
        _draft.clear();
      } else if (_now.recording) {
        final VoiceDraft voice = await _controls.recorder.stop();
        if (!ref.mounted) return;
        _set(_now.copyWith(voice: voice, recording: false));
      } else if (await _controls.recorder.start()) {
        _set(_now.copyWith(recording: true));
      } else {
        report("Microphone permission is needed to record.");
      }
      if (ref.mounted) saveDraft();
    } on Object {
      _set(
        _now.copyWith(
          recording: false,
          error: "Could not capture this attachment.",
        ),
      );
    } finally {
      _set(_now.copyWith(capturing: false));
    }
  }

  // The panels in the keyboard's place.

  Timer? _handoff;

  /// The add button opens the attach panel; with the panel open it is the
  /// keyboard button that closes it (stock2b, 5). A computer shows the
  /// panel as a popover over the add button. [inline] keeps the panel's
  /// space until Android's keyboard takes it.
  void attach({required bool inline}) {
    if (_readOnly) return;
    _tick();
    _handoff?.cancel();
    if (_now.attaching) {
      // A second tap should still hit the toggle before Android delivers
      // its first IME inset. Release the space even without a soft keyboard.
      if (inline) {
        _handoff = Timer(
          kDoubleTapTimeout,
          () => _set(_now.copyWith(handoff: false)),
        );
      }
      _set(_now.copyWith(attaching: false, handoff: inline));
      _field.requestFocus();
    } else {
      _field.unfocus();
      _set(
        _now.copyWith(
          attaching: true,
          panel: false,
          error: null,
          handoff: false,
        ),
      );
    }
  }

  void closePanels() => _set(_now.copyWith(panel: false, attaching: false));

  /// The attach popover closed: typing goes on in the field.
  void closeAttach() {
    if (!_now.attaching) return;
    _set(_now.copyWith(attaching: false));
    _field.requestFocus();
  }

  /// The emoji button, and Esc in the picker.
  void toggleEmoji({required bool popover}) {
    _tick();
    if (_controls.emojiMenu.isOpen) {
      _controls.emojiMenu.close();
      _field.requestFocus();
    } else if (_now.panel) {
      _set(_now.copyWith(panel: false));
      _field.requestFocus();
    } else {
      openEmoji(null, popover: popover);
    }
  }

  /// Opens the emoji picker: typing when [e] is null, else reacting to [e].
  /// On a computer the picker is a [popover], beside [at] when given.
  void openEmoji(Event? e, {required bool popover, Rect? at}) {
    _field.unfocus();
    _set(_now.copyWith(panel: !popover, attaching: false, reactTo: e));
    if (popover) _controls.openEmojiMenu(at);
    _controls.focusEmoji();
  }

  /// Types [emoji], or returns the message it reacts to.
  Event? pickEmoji(String emoji) {
    final Event? target = _now.reactTo;
    if (_controls.emojiMenu.isOpen) {
      _controls.emojiMenu.close();
      if (target == null) _field.requestFocus();
    }
    if (target == null) {
      insert(emoji);
    } else {
      _set(_now.copyWith(panel: false, reactTo: null));
    }
    return target;
  }

  // The network, reply and edit.

  /// Follows the chat's routes, or the [room] it was opened on again with.
  void _follow(String? room) {
    final List<Endpoint> routes = ref.read(currentChatProvider).person.routes;
    Endpoint? at(String? id) => routes.where((r) => r.roomId == id).firstOrNull;
    final Endpoint? next = at(room) ?? at(_route.roomId);
    if (next?.roomId == _route.roomId) return;
    if (routes.isEmpty || _now.busy) return;
    if (_now.editing != null) cancelEdit();
    _typing.stop();
    _activate(next ?? routes.first);
  }

  void pickRoute(Endpoint r) {
    _touched++;
    if (r == _route || _now.editing != null || _now.busy) return;
    _typing.stop();
    _tick();
    _activate(r);
    _controls.go(r);
  }

  void _activate(Endpoint next) {
    _touched++;
    _leave();
    _generation++;
    ref.read(pickedRouteProvider.notifier).pick(next);
    _route = next;
    _storedMedia = false;
    _set(_now.copyWith(error: null, voice: null));
    stage([]);
    _set(_now.copyWith(reply: _loadDraft()));
    unawaited(_restoreMedia());
  }

  void startReply(Event e) {
    if (!_carries(e.roomId, (r) => r.replies)) return;
    if (!_chat(e.roomId).canReply(e)) {
      return report("This message can no longer receive replies.");
    }
    if (_now.hasMedia || _now.busy) return;
    final here = _route.roomId == e.roomId;
    if (!here) _typing.stop();
    if (_now.editing != null) cancelEdit();
    if (!here) {
      ref.read(pendingRepliesProvider)[e.roomId] = e;
      return pickRoute(
        ref
            .read(currentChatProvider)
            .person
            .routes
            .firstWhere((r) => r.roomId == e.roomId),
      );
    }
    _setReply(e);
    _field.requestFocus();
  }

  void cancelReply() => _setReply(null);

  void _setReply(Event? target) {
    _set(_now.copyWith(reply: target));
    queueDraft();
  }

  (TextEditingValue, Event?)? _beforeEdit;

  /// The edit open in the bar, to tell it from one opened later, and the last
  /// time one was submitted (#447).
  Object? _edit;
  Object? _submitted;

  /// What the message being edited says, with the edits submitted so far.
  String? _editedTo;

  /// The words of [e] an edit changes: of a file, its caption. The body of a
  /// file with no caption is its name.
  String _said(Event e) => e.media == null ? e.body : e.media!.caption ?? "";

  void edit(Event e) {
    if (_now.hasMedia || _now.busy || _cannotSend(e.roomId)) return;
    if (_route.roomId != e.roomId) {
      final Endpoint? next = ref
          .read(currentChatProvider)
          .person
          .routes
          .where((r) => r.roomId == e.roomId)
          .firstOrNull;
      if (next == null) return;
      if (_now.editing != null) cancelEdit();
      pickRoute(next);
    }
    _typing.stop();
    if (_now.editing == null) {
      saveDraft();
      _beforeEdit = (_draft.value, _now.reply);
    }
    _edit = Object();
    _editedTo = null;
    _set(
      _now.copyWith(
        editing: e,
        savingEdit: null,
        panel: false,
        attaching: false,
        picks: const IListConst([]),
      ),
    );
    _setReply(null);
    final String words = _said(e);
    _draft.value = TextEditingValue(
      text: words,
      selection: TextSelection.collapsed(offset: words.length),
    );
    _field.requestFocus();
  }

  void cancelEdit() {
    _edit = _editedTo = null;
    _set(_now.copyWith(editing: null, savingEdit: null));
    _draft.value = _beforeEdit?.$1 ?? TextEditingValue.empty;
    _setReply(_beforeEdit?.$2);
    _beforeEdit = null;
  }

  // Sending.

  /// Submits the edit of [e]. The words can be changed and submitted again
  /// while it waits, and go out after it. An answer closes only the edit it is
  /// about, and only the last one submitted speaks for it.
  Future<void> _saveEdit(Event e, String raw, String text) async {
    final Object? edit = _edit;
    final Object turn = _submitted = Object();
    _set(_now.copyWith(savingEdit: raw));
    var saved = false;
    try {
      saved = await _chat(e.roomId).edit(ref, e, raw, text);
    } finally {
      if (ref.mounted &&
          identical(_edit, edit) &&
          identical(_submitted, turn)) {
        _set(_now.copyWith(savingEdit: null));
      }
    }
    if (!ref.mounted) return;
    if (!identical(_edit, edit)) {
      // Another edit's bar is no place to report on this one.
      if (!saved && _now.editing == null) report("Edit not confirmed.");
    } else if (!identical(_submitted, turn)) {
      if (saved) _editedTo = raw;
    } else if (!saved) {
      report("Edit not confirmed.");
    } else if (_draft.text.trim() == raw) {
      cancelEdit();
    } else {
      // The words were changed again meanwhile, and are still to be sent.
      _editedTo = raw;
    }
  }

  Future<void> send() async {
    if (_readOnly || _now.busy) return;
    final String raw = _draft.text.trim();
    if (raw.isEmpty) return;
    // Already on its way, as the bar shows.
    if (raw == _now.savingEdit) return;
    _tick();
    report(null);
    final Endpoint target = _route;
    final Event? quoted = _now.reply;
    final String text = _controls.text.draft.toMarkdown(raw);
    if (_now.editing case final e?) {
      if (_now.savingEdit == null && raw == (_editedTo ?? _said(e))) {
        return cancelEdit();
      }
      return await _saveEdit(e, raw, text);
    }
    if (quoted != null && quoted.roomId != target.roomId) {
      return report("Choose the original network to reply.");
    }
    // The field stays editable during a send (#120): clear it now, so text
    // typed meanwhile starts the next message, and put it back on failure.
    _setReply(null);
    _typing.stop();
    _draft.clear();
    final ChatAdapter chat = _chat(target.roomId);
    final Future<String?> answer = chat.send(
      ref,
      target.roomId,
      raw,
      text,
      quoted,
    );
    // Only now, as a network that keeps a copy of what waits to go out has
    // taken it over (#447).
    saveDraft();
    // Where the message shows before the network answers, follow it down
    // now, on the frame its row comes in, not when the answer lands (#447).
    if (chat.showsBeforeConfirmed) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _followSent(target));
    }
    final String? issue = await answer;
    if (issue != null) {
      _putBack(target.roomId, raw, quoted);
      _bars.at(target.roomId)?.report(issue);
    } else if (!chat.showsBeforeConfirmed) {
      _followSent(target);
    }
  }

  /// Brings the newest message into view after a send to [target].
  void _followSent(Endpoint target) {
    if (ref.mounted && _route == target) {
      _controls.toBottom(const Duration(milliseconds: 150));
    }
  }

  /// A failed send's [text] joined to what its message bar already [holds],
  /// each on a line of its own, so neither is lost. Sends fail in the order
  /// they were made, so it goes under the ones handed back before it and
  /// above anything typed since, which is newer. Returns the joined text
  /// and where in [holds] the new lines went in.
  (String, int) _rejoin(String room, String text, String holds) {
    if (holds.trim().isEmpty) {
      return (_bars.handedBack[room] = text, 0);
    }
    final String? before = _bars.handedBack[room];
    if (before != null && (holds == before || holds.startsWith("$before\n"))) {
      _bars.handedBack[room] = "$before\n$text";
      return ("$before\n$text${holds.substring(before.length)}", before.length);
    }
    _bars.handedBack[room] = text;
    return ("$text\n$holds", 0);
  }

  /// Restores a failed send to [room]: to the message bar open on it, which
  /// may be a later one than it was sent from, or else to its saved draft.
  void _putBack(String room, String text, Event? reply) {
    if (_bars.at(room) case final bar?) {
      bar._takeText(text, reply);
    } else {
      unawaited(_bars.add(room, () => _restoreFailed(room, text, reply)));
    }
  }

  /// Joins an unsent [text] to this bar. Several sends can be on their way at
  /// once and fail one after another, or fail under a message being typed
  /// (#447): each comes back on a line of its own, never dropped.
  void _takeText(String text, Event? reply) {
    final String room = _route.roomId;
    _owed.add(text);
    if (_sending != null) {
      final String joined = _rejoin(room, text, _held?.text ?? "").$1;
      _held = (text: joined, reply: _held?.reply ?? reply);
      // The network lets go of its own copy after this.
      _saveWords();
    } else if (_now.editing != null) {
      // The bar holds the message being edited, so the text joins the draft
      // that comes back after the edit.
      final (TextEditingValue was, Event? quoted) =
          _beforeEdit ?? (TextEditingValue.empty, null);
      final String joined = _rejoin(room, text, was.text).$1;
      _beforeEdit = (
        TextEditingValue(
          text: joined,
          selection: TextSelection.collapsed(offset: joined.length),
        ),
        quoted ?? reply,
      );
      _saveWords();
    } else {
      final TextEditingValue was = _draft.value;
      final (String joined, int at) = _rejoin(room, text, was.text);
      // Text typed since keeps its caret: it moved down by what came back.
      final int moved = joined.length - was.text.length;
      int shift(int offset) => offset >= at ? offset + moved : offset;
      _draft.value = TextEditingValue(
        text: joined,
        selection: was.selection.isValid && was.text.isNotEmpty
            ? TextSelection(
                baseOffset: shift(was.selection.baseOffset),
                extentOffset: shift(was.selection.extentOffset),
              )
            : TextSelection.collapsed(offset: joined.length),
      );
      _setReply(_now.reply ?? reply);
      saveDraft();
    }
  }

  Future<void> _restoreFailed(String room, String text, Event? reply) async {
    try {
      final ChatDraft existing = await _chat(room).load(_drafts, room);
      await _saveText(
        room,
        _rejoin(room, text, existing.text).$1,
        existing.reply ?? reply,
        [text],
      );
    } on Object {
      if (ref.mounted) report("Could not recover the failed draft.");
    }
  }

  /// Puts what was typed in [room] under the draft it never got to join, or
  /// in its place if that can't be read.
  Future<void> _addText(
    String room,
    String text,
    Event? reply,
    List<String> owed,
  ) async {
    try {
      final ChatDraft saved = await _chat(room)
          .load(_drafts, room, orAside: true);
      await _saveText(
        room,
        [saved.text, text].where((t) => t.trim().isNotEmpty).join("\n"),
        saved.reply ?? reply,
        owed,
      );
    } on Object {
      // What was saved is as it was.
    }
  }

  /// Files that came while the bar had no room for them. They are saved with
  /// the ones staged there.
  final _returned = <_Returned>[];

  /// Waits for the network's answer about a file already shown in the chat,
  /// and hands the file back if it wasn't sent.
  Future<void> _confirmFile(
    Endpoint target,
    Future<String?> answer,
    _Returned file,
  ) async {
    String? issue;
    try {
      issue = await answer;
    } on Object {
      issue = "Attachment not sent.";
    }
    if (issue != null) _handBack(target, [file], issue);
  }

  /// Gives [files] to the message bar open on [target], which may be a later
  /// one than they were sent from, or else to its saved draft.
  void _handBack(Endpoint target, List<_Returned> files, String issue) {
    final Composer? bar =
        _bars.at(target.roomId) ??
        // Closed, but still to save the files it goes on sending.
        (_route == target && _sending != null && !_loadingMedia ? this : null);
    if (bar == null) return _keep(target.roomId, files);
    bar
      .._returned.addAll(files)
      ..report(issue)
      .._takeBack();
    // The network lets go of its own copy after this, so a file that has to
    // wait for the bar is saved now (#447).
    if (bar._returned.isNotEmpty) unawaited(bar._storeMedia());
  }

  /// Stages what came back, after what is staged since. A recording, a voice
  /// note or an edit has the bar to itself, so the files wait for it.
  void _takeBack() {
    if (_returned.isEmpty ||
        !ref.mounted ||
        _now.busy ||
        _now.voice != null ||
        _now.editing != null) {
      return;
    }
    final List<_Returned> files = [..._returned];
    _returned.clear();
    if (_now.picks.isEmpty) {
      // The field holds the first one's caption.
      final String joined = [
        files.first.pick.caption,
        _draft.text,
      ].where((text) => text.trim().isNotEmpty).join("\n");
      _draft.value = TextEditingValue(
        text: joined,
        selection: TextSelection.collapsed(offset: joined.length),
      );
    }
    if (files case [(pick: _, :final voice?, failed: _)]
        when _now.picks.isEmpty) {
      _set(_now.copyWith(voice: voice));
    } else {
      for (final file in files) {
        _captions[file.pick.file] = file.pick.caption;
      }
      _set(
        _now.copyWith(
          picks: _now.picks.addAll(files.map((f) => f.pick.file)),
          retry: _now.retry || files.any((f) => f.failed),
        ),
      );
    }
    saveDraft();
  }

  /// Adds [files] to what the [room]'s draft holds, for when it is opened.
  void _keep(String room, List<_Returned> files) {
    if (!_persistMedia || files.isEmpty) return;
    final VoiceDraft? voice = files.singleOrNull?.voice;
    unawaited(
      StagedDrafts.add(
        _chat(room).draftOwner,
        room,
        [for (final file in files) file.pick],
        voice?.durationMs,
        voice?.bars,
      ).catchError((Object _) {
        if (ref.mounted) report("Could not recover the failed attachment.");
      }),
    );
  }

  /// Sends the picked photos (the caption rides on the first), or the file
  /// or voice draft, through the core's send queue. Bytes come from the
  /// XFile so this works with the web's blob URLs too. [confirmAudio] asks
  /// before a voice note goes out as a plain audio file.
  Future<void> sendMedia(
    Future<bool> Function(Network network) confirmAudio,
  ) async {
    if (_readOnly || !_now.hasMedia || _now.busy) return;
    final Endpoint target = _route;
    final VoiceDraft? audio = _now.voice;
    final ChatAdapter adapter = _chat(target.roomId);
    // The first file to go out answers the message quoted.
    Event? quoted = _now.reply;
    final String? issue = adapter.mediaIssue(target.roomId, quoted);
    if (issue != null) return report(issue);
    final bool native = adapter.nativeVoice(target.network);
    if (audio != null && !native) {
      if (!await confirmAudio(target.network) ||
          !ref.mounted ||
          target != _route ||
          _now.voice != audio ||
          _now.uploading) {
        return;
      }
    }
    _tick();
    _typing.stop();
    final List<ReviewPick> batch = staged();
    final remaining = [...batch];
    saveDraft();
    _sending = remaining;
    _set(
      _now.copyWith(
        uploading: true,
        attaching: false,
        error: null,
        total: batch.length,
        processed: 0,
        retry: false,
      ),
    );
    // Every file is read and measured at once, so none waits on another's
    // upload; they still go out in pick order.
    final List<Future<ChatAttachment>> loads = [
      for (final item in batch)
        // A failed read is reported at its turn below.
        loadAttachment(
          (
            file: item.file,
            caption: _controls.text.draft.toMarkdown(item.caption),
          ),
          voiceMs: native ? audio?.durationMs : null,
          // The same levels the recording bar drew, so both agree.
          waveform: native ? audio?.bars : null,
        )..ignore(),
    ];
    for (final (i, item) in batch.indexed) {
      final XFile x = item.file;
      var reading = true;
      try {
        final ChatAttachment file = await loads[i];
        reading = false;
        final Future<String?> answer = adapter.media(
          target.roomId,
          file,
          quoted,
        );
        if (adapter.showsBeforeConfirmed) {
          // It is in the chat and in line, so the bar is free again.
          unawaited(
            _confirmFile(target, answer, (
              pick: item,
              voice: audio,
              failed: true,
            )),
          );
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => _followSent(target),
          );
        } else if (await answer case final problem?) {
          report(problem);
          break;
        }
        remaining.remove(item);
        if (quoted != null) {
          quoted = null;
          if (ref.mounted) _set(_now.copyWith(reply: null));
        }
        // A draft still being read holds none of these.
        if (_persistMedia && !_loadingMedia) {
          try {
            await _saveStaged(adapter.draftOwner, target.roomId, remaining);
          } on Object {
            report("Could not update saved attachments.");
          }
        }
      } on Object catch (e, stack) {
        if (reading) adapter.reportReadError(x.name, x.mimeType, e, stack);
      }
      if (ref.mounted && _now.processed + 1 < _now.total) {
        _set(_now.copyWith(processed: _now.processed + 1));
      }
    }
    _sending = null;
    if (!ref.mounted) {
      // What was saved could not be read, so these are not with it yet.
      if (_loadingMedia && remaining.isNotEmpty) {
        _handBack(target, [
          for (final pick in remaining)
            (pick: pick, voice: audio, failed: true),
        ], "Attachment not sent.");
      }
      return;
    }
    final bool retry = remaining.isNotEmpty && _now.error == null;
    _set(
      _now.copyWith(
        uploading: false,
        retry: retry,
        error: retry ? "Attachment not sent." : _now.error,
      ),
    );
    if (audio == null || remaining.isEmpty) {
      _set(_now.copyWith(voice: null));
      stage(remaining);
    }
    _storedMedia = remaining.isNotEmpty || _returned.isNotEmpty;
    if (_held case (:final text, :final reply)) {
      _held = null;
      _takeText(text, reply);
    } else {
      saveDraft();
    }
  }
}
