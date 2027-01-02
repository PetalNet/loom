import "dart:async";
import "dart:convert";
import "dart:io" show Platform;
import "dart:math";
import "dart:typed_data" show BytesBuilder;

import "package:clock/clock.dart";
import "package:crypto/crypto.dart";
import "package:flutter/foundation.dart";
import "package:flutter/services.dart";
import "package:flutter/widgets.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";

import "../../media/data/media_drafts.dart";
import "../data/backup.dart";
import "../data/store.dart";
import "alerts.dart";

bool get localAndroid =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// Whether this device runs its own iMessage account beside the login: on
/// Android. Whatever has no engine on the device (the offline preview)
/// overrides it off, and nothing else asks why.
final localIMessageProvider = Provider<bool>((_) => localAndroid);

final openBubblesProvider = Provider<OpenBubblesNetwork>((ref) {
  final bool android = localAndroid && Platform.isAndroid;
  final network = OpenBubblesNetwork();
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

/// What takes in what the worker says, and lets go of it.
abstract interface class AppleChats {
  /// The worker's messages, all of them or those that are new.
  void heard(Wire state);

  /// The history was cleared here.
  void cleared();

  /// iMessage is being signed out: nothing of it may stay. Throws if it does.
  Future<void> erase();

  /// It is signed out, and nothing more is kept of it.
  Future<void> erased();
}

/// The connection to iMessage on this phone. It sets it up and passes on what
/// it says; the chats themselves are the core's, as Matrix rooms (see
/// `docs/local-networks.md`). It never passes Apple handles, chat IDs or
/// messages to a server. Only an explicit connection starts the worker.
class OpenBubblesNetwork extends ChangeNotifier {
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

  // The Android delivery service persists messages and marks the next
  // UI poll for a full refresh. Hand off only a healthy connection that
  // explicitly reports that service running. Registration keeps polling.
  void _schedulePoll() {
    _poll = Timer(const Duration(seconds: 2), () {
      if (connected &&
          state["backgroundRunning"] == true &&
          localAndroid &&
          switch (WidgetsBinding.instance.lifecycleState) {
            AppLifecycleState.paused || AppLifecycleState.hidden => true,
            _ => false,
          }) {
        _handedOff = true;
        return;
      }
      unawaited(request("poll"));
    });
  }

  bool _handedOff = false;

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
      if (!allowed()) return;
      final bool enabled = await iMessageBackgroundEnabled();
      if (!allowed()) return;
      if (!enabled) {
        // Delivery may have been switched off while the UI was away.
        if (_handedOff && connected) await request("poll");
        return;
      }
      if (state["challengeId"] != null) return;
      // Android only enables delivery for a saved live login. The worker
      // may already be asking for credentials on our first poll after boot.
      _hadRegistration = true;
      await request("poll");
      if (!allowed() || state["challengeId"] != null) return;
      if (state["errorCode"] == "runtime_failed" ||
          state["errorCode"] == "native_owner_restart_required") {
        final Wire? stopped = await _request(
          "stop",
          const {},
          recovering: true,
        );
        if (!_done(stopped) || !allowed()) {
          return;
        }
      }
      if (!connected &&
          !renewing &&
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

  // Setup and an intentional stop are quiet. An established login which
  // now requires intervention belongs in the same alert as other bridges.
  bool _hadRegistration = false;
  bool get needsAttention =>
      !_stoppedByUser &&
      !_signingOut &&
      !connected &&
      (state["errorCode"] == "registration_failed" ||
          state["errorCode"] == "hardware_restore_failed" ||
          state["errorCode"] == "registration_restore_failed" ||
          state["errorCode"] == "history_scope_unavailable" ||
          state["errorCode"] == "runtime_failed" ||
          state["errorCode"] == "native_owner_restart_required" ||
          _hadRegistration &&
              const {
                "needs_hardware",
                "needs_login",
                "unavailable",
                "stopped",
              }.contains(stage));

  bool get renewing =>
      !connected &&
      state["errorCode"] == null &&
      const {
        "connecting",
        "registering",
        "recovering",
      }.contains(state["lifecycle"]);
  List<String> get handles => (state["handles"] as List<Object?>? ?? const [])
      .whereType<String>()
      .toList();

  /// What shows the messages.
  AppleChats? _chats;

  /// Gives everything the worker says from here on to [chats], beginning
  /// with all that is saved.
  Future<void> attach(AppleChats chats) async {
    _chats = chats;
    await repeat();
  }

  void detach(AppleChats chats) {
    if (identical(_chats, chats)) _chats = null;
  }

  /// The account they stand in is gone from here, and they with it.
  void detachAll() => _chats = null;

  /// Has the next answer hold every message again, not only what is new.
  Future<void> repeat() async {
    _lastResponse = null;
    try {
      await _channel.invokeMethod<void>("repeat");
    } on MissingPluginException {
      // Not this phone's own iMessage.
    }
  }

  /// The key the chats are kept with, made if there is none yet.
  Future<Uint8List> chatKey() async =>
      (await _channel.invokeMethod<Uint8List>("chatKey"))!;

  final _historyLoaded = Completer<void>();

  /// Completes once [backup] was read, or could not be.
  Future<void> get historyLoaded => _historyLoaded.future;

  /// Whether [backup] says what is saved: it was read, and did not fail.
  bool get historyRead => _historyLoaded.isCompleted && !historyFailed;
  Future<void> loadHistory() async {
    try {
      await _loadHistory();
    } finally {
      if (!_historyLoaded.isCompleted) _historyLoaded.complete();
    }
    // Only now does [historyRead] say so.
    if (!_closed) notifyListeners();
  }

  Future<void> _loadHistory() async {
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
  static const int _limit = 16 * 1024 * 1024;

  static Future<Wire> _blob(Wire fields) async {
    final String? result = await _channel.invokeMethod<String>(
      "request",
      jsonEncode({"type": "blob", ...fields}),
    );
    return jsonDecode(result!) as Wire;
  }

  /// What the worker keeps an attachment under.
  static final _source = RegExp(r"^loom-imessage:[A-Za-z0-9_-]{32}$");

  /// Asks the worker for what the core's connector worded: to send something,
  /// or for a file. Answers with the error it gave, if any. Null if nobody
  /// knows whether it was done; nothing here ever asks for it again.
  Future<({Wire answer, Uint8List file})?> ask(
    Wire question,
    Uint8List file,
  ) async {
    final none = Uint8List(0);
    ({Wire answer, Uint8List file}) said([String? error]) =>
        (answer: <String, Object?>{"errorCode": ?error}, file: none);
    final type = question["type"]! as String;
    if (type == "file") {
      final Uint8List bytes = await mediaBytes(question["source"]! as String);
      return (answer: const <String, Object?>{}, file: bytes);
    }
    // The wait below can outlast the login the chat is with (#447).
    final int login = _login;
    final Object? scope = question["login"];
    bool online() =>
        !_closed &&
        !_signingOut &&
        _login == login &&
        connected &&
        _scope != null &&
        handles.isNotEmpty;
    bool ready() =>
        online() && scope == _scope && handles.contains(question["sender"]);
    // Waiting for a connection helps only where that is what is missing.
    String cause() => online() ? "not_this_login" : "offline";
    final Wire fields = {...question}
      ..remove("type")
      ..remove("login");
    if (type == "typing" || type == "read") {
      if (ready()) await _signal(type, fields);
      return said();
    }
    if (!ready()) return said(cause());
    if (type == "sendMedia") {
      if (!await _stage(fields["id"]! as String, _scope!, file, ready)) {
        return said(ready() ? "invalid_send" : cause());
      }
      fields["sha256"] = sha256.convert(file).toString();
    }
    // It takes one request at a time, and would turn this one away.
    while (busy && !_closed) {
      await _answer();
    }
    if (!ready()) return said(cause());
    final Wire? answer = await _request(type, fields);
    return answer == null ? null : said(answer["errorCode"] as String?);
  }

  // Ephemeral signals must not occupy the busy state, replace a newer
  // snapshot, trigger a restore or be replayed after a disconnect.
  Future<void> _signal(String type, Wire fields) async {
    try {
      await _channel.invokeMethod<String>(
        "request",
        jsonEncode({
          "type": type,
          "sender": fields["sender"],
          "recipient": fields["recipient"],
          "at": clock.now().millisecondsSinceEpoch,
          "share": true,
          if (type == "typing") ...{
            "id": fields["id"],
            "active": fields["active"],
          } else
            "targetId": fields["targetId"],
        }),
      );
    } on Object {
      // Never queue an activity signal.
    }
  }

  Completer<void>? _idle;

  /// Completes with the answer the worker is [busy] on.
  Future<void> _answer() => (_idle ??= Completer<void>()).future;

  /// Has everything waiting for an [_answer] look again at what it waits for.
  void _wake() {
    _idle?.complete();
    _idle = null;
  }

  static Future<Uint8List> mediaBytes(String source) async {
    if (!_source.hasMatch(source)) {
      throw StateError("Invalid local attachment");
    }
    final String ticket = _uuid();
    final clock = Stopwatch()..start();
    final int reads = _reads;
    Future<Wire> request(String op, [int? offset]) async {
      // A request after a sign-out would start the worker again.
      if (reads != _reads || clock.elapsed > const Duration(minutes: 3)) {
        throw StateError("Attachment request cancelled");
      }
      final Wire result = await _blob({
        "ticket": ticket,
        "source": source,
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
            "source": source,
            "op": "media_release",
          });
        }
      } on Object {
        // Worker jobs also expire on their own.
      }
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

  /// Release a failed native owner before reopening its saved credentials.
  /// Unlike a user stop this does not turn off background delivery.
  Future<void> reconnect() async {
    if (connected || renewing || busy || _closed || _signingOut) return;
    final int generation = _login;
    final Wire? stopped = await _request("stop", const {}, recovering: true);
    if (generation != _login ||
        _closed ||
        _signingOut ||
        stopped?["stage"] != "stopped") {
      return;
    }
    await request("restore");
  }

  /// Asks the worker for something, and says whether it was done.
  Future<bool> request(String type, [Wire fields = const {}]) async =>
      _done(await _request(type, fields));

  static bool _done(Wire? answer) =>
      answer != null && answer["errorCode"] == null;

  /// Null if it wasn't asked, or never answered.
  Future<Wire?> _request(
    String type,
    Wire fields, {
    bool recovering = false,
  }) async {
    if (_closed ||
        busy ||
        _signingOut ||
        (type == "clearHistory" && !connected)) {
      return null;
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
    _handedOff = false;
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
      if (_closed || login != _login) return null;
      final next = jsonDecode(value!) as Wire;
      publish = !poll || value != _lastResponse;
      _lastResponse = value;
      final Object? code = next["errorCode"];
      if (next["connected"] == true ||
          next["stage"] == "registered" ||
          type == "restore_background") {
        _hadRegistration = true;
      }
      final scope = next["historyScope"] as String?;
      if (next["lifecycle"] == "connecting" &&
          next["stage"] == "registered" &&
          code == null) {
        // A temporary transport outage is not a different login.
        state = next;
        _chats?.heard(const {});
        _schedulePoll();
        return next;
      }
      if (type == "clearHistory" && code == null) _chats?.cleared();
      if (_scope != scope && poll) error = null;
      final bool newlyConnected = !connected || scope != _scope;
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
          "history_scope_unavailable" => "Couldn’t read the saved iMessage login. Unlock this phone and reconnect.",
          "registration_failed" =>
            "iMessage registration failed. Reconnect with your saved login.",
          "reregister_failed" => "Couldn’t refresh iMessage registration. Check your connection and try again.",
          "hardware_restore_failed" =>
            "Could not restore this phone’s saved connection.",
          _ => "The iMessage connection needs attention. Check your account and try again.",
        };
      }
      if (publish) _chats?.heard(type == "stop" ? const {} : next);
      if (connected) {
        _attempts = 0;
        _reconnect?.cancel();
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
          if (_closed || login != _login) return null;
        }
      } else if (code == "runtime_failed" ||
          code == "native_owner_restart_required") {
        _retryConnection();
      }
      if (connected ||
          const ["registering", "recovering"].contains(state["lifecycle"]) ||
          stage == "registered" && code == null) {
        _schedulePoll();
      }

      return next;
    } on Object {
      if (login != _login) return null;
      publish = true;
      state = const {"stage": "unavailable"};
      _chats?.heard(const {});
      if (poll) _retryConnection();
      error = mutation
          ? "Send unconfirmed. Check the chat before trying again."
          : "The local worker is unavailable. Stop it and reconnect.";
      return null;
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
      await _chats?.erase();
      await MediaDrafts.eraseApple(() async {
        if (await _channel.invokeMethod<bool>("signOut") != true) {
          throw StateError("iMessage is still signed in");
        }
      });
      await _chats?.erased();
      // A request cut off by the stop reports a missing worker. Let it land
      // first, so setting iMessage up again doesn't find the worker busy.
      for (var i = 0; busy && i < 100; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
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
      _hadRegistration = false;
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
