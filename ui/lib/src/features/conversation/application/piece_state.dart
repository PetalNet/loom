import "dart:async";
import "dart:convert";

import "package:crypto/crypto.dart";
import "package:flutter/foundation.dart";

import "../../session/domain/session.dart";
import "../domain/agent_parts.dart";
import "../domain/piece_history.dart";

/// Scope state to the exact schema and message. Even a same-number edit
/// must not inherit private answers entered for a different set of fields.
String pieceFingerprint(PieceHistory history, PieceVersion version) => sha256
    .convert(
      utf8.encode(
        jsonEncode([
          history.key.room,
          history.key.sender,
          history.key.id,
          history.kind,
          version.source,
          version.rev,
          version.title,
          version.data,
        ]),
      ),
    )
    .toString();

/// Serialize writes per session so closing and immediately reopening a chat
/// waits for its last edit. Storage failure never falls back to plaintext.
class PieceState {
  new(this.storage, this.key);
  final PieceStorage? storage;
  final String key;
  final AgentMap data = {};
  static final _queues = Expando<Map<String, Future<void>>>();
  Timer? _timer;

  Future<PieceState> load() async {
    final PieceStorage? store = storage;
    if (store == null) return this;
    try {
      await _queues[store]?[key];
      final String? raw = await store.pieceState(key);
      if (raw != null) {
        final Object? saved = jsonDecode(raw);
        if (saved is AgentMap) data.addAll(saved);
      }
    } on Object {
      debugPrint("Widget state unavailable on this device.");
    }
    return this;
  }

  void set(String name, Object? value) {
    data[name] = value;
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 300), flush);
  }

  void flush() {
    if (_timer == null) return;
    _timer?.cancel();
    _timer = null;
    final PieceStorage? store = storage;
    if (store == null) return;
    final String raw = jsonEncode(data);
    if (utf8.encode(raw).length > 65536) return;
    final Map<String, Future<void>> jobs = _queues[store] ??= {};
    final Future<void>? before = jobs[key];
    late final Future<void> next;
    Future<void> run() async {
      try {
        await before;
        await store.pieceState(key, update: raw);
      } on Object {
        debugPrint("Couldn’t save widget state on this device.");
      } finally {
        if (identical(jobs[key], next)) unawaited(jobs.remove(key));
      }
    }

    jobs[key] = next = run();
  }
}
