import "dart:async";
import "dart:convert";
import "dart:math";

import "package:flutter/foundation.dart";
import "package:flutter/services.dart";
import "package:flutter/widgets.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";

import "../data/backup.dart";
import "../data/store.dart";
import "alerts.dart";

bool get localAndroid =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

final openBubblesProvider = Provider<OpenBubblesNetwork>((ref) {
  final network = OpenBubblesNetwork();
  ref.onDispose(network.dispose);
  if (localAndroid) {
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
  final raw = input.trim();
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
    handle.replaceFirst(RegExp("^(mailto:|tel:)"), "");

String _uuid() {
  final random = Random.secure();
  final bytes = List.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  final hex = bytes.map((x) => x.toRadixString(16).padLeft(2, "0")).join();
  return [
    hex.substring(0, 8),
    hex.substring(8, 12),
    hex.substring(12, 16),
    hex.substring(16, 20),
    hex.substring(20),
  ].join("-");
}

const tapbacks = {
  "heart": "❤️",
  "like": "👍",
  "dislike": "👎",
  "laugh": "😂",
  "emphasize": "‼️",
  "question": "❓",
};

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
      (!unsend && (row["editCount"] as int? ?? 0) >= 5) ||
      row["time"] is! int) {
    return false;
  }
  final elapsed = DateTime.now().millisecondsSinceEpoch - (row["time"]! as int);
  return elapsed >= 0 &&
      elapsed < Duration(minutes: unsend ? 2 : 15).inMilliseconds;
}

/// This owner never passes Apple handles, chat IDs or messages to LoomSession.
/// Only an explicit connection starts the private worker.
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
    final revision = _revision;
    try {
      final value = await _store.load();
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

  Future<void> replaceBackup(Backup? value) async {
    final revision = ++_revision;
    await _store.save(value);
    if (_closed || revision != _revision) return;
    backup = value;
    historyFailed = false;
    notifyListeners();
  }

  String? _scope;
  String? get historyScope => _scope;

  bool _validRoute(Direct route) =>
      connected &&
      handles.contains(route.sender) &&
      address(route.peer) == route.peer &&
      !handles.any((h) => h.toLowerCase() == route.peer.toLowerCase());

  Future<bool> send(Direct route, String text, {String? replyTo}) async {
    if (!_validRoute(route) ||
        text.trim().isEmpty ||
        text.length > 16384 ||
        (replyTo != null && !canRespond(chats[route]?[replyTo]))) {
      return false;
    }
    return await request("send", {
      "id": _uuid(),
      "sender": route.sender,
      "recipient": route.peer,
      "text": text,
      "replyTo": ?replyTo,
    });
  }

  Future<bool> changeMessage(
    Direct route,
    String targetId,
    String action, {
    String? text,
    String? reaction,
  }) async {
    final row = chats[route]?[targetId];
    if (!_validRoute(route) || row == null || !canRespond(row)) return false;
    final fields = <String, Object?>{
      "id": _uuid(),
      "sender": route.sender,
      "recipient": route.peer,
      "targetId": targetId,
    };
    switch (action) {
      case "reaction":
        if (reaction == null || !tapbacks.containsKey(reaction)) return false;
        fields["reaction"] = reaction;
        fields["enable"] =
            (row["reactions"] as Wire?)?[route.sender] != reaction;
      case "edit":
        if (!canChange(row, unsend: false) ||
            text == null ||
            text.trim().isEmpty ||
            text.length > 16384) {
          return false;
        }
        fields["text"] = text;
      case "unsend":
        if (!canChange(row, unsend: true)) return false;
      default:
        return false;
    }
    return await request(action, fields);
  }

  Future<bool> request(String type, [Wire fields = const {}]) =>
      _request(type, fields);
  Future<bool> _request(
    String type,
    Wire fields, {
    bool recovering = false,
  }) async {
    if (_closed || busy || (type == "clearHistory" && !connected)) return false;
    if (type == "stop" && !recovering) {
      _stoppedByUser = true;
      _reconnect?.cancel();
    } else if (type == "restore" || type == "configure") {
      _stoppedByUser = false;
    }
    final mutation = const {
      "send",
      "edit",
      "reaction",
      "unsend",
    }.contains(type);
    final poll = type == "poll";
    var publish = true;
    busy = true;
    _poll?.cancel();
    if (!poll) {
      error = null;
      notifyListeners();
    }
    try {
      final value = await _channel.invokeMethod<String>(
        "request",
        jsonEncode({
          "type": type,
          if (state["challengeId"] != null) "challengeId": state["challengeId"],
          ...fields,
        }),
      );
      if (_closed) return false;
      final next = jsonDecode(value!) as Wire;
      publish = !poll || value != _lastResponse;
      _lastResponse = value;
      final code = next["errorCode"];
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
      final newlyConnected = !connected || scope != _scope;
      _scope = scope;
      state = next;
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
        for (final chat in chats.values) {
          chat.updateAll(
            (_, row) =>
                row["actionable"] == true ? {...row, "actionable": false} : row,
          );
        }
      }
      for (final row
          in (next["messages"] as List<Object?>? ?? const [])
              .whereType<Wire>()) {
        final mine = row["mine"] == true;
        final route = (
          sender: row[mine ? "sender" : "recipient"]! as String,
          peer: row[mine ? "recipient" : "sender"]! as String,
        );
        (chats[route] ??= {})[row["id"]! as String] = row;
      }
      if (type == "stop") chats.clear();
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
          if (_closed) return false;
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
      publish = true;
      state = const {"stage": "unavailable"};
      if (poll) _retryConnection();
      error = mutation
          ? "Send unconfirmed. Check the chat before trying again."
          : "The local worker is unavailable. Stop it and reconnect.";
      return false;
    } finally {
      busy = false;
      if (!_closed && publish) notifyListeners();
      _drainResume();
    }
  }

  @override
  void dispose() {
    _closed = true;
    _reconnect?.cancel();
    _poll?.cancel();
    super.dispose();
  }
}
