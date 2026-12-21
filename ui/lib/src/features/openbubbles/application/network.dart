import "dart:async";
import "dart:convert";
import "dart:math";

import "package:flutter/foundation.dart";
import "package:flutter/services.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";

import "../data/backup.dart";
import "../data/store.dart";

bool get localAndroid =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
const privateEngine = bool.fromEnvironment("LOOM_OPENBUBBLES");

final openBubblesProvider = Provider<OpenBubblesNetwork>((ref) {
  final network = OpenBubblesNetwork();
  ref.onDispose(network.dispose);
  if (localAndroid) unawaited(network.loadHistory());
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

  Future<bool> send(Direct route, String text) async {
    if (!connected ||
        !handles.contains(route.sender) ||
        address(route.peer) != route.peer ||
        handles.any((h) => h.toLowerCase() == route.peer.toLowerCase()) ||
        text.trim().isEmpty ||
        text.length > 16384) {
      return false;
    }
    return await request("send", {
      "id": _uuid(),
      "sender": route.sender,
      "recipient": route.peer,
      "text": text,
    });
  }

  Future<bool> request(String type, [Wire fields = const {}]) async {
    if (_closed || busy) return false;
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
      state = next;
      final code = next["errorCode"];
      if (code != null) {
        error = switch (code) {
          "send_uncertain" =>
            "Send unconfirmed. Check the chat before trying again.",
          "invalid_send" => "Check the recipient and message.",
          "invalid_challenge" =>
            "Verification expired. Reconnect to try again.",
          "hardware_restore_failed" =>
            "Could not restore this phone’s saved connection.",
          _ => "The iMessage connection needs attention. Check your account and try again.",
        };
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
      error = type == "send"
          ? "Send unconfirmed. Check the chat before trying again."
          : "The local worker is unavailable. Stop it and reconnect.";
      return false;
    } finally {
      busy = false;
      if (!_closed && publish) notifyListeners();
    }
  }

  @override
  void dispose() {
    _closed = true;
    _poll?.cancel();
    super.dispose();
  }
}
