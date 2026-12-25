import "dart:async";
import "dart:convert";
import "dart:io" show Platform;
import "dart:math";
import "dart:typed_data" show BytesBuilder;

import "package:crypto/crypto.dart";
import "package:flutter/foundation.dart";
import "package:flutter/services.dart";
import "package:flutter/widgets.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";

import "../../media/data/media_drafts.dart";
import "../../media/data/staged_drafts.dart" show levels;
import "../../networks/reaction_catalog.dart";
import "../data/backup.dart";
import "../data/store.dart";
import "alerts.dart";
import "contacts.dart" show localRoomId;
import "unsent.dart";

export "../../networks/reaction_catalog.dart" show tapbacks;

bool get localAndroid =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// Whether this device runs its own iMessage account beside the login: on
/// Android. Whatever has no engine on the device (the offline preview)
/// overrides it off, and nothing else asks why.
final localIMessageProvider = Provider<bool>((_) => localAndroid);

final openBubblesProvider = Provider<OpenBubblesNetwork>((ref) {
  final bool android = localAndroid && Platform.isAndroid;
  final network = OpenBubblesNetwork(unsent: android ? UnsentItems() : null);
  ref.onDispose(network.dispose);
  if (android) {
    unawaited(network.loadHistory());
    final listener = AppLifecycleListener(
      onResume: () => unawaited(network.resumeBackground()),
    );
    ref.onDispose(listener.dispose);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(network.resumeBackground()),
    );
  }
  return network;
});

typedef Wire = Map<String, Object?>;
typedef Direct = ({String sender, String peer});

String? address(String input) {
  final String raw = input.trim();
  final value = raw.startsWith("mailto:") || raw.startsWith("tel:")
      ? raw
      : raw.contains("@")
      ? "mailto:$raw"
      : "tel:$raw";
  return value.length <= 512 &&
          RegExp(
            r"^(?:tel:\+[1-9][0-9]{5,14}|mailto:[^\s@,:;<>]+@[^\s@,:;<>]+)$",
          ).hasMatch(value)
      ? value
      : null;
}

String appleHandleLabel(String handle) =>
    handle.replaceFirst(RegExp("^(mailto:|tel:)", caseSensitive: false), "");

String _uuid() {
  final random = Random.secure();
  final List<int> bytes = List.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  final String hex = bytes
      .map((x) => x.toRadixString(16).padLeft(2, "0"))
      .join();
  return [
    hex.substring(0, 8),
    hex.substring(8, 12),
    hex.substring(12, 16),
    hex.substring(16, 20),
    hex.substring(20),
  ].join("-");
}

bool canRespond(Wire? row) =>
    row != null &&
    row["actionable"] == true &&
    row["unsent"] != true &&
    row["pendingAction"] == null &&
    row["actionError"] == null;

bool canChange(Wire row, {required bool unsend}) {
  if (!canRespond(row) ||
      row["mine"] != true ||
      row["status"] != "submitted" ||
      (!unsend && row["media"] != null) ||
      (!unsend && (row["editCount"] as int? ?? 0) >= 5) ||
      row["time"] is! int) {
    return false;
  }
  final int elapsed =
      DateTime.now().millisecondsSinceEpoch - (row["time"]! as int);
  return elapsed >= 0 &&
      elapsed < Duration(minutes: unsend ? 2 : 15).inMilliseconds;
}

/// A message the worker never took, and its file if it is one.
typedef _Refused = ({String id, String text, String? file, bool bare});

/// This owner never passes Apple handles, chat IDs or messages to LoomSession.
/// Only an explicit connection starts the private worker.
class OpenBubblesNetwork extends ChangeNotifier {
  new({this._unsent});

  /// Saves what is waiting to go out, in case the app is closed on it.
  final UnsentItems? _unsent;

  /// What an earlier run gave the worker without hearing back, by room, until
  /// the worker says what became of it.
  final _unconfirmed =
      <String, ({Direct route, String? scope, Map<String, Wire> rows})>{};

  /// The chats whose draft holds what was never sent, by an earlier run or
  /// because it failed, and since when. They stay listed even while the worker
  /// has no message there.
  final _waiting = <Direct, int>{};

  /// When the unsent draft of a chat with no messages was written.
  int? waitingSince(Direct route) => _waiting[route];

  /// Goes up as the history is cleared.
  int _clears = 0;

  static const _channel = MethodChannel("dev.petalnet.loom/local_imessage");
  final _store = const HistoryStore();
  Backup? backup;
  bool historyFailed = false;
  bool busy = false;
  bool _closed = false;
  int _revision = 0;
  Timer? _poll;
  Timer? _reconnect;
  bool _resuming = false;
  bool _pendingResume = false;
  bool _stoppedByUser = false;
  int _attempts = 0;

  /// Goes up with every sign-out. What was waiting or under way for the login
  /// before it reaches neither the worker nor the signed-out state (#447).
  int _login = 0;
  int get login => _login;

  /// The same for the files being read from the worker.
  static int _reads = 0;
  bool _signingOut = false;

  /// iMessage is being signed out of this phone.
  bool get signingOut => _signingOut;

  /// Busy with something asked of it. The poll that comes round every two
  /// seconds is left out, so nothing on screen blinks with it.
  bool get working => _signingOut || (busy && !_polling);
  bool _polling = false;

  // A switch change can race a poll or a previous resume. Recheck policy
  // after that operation without ever resubmitting its payload.
  void _drainResume() {
    if (!_pendingResume || busy || _resuming) return;
    _pendingResume = false;
    unawaited(resumeBackground());
  }

  // The worker may outlive the UI. Attach first, and restore only a
  // registered login with delivery enabled. Never replay an outbound request.
  Future<void> resumeBackground() async {
    if (_closed || _stoppedByUser || !localAndroid) return;
    if (_resuming || busy) {
      _pendingResume = true;
      return;
    }
    _resuming = true;
    try {
      bool allowed() =>
          !_closed &&
          !_stoppedByUser &&
          !busy &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
      if (!allowed() || !await iMessageBackgroundEnabled() || !allowed()) {
        return;
      }
      if (state["challengeId"] != null) return;
      await request("poll");
      if (!allowed() || state["challengeId"] != null) return;
      if (state["errorCode"] == "runtime_failed" ||
          state["errorCode"] == "native_owner_restart_required") {
        if (!await _request("stop", const {}, recovering: true) || !allowed()) {
          return;
        }
      }
      if (!connected &&
          (stage == "stopped" ||
              stage == "needs_hardware" ||
              stage == "ready_to_restore")) {
        if (!await iMessageBackgroundEnabled() || !allowed()) return;
        await request("restore_background");
      }
      if (connected &&
          allowed() &&
          !await iMessageBackgroundRunning() &&
          await iMessageBackgroundEnabled() &&
          allowed()) {
        if (!await setIMessageBackground(true) &&
            await iMessageBackgroundEnabled()) {
          throw StateError("background unavailable");
        }
      }
    } on Object {
      if (!_closed && !_stoppedByUser) {
        error = "Couldn’t resume background iMessage. Check the connection in Chat accounts.";
        notifyListeners();
      }
    } finally {
      _resuming = false;
      _drainResume();
    }
  }

  void _retryConnection() {
    if (_closed ||
        _stoppedByUser ||
        _attempts >= 3 ||
        _reconnect?.isActive == true) {
      return;
    }
    _reconnect = Timer(
      Duration(seconds: 5 << _attempts++),
      () => unawaited(resumeBackground()),
    );
  }

  String? _lastResponse;
  Wire state = const {};
  String? error;
  String get stage => state["stage"] as String? ?? "stopped";
  bool get connected => state["connected"] == true;
  List<String> get handles => (state["handles"] as List<Object?>? ?? const [])
      .whereType<String>()
      .toList();
  final Map<Direct, Map<String, Wire>> chats = {};

  Future<void> loadHistory() async {
    final int revision = _revision;
    try {
      final Backup? value = await _store.load();
      if (_closed || revision != _revision) return;
      backup = value;
      historyFailed = false;
    } on MissingPluginException {
      return;
    } on Object {
      if (_closed || revision != _revision) return;
      historyFailed = true;
    }
    notifyListeners();
  }

  /// Reading a backup can outlast the [login] it was picked under. Signed out
  /// since, it is refused rather than written back over the erase.
  Future<void> replaceBackup(Backup? value, {required int login}) async {
    if (_signingOut || login != _login) throw StateError("Signed out");
    final int revision = ++_revision;
    await _store.save(value);
    if (_closed || revision != _revision) return;
    backup = value;
    historyFailed = false;
    notifyListeners();
  }

  String? _scope;
  String? get historyScope => _scope;

  /// Reserve a destination without sending a message or manufacturing an
  /// event. A new conversation can now start with media or an encrypted draft.
  bool beginDirect(Direct route) {
    if (_closed || !_validRoute(route)) return false;
    if (!chats.containsKey(route)) {
      chats[route] = {};
      notifyListeners();
    }
    return true;
  }

  void releaseDirect(Direct route, String? scope) {
    if (_closed ||
        scope != historyScope ||
        _waiting.containsKey(route) ||
        chats[route]?.isEmpty != true) {
      return;
    }
    chats.remove(route);
    notifyListeners();
  }

  bool _validRoute(Direct route) =>
      connected &&
      handles.contains(route.sender) &&
      address(route.peer) == route.peer &&
      !handles.any((h) => h.toLowerCase() == route.peer.toLowerCase());

  /// Brings back what an earlier run of the app was closed on, for the chat
  /// with [route]: into its draft if the worker never had it, and into the
  /// chat as unconfirmed if it did (#447). Its place among the drafts is taken
  /// as this is called, so a draft read after it finds everything.
  Future<void> recoverUnsent(Direct route) async {
    final int login = _login;
    final int clears = _clears;
    final String? scope = _scope;
    final String room = localRoomId(route, scope);
    final List<UnsentItem> handed = await _unsent?.recover(room) ?? const [];
    if (_closed || login != _login || clears != _clears || handed.isEmpty) {
      return;
    }
    _unconfirmed[room] ??= (
      route: route,
      scope: scope,
      rows: {
        for (final item in handed)
          item.id: {
            "id": item.id,
            "sender": route.sender,
            "recipient": route.peer,
            "time": item.time,
            "text": item.text.isEmpty ? item.file ?? "" : item.text,
            "replyTo": ?item.reply,
            "mine": true,
            "status": "uncertain",
            "actionable": false,
          },
      },
    );
    if (_showUnconfirmed()) notifyListeners();
  }

  /// Lists every chat an earlier run left something unsent in. The first
  /// message to someone new is in no row of the worker's, so nothing else
  /// would show that it is still here.
  Future<void> _findUnsent(String scope) async {
    final int login = _login;
    final List<({UnsentChat chat, bool draft, int time})> found =
        await _unsent?.chats(scope) ?? const [];
    for (final (:chat, :draft, :time) in found) {
      if (_closed || login != _login || scope != _scope) return;
      final Direct route = (sender: chat.sender, peer: chat.peer);
      if (draft) _waiting[route] = time;
      await recoverUnsent(route);
    }
    if (!_closed && login == _login && _showUnconfirmed()) notifyListeners();
  }

  /// Puts the unconfirmed messages in their chats, but for those the worker
  /// has a row of its own for, and lists the chats still [_waiting]. Returns
  /// whether a chat changed.
  bool _showUnconfirmed() {
    var changed = false;
    for (final Direct route in _waiting.keys) {
      if (chats.containsKey(route) || !_validRoute(route)) continue;
      chats[route] = {};
      changed = true;
    }
    for (final MapEntry(key: room, value: held) in _unconfirmed.entries) {
      if (!connected || held.scope != _scope) continue;
      held.rows.removeWhere((id, row) {
        final Wire? known = chats[held.route]?[id];
        if (known == null) {
          (chats[held.route] ??= {})[id] = row;
          changed = true;
        } else if (!identical(known, row)) {
          _unsent?.remove(room, id, sent: true);
          return true;
        }
        return false;
      });
    }
    return changed;
  }

  bool isTyping(Direct route) =>
      connected &&
      (state["typing"] as List<Object?>? ?? const []).whereType<Wire>().any(
        (entry) =>
            entry["sender"] == route.sender && entry["peer"] == route.peer,
      );

  // Ephemeral signals must not occupy the composer busy state, replace a
  // newer snapshot, trigger a restore or be replayed after a disconnect.
  Future<void> signal(Direct route, {bool? typing, String? read}) async {
    if (_closed ||
        _signingOut ||
        !_validRoute(route) ||
        (typing == null) == (read == null)) {
      return;
    }
    if (read != null) {
      final Wire? row = chats[route]?[read];
      if (row == null || row["mine"] != false || !canRespond(row)) return;
    }
    try {
      await _channel.invokeMethod<String>(
        "request",
        jsonEncode({
          "type": typing == null ? "read" : "typing",
          "sender": route.sender,
          "recipient": route.peer,
          "at": DateTime.now().millisecondsSinceEpoch,
          "share": true,
          if (typing != null) ...{"id": _uuid(), "active": typing},
          "targetId": ?read,
        }),
      );
    } on Object {
      // Never queue an activity signal.
    }
  }

  static const int _limit = 16 * 1024 * 1024;

  static Future<Wire> _blob(Wire fields) async {
    final String? result = await _channel.invokeMethod<String>(
      "request",
      jsonEncode({"type": "blob", ...fields}),
    );
    return jsonDecode(result!) as Wire;
  }

  static Future<Uint8List> mediaBytes(
    String source, {
    Completer<void>? cancellation,
  }) async {
    if (!RegExp(r"^loom-imessage:[A-Za-z0-9_-]{32}$").hasMatch(source)) {
      throw StateError("Invalid local attachment");
    }
    if (_outgoing[source] case final bytes?) return bytes;
    final String held = _workerSource[source] ?? source;
    final String ticket = _uuid();
    final clock = Stopwatch()..start();
    final int reads = _reads;
    Future<Wire> request(String op, [int? offset]) async {
      // A request after a sign-out would start the worker again.
      if (reads != _reads ||
          (cancellation?.isCompleted ?? false) ||
          clock.elapsed > const Duration(minutes: 3)) {
        throw StateError("Attachment request cancelled");
      }
      final Wire result = await _blob({
        "ticket": ticket,
        "source": held,
        "op": op,
        "offset": ?offset,
      });
      if (result["ticket"] != ticket) {
        throw StateError("Local attachment unavailable");
      }
      return result;
    }

    try {
      Wire result = await request("media_start");
      while (result["state"] == "pending") {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        result = await request("media_status");
      }
      if (result["state"] != "complete") {
        throw StateError("Attachment unavailable");
      }
      final length = result["length"]! as int;
      if (length <= 0 || length > _limit) {
        throw StateError("Invalid attachment size");
      }
      final bytes = BytesBuilder(copy: false);
      while (bytes.length < length) {
        final Wire chunk = await request("media_chunk", bytes.length);
        if (chunk["offset"] != bytes.length || chunk["state"] != "chunk") {
          throw StateError("Invalid chunk");
        }
        final Uint8List part = base64Decode(chunk["data"]! as String);
        if (part.isEmpty || part.length + bytes.length > length) {
          throw StateError("Invalid length");
        }
        bytes.add(part);
      }
      final Uint8List data = bytes.takeBytes();
      if (sha256.convert(data).toString() != result["sha256"]) {
        throw StateError("Invalid attachment");
      }
      return data;
    } finally {
      try {
        if (reads == _reads) {
          await _blob({
            "ticket": ticket,
            "source": held,
            "op": "media_release",
          });
        }
      } on Object {
        // Worker jobs also expire on their own.
      }
    }
  }

  /// The bytes of files on their way, by the source their row shows them
  /// from. The worker has a source for a file only once it has uploaded.
  static final _outgoing = <String, Uint8List>{};

  /// Where the worker keeps a file sent from here, by the source its row was
  /// first shown with. The row keeps that one, so the photo on screen stays
  /// instead of loading again.
  static final _workerSource = <String, String>{};

  /// Like [send], for a file.
  Future<bool> sendMedia(
    Direct route,
    Uint8List bytes, {
    required String name,
    required String mime,
    String caption = "",
    bool voice = false,
    int? voiceMs,
    List<double>? voiceBars,
    String? fileId,
  }) async {
    final String? scope = _scope;
    final bool Function() ready = _stillFor(route);
    if (scope == null || !ready()) return false;
    if (bytes.isEmpty || bytes.length > _limit || caption.length > 16384) {
      error = "Choose a nonempty attachment up to 16 MB and a shorter caption.";
      return false;
    }
    final String id = _uuid();
    final filename = voice ? "voice.m4a" : name;
    final source = "loom-imessage:${_uuid().replaceAll("-", "")}";
    _outgoing[source] = bytes;
    try {
      return await _show(
        route,
        {
          "id": id,
          "text": caption.isEmpty ? filename : caption,
          "media": {
            "source": source,
            "filename": filename,
            "mimetype": mime,
            "size": bytes.length,
            "voice": voice,
            if (caption.isNotEmpty) "caption": caption,
          },
        },
        saved: UnsentItem(
          id: id,
          text: caption,
          time: DateTime.now().millisecondsSinceEpoch,
          file: voice ? "Voice message" : name,
          fileId: fileId,
        ),
        file: (
          id: fileId,
          name: name,
          mime: mime,
          bytes: bytes,
          caption: "",
          voiceMs: voiceMs,
          voiceBars: levels(voiceBars),
        ),
        (room) async {
          if (!await _stage(id, scope, bytes, ready)) return false;
          return await _requestWhenFree(
            "sendMedia",
            ready: ready,
            waiting: room,
            {
              "id": id,
              "sender": route.sender,
              "recipient": route.peer,
              "name": filename,
              "mime": mime,
              "voice": voice,
              "caption": caption,
              "sha256": sha256.convert(bytes).toString(),
            },
          );
        },
      );
    } finally {
      _outgoing.remove(source);
    }
  }

  /// Copies a file to the worker, which holds one at a time.
  Future<bool> _stage(
    String id,
    String scope,
    Uint8List bytes,
    bool Function() ready,
  ) async {
    const int chunk = 36 * 1024;
    try {
      for (var offset = 0; offset < bytes.length; offset += chunk) {
        if (!ready()) return false;
        final int end = min(offset + chunk, bytes.length);
        final Wire result = await _blob({
          "op": "stage",
          "scope": scope,
          "ticket": id,
          "offset": offset,
          "data": base64Encode(Uint8List.sublistView(bytes, offset, end)),
        });
        if (result["offset"] != end) {
          throw StateError("Staging failed");
        }
      }
    } on Object {
      if (ready()) error = "Couldn’t prepare the iMessage attachment.";
      return false;
    }
    return ready();
  }

  /// Whether iMessage is still what it was when something for [route] was
  /// tapped: the same login, not signed out, and able to send there. Checked
  /// again whenever the message had to wait (#447).
  bool Function() _stillFor(Direct route) {
    final String? scope = _scope;
    final int login = _login;
    return () =>
        !_closed &&
        !_signingOut &&
        _login == login &&
        _scope == scope &&
        _validRoute(route);
  }

  /// Shows the message in its chat at once, as still sending, then sends
  /// it (#447). The worker's own row takes its place under the same id. A
  /// send the worker never took leaves the chat again, so the caller can
  /// hand the text back.
  Future<bool> send(Direct route, String text, {String? replyTo}) async {
    final bool Function() still = _stillFor(route);
    bool ready({bool soon = false}) =>
        still() &&
        (replyTo == null || canRespond(_target(route, replyTo, soon: soon)));
    if (text.trim().isEmpty || text.length > 16384 || !ready(soon: true)) {
      return false;
    }
    final String id = _uuid();
    return await _show(
      route,
      {"id": id, "text": text, "replyTo": ?replyTo},
      saved: UnsentItem(
        id: id,
        text: text,
        time: DateTime.now().millisecondsSinceEpoch,
        reply: replyTo,
      ),
      (room) async {
        if (replyTo != null) await _untilSettled(route, replyTo, still);
        return await _requestWhenFree("send", ready: ready, waiting: room, {
          "id": id,
          "sender": route.sender,
          "recipient": route.peer,
          "text": text,
          "replyTo": ?replyTo,
        });
      },
    );
  }

  /// The message a reply or change is for. [soon] gives it as it will be
  /// once the change still pending on it is confirmed.
  Wire? _target(Direct route, String id, {required bool soon}) {
    final Wire? row = chats[route]?[id];
    if (!soon || row?["pendingAction"] == null) return row;
    return {...row!}..remove("pendingAction");
  }

  /// How long a change waits for the one before it on the same message.
  static const _settling = Duration(seconds: 20);

  /// Waits for Apple to confirm a change to [target] that the worker has only
  /// handed over, as it takes one at a time (#447). The polls bring the
  /// answer. Past [_settling] the row is left pending, and whoever waited is
  /// turned away.
  Future<void> _untilSettled(
    Direct route,
    String target,
    bool Function() still,
  ) async {
    while (busy && !_closed) {
      await _answer();
    }
    bool pending() =>
        still() && chats[route]?[target]?["pendingAction"] != null;
    if (!pending()) return;
    var late = false;
    final limit = Timer(_settling, () {
      late = true;
      _wake();
    });
    while (!late && pending()) {
      await _answer();
    }
    limit.cancel();
  }

  /// Whether the worker has no message in the chat, only this app.
  bool _bare(Direct route) =>
      chats[route]?.values.every(
        (row) => const {"sending", "uncertain"}.contains(row["status"]),
      ) ??
      true;

  /// Puts [message] in the chat as still sending, and keeps a [saved] copy
  /// with its [file] in case the app is closed, while [send] waits its turn
  /// and runs, and takes it out again if the worker never took it.
  Future<bool> _show(
    Direct route,
    Wire message,
    Future<bool> Function(String room) send, {
    required UnsentItem saved,
    DraftItem? file,
  }) async {
    final id = message["id"]! as String;
    final int time = saved.time;
    final String? scope = _scope;
    final String room = localRoomId(route, scope);
    _unsent?.add(
      room,
      scope == null
          ? null
          : (scope: scope, sender: route.sender, peer: route.peer),
      saved,
      file,
    );
    final Wire echo = {
      ...message,
      "sender": route.sender,
      "recipient": route.peer,
      "time": time,
      "mine": true,
      "status": "sending",
      "actionable": false,
    };
    (chats[route] ??= {})[id] = echo;
    _sent[id] = (
      time: time,
      source: (message["media"] as Wire?)?["source"] as String?,
    );
    if (_sent.length > 512) _forget(_sent.keys.first);
    notifyListeners();
    final bool sent = await _inTurn(() => send(room));
    if (sent) _waiting.remove(route);
    if (!sent && identical(chats[route]?[id], echo)) {
      chats[route]!.remove(id);
      if (_unsent != null && _bare(route)) _waiting[route] ??= time;
      _forget(id);
      if (!_closed) notifyListeners();
    }
    if (sent) {
      _unsent?.remove(room, id, sent: true);
    } else if (_unsent != null) {
      (_refused[room] ??= []).add((
        id: id,
        text: saved.text,
        file: file == null ? null : file.id ?? id,
        bare: _bare(route),
      ));
    }
    return sent;
  }

  /// What [send] and [sendMedia] answered false for, by room, whose saved copy
  /// stays until [handedBack] says it is somewhere else.
  final _refused = <String, List<_Refused>>{};

  /// The saved draft of [room] holds a [text], or a [file] by its ID, that
  /// could not be sent, so the copy of it can go. Without this it goes back
  /// into the draft on the next start (#447).
  void handedBack(String room, String text, {String? file}) {
    final List<_Refused>? items = _refused[room];
    final int i =
        items?.indexWhere(
          (item) => item.file == file && (file != null || item.text == text),
        ) ??
        -1;
    if (i < 0) return;
    final _Refused item = items!.removeAt(i);
    if (items.isEmpty) _refused.remove(room);
    _unsent?.remove(room, item.id, sent: false, bare: item.bare);
  }

  /// When each message sent from here was tapped out, and the source its file
  /// was shown from. The worker stamps a message as it is handed over, which
  /// for one that waited its turn is later than a message tapped after it and
  /// still waiting. The chat is in time order, so the row keeps the time it
  /// was shown with and never trades places with its neighbours while the
  /// queue drains (#447).
  final _sent = <String, ({int time, String? source})>{};

  void _forget(String id) => _workerSource.remove(_sent.remove(id)?.source);

  /// The worker's [row] for a message sent from here, as it was first shown.
  Wire _asShown(Wire row) {
    final ({String? source, int time})? sent = _sent[row["id"]];
    if (sent == null) return row;
    final Object? media = row["media"];
    if (sent.source case final source? when media is Wire) {
      _workerSource[source] = media["source"]! as String;
      return {
        ...row,
        "time": sent.time,
        "media": {...media, "source": source},
      };
    }
    return {...row, "time": sent.time};
  }

  Future<void> _outbox = Future.value();
  Completer<void>? _idle;

  /// Completes with the answer the worker is [busy] on.
  Future<void> _answer() => (_idle ??= Completer<void>()).future;

  /// Has everything waiting for an [_answer] look again at what it waits for.
  void _wake() {
    _idle?.complete();
    _idle = null;
  }

  /// Runs a send or a change once every earlier one has had its answer, so
  /// what is tapped right behind another goes in order (#447).
  Future<bool> _inTurn(Future<bool> Function() send) {
    final Future<bool> turn = _outbox.then((_) => send());
    _outbox = turn.then<void>((_) {}, onError: (_) {});
    return turn;
  }

  /// Waits for the worker to be free, so a send during a poll is not turned
  /// away (#447). The wait can outlast the login or the message it was for,
  /// so it only goes out while it is still [ready]. A message with a saved
  /// copy says which room it is [waiting] in, to mark it as handed over.
  Future<bool> _requestWhenFree(
    String type,
    Wire fields, {
    required bool Function() ready,
    String? waiting,
  }) async {
    while (busy && !_closed) {
      await _answer();
    }
    if (_unsent case final unsent? when waiting != null && ready()) {
      await unsent.handed(waiting, fields["id"]! as String);
      // A poll may have gone out meanwhile.
      while (busy && !_closed) {
        await _answer();
      }
    }
    final bool asked = ready();
    if (asked && await _request(type, fields)) return true;
    // The worker says these before it sends anything. After any other answer
    // it may have been sent, and its copy goes on saying so.
    if (waiting != null &&
        (!asked ||
            !_closed &&
                const {
                  "offline",
                  "invalid_send",
                }.contains(state["errorCode"]))) {
      _unsent?.refused(waiting, fields["id"]! as String);
    }
    return false;
  }

  /// Adds or takes off a tapback, edits or unsends. It waits its turn like a
  /// send, and goes out only if the message can still be changed by then. An
  /// uncertain answer is final: nothing here is ever sent again.
  Future<bool> changeMessage(
    Direct route,
    String targetId,
    String action, {
    String? text,
    String? reaction,
  }) async {
    final bool Function() still = _stillFor(route);
    bool ready({bool soon = false}) {
      if (!still()) return false;
      final Wire? row = _target(route, targetId, soon: soon);
      if (row == null || !canRespond(row)) return false;
      return switch (action) {
        "reaction" => tapbacks.containsKey(reaction),
        "edit" =>
          text != null &&
              text.trim().isNotEmpty &&
              text.length <= 16384 &&
              canChange(row, unsend: false),
        "unsend" => canChange(row, unsend: true),
        _ => false,
      };
    }

    if (!ready(soon: true)) return false;
    bool on() =>
        (chats[route]?[targetId]?["reactions"] as Wire?)?[route.sender] ==
        reaction;
    // What the person saw when they tapped says whether it goes on or off.
    final bool? enable = action == "reaction" ? !on() : null;
    final Wire fields = {
      "id": _uuid(),
      "sender": route.sender,
      "recipient": route.peer,
      "targetId": targetId,
      if (enable != null) ...{"reaction": reaction, "enable": enable},
      if (action == "edit") "text": text,
    };
    return await _inTurn(() async {
      await _untilSettled(route, targetId, still);
      // Already as asked, as after a second tap: there is nothing to send.
      if (enable != null && ready() && on() == enable) return true;
      return await _requestWhenFree(action, fields, ready: ready);
    });
  }

  Future<bool> request(String type, [Wire fields = const {}]) =>
      _request(type, fields);
  Future<bool> _request(
    String type,
    Wire fields, {
    bool recovering = false,
  }) async {
    if (_closed ||
        busy ||
        _signingOut ||
        (type == "clearHistory" && !connected)) {
      return false;
    }
    final int login = _login;
    if (type == "stop" && !recovering) {
      _stoppedByUser = true;
      _reconnect?.cancel();
    } else if (type == "restore" || type == "configure") {
      _stoppedByUser = false;
    }
    final bool mutation = const {
      "send",
      "sendMedia",
      "edit",
      "reaction",
      "unsend",
    }.contains(type);
    final poll = type == "poll";
    var publish = true;
    busy = true;
    _polling = poll;
    _poll?.cancel();
    if (!poll) {
      error = null;
      notifyListeners();
    }
    try {
      final String? value = await _channel.invokeMethod<String>(
        "request",
        jsonEncode({
          "type": type,
          if (state["challengeId"] != null) "challengeId": state["challengeId"],
          ...fields,
        }),
      );
      if (_closed || login != _login) return false;
      final next = jsonDecode(value!) as Wire;
      publish = !poll || value != _lastResponse;
      _lastResponse = value;
      final Object? code = next["errorCode"];
      final scope = next["historyScope"] as String?;
      if (next["lifecycle"] == "connecting" &&
          next["stage"] == "registered" &&
          code == null) {
        // A temporary transport outage is not a different login.
        state = next;
        _poll = Timer(
          const Duration(seconds: 2),
          () => unawaited(request("poll")),
        );
        return true;
      }
      if (type == "clearHistory" && code == null) {
        _unconfirmed.clear();
        _clears++;
        _unsent?.forget(_scope, [
          for (final Direct route in chats.keys) localRoomId(route, _scope),
        ]).ignore();
      }
      if (_scope != scope ||
          next["historyRestored"] == true ||
          type == "stop" ||
          (type == "clearHistory" && code == null)) {
        chats.clear();
      }
      if (_scope != scope && poll) error = null;
      if (scope == null &&
          next["connected"] == true &&
          next["historyUnavailable"] == true) {
        chats.clear();
      }
      final bool newlyConnected = !connected || scope != _scope;
      if (scope != _scope) _waiting.clear();
      _scope = scope;
      state = next;
      if (connected && newlyConnected) MediaDrafts.keepApple();
      if (code != null) {
        error = switch (code) {
          "cloud_trustRequired" => "Apple hasn’t approved this session for Messages in iCloud. Import a local backup instead.",
          "cloud_capacity" => "Local history is full. Saved messages are unchanged. Your preview is still available.",
          "cloud_unavailable" =>
            "Couldn’t reach Messages in iCloud. Check your Apple connection.",
          "cloud_invalidPage" => "The next iCloud page could not be verified. Your previous progress is safe.",
          "cloud_inactive" =>
            "Reconnect and reopen recovery for the current account.",
          "cloud_commit" => "Couldn’t save this page. Check storage and unlock this phone before resuming.",
          "send_uncertain" =>
            "Send unconfirmed. Check the chat before trying again.",
          "invalid_target" => "This message can no longer be changed.",
          "action_pending" =>
            "A change is still pending. Check the chat before trying again.",
          "history_unavailable" => "Couldn’t update encrypted history. Unlock your phone and try again.",
          "offline" => "Reconnect iMessage before trying again.",
          "invalid_send" => "Check the recipient and message.",
          "invalid_challenge" =>
            "Verification expired. Reconnect to try again.",
          "hardware_restore_failed" =>
            "Could not restore this phone’s saved connection.",
          _ => "The iMessage connection needs attention. Check your account and try again.",
        };
      }
      // A persisted message remains visible when it leaves the worker’s
      // live window, but actions require a currently verified native target.
      if (publish && next["messages"] is List) {
        for (final Map<String, Wire> chat in chats.values) {
          chat.updateAll(
            (_, row) =>
                row["actionable"] == true ? {...row, "actionable": false} : row,
          );
        }
      }
      for (final Wire row
          in (next["messages"] as List<Object?>? ?? const [])
              .whereType<Wire>()) {
        final mine = row["mine"] == true;
        final ({String peer, String sender}) route = (
          sender: row[mine ? "sender" : "recipient"]! as String,
          peer: row[mine ? "recipient" : "sender"]! as String,
        );
        (chats[route] ??= {})[row["id"]! as String] = mine
            ? _asShown(row)
            : row;
      }
      _showUnconfirmed();
      if (type == "stop") chats.clear();
      if (connected) {
        _attempts = 0;
        _reconnect?.cancel();
        if (newlyConnected && scope != null) _findUnsent(scope).ignore();
        if (newlyConnected &&
            localAndroid &&
            !_resuming &&
            !_stoppedByUser &&
            scope != null &&
            state["challengeId"] == null) {
          try {
            await connectIMessageBackground(scope);
          } on Object {
            // A failed service start must not invalidate a live connection.
            error ??= "Check iMessage in Background delivery.";
          }
          if (_closed || login != _login) return false;
        }
      } else if (code == "runtime_failed" ||
          code == "native_owner_restart_required") {
        _retryConnection();
      }
      if (connected ||
          const ["registering", "recovering"].contains(state["lifecycle"]) ||
          stage == "registered" && code == null) {
        _poll = Timer(
          const Duration(seconds: 2),
          () => unawaited(request("poll")),
        );
      }

      return code == null;
    } on Object {
      if (login != _login) return false;
      publish = true;
      state = const {"stage": "unavailable"};
      if (poll) _retryConnection();
      error = mutation
          ? "Send unconfirmed. Check the chat before trying again."
          : "The local worker is unavailable. Stop it and reconnect.";
      return false;
    } finally {
      busy = false;
      _wake();
      if (!_closed && publish) notifyListeners();
      _drainResume();
    }
  }

  /// Whether a login, or anything one saved, is on this phone. Asked because
  /// a stopped connection leaves no trace here after a restart. It only looks
  /// for files and never starts the worker.
  Future<bool> hasSavedData() async {
    if (_closed || !localAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>("hasData") ?? false;
    } on MissingPluginException {
      return false;
    } on Object {
      // What can't be ruled out must stay possible to sign out of.
      return true;
    }
  }

  /// Signing out of Loom signs iMessage out of this phone too. The worker
  /// ends, then its Apple sign-in, registration, saved messages, drafts and
  /// imported history are erased. Throws when the phone can't confirm that,
  /// so the sign-out can be retried. The imported engine is not account data
  /// and stays. Nothing is sent to Apple or any chat.
  Future<void> signOut() async {
    if (_closed || !localAndroid) return;
    return await (_leaving ??= _signOut().whenComplete(() => _leaving = null));
  }

  Future<void>? _leaving;

  Future<void> _signOut() async {
    _signingOut = true;
    _login++;
    _reads++;
    _stoppedByUser = true;
    _pendingResume = false;
    _reconnect?.cancel();
    _poll?.cancel();
    _wake();
    notifyListeners();
    try {
      try {
        await pauseIMessageBackground();
      } on Object {
        // The erase below stops delivery itself and fails if it can't.
      }
      await MediaDrafts.eraseApple(() async {
        if (await _channel.invokeMethod<bool>("signOut") != true) {
          throw StateError("iMessage is still signed in");
        }
      });
      // A request cut off by the stop reports a missing worker. Let it land
      // first, so setting iMessage up again doesn't find the worker busy.
      for (var i = 0; busy && i < 100; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      _unsent?.reset();
      _refused.clear();
      _unconfirmed.clear();
      _waiting.clear();
      ++_revision;
      await _store.save(null);
      if (_closed) return;
      backup = null;
      historyFailed = false;
    } finally {
      _signingOut = false;
      // The worker may be gone even when the erase failed, so nothing here
      // goes on looking connected.
      _poll?.cancel();
      chats.clear();
      state = const {};
      _scope = null;
      _lastResponse = null;
      _attempts = 0;
      error = null;
      if (!_closed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _closed = true;
    _reconnect?.cancel();
    _poll?.cancel();
    _wake();
    super.dispose();
  }
}
