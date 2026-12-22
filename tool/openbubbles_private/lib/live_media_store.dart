import "dart:convert";

import "package:flutter/services.dart";
import "package:loom_openbubbles_engine/loom_openbubbles_engine_generated.dart"
    as native;

const _prefix = "loom-imessage:";

/// Keeps what is needed to download an attachment after the worker restarts,
/// or after its row leaves the live window. Private-worker channel only: the
/// descriptors hold download credentials, are sealed by Android Keystore and
/// never cross to the UI, which only knows the opaque source.
class LiveMediaStore {
  LiveMediaStore({
    required this.scope,
    Future<String> Function(native.Attachment)? describe,
  }) : _describe =
           describe ?? ((attachment) => native.saveAttachment(att: attachment));

  /// The current login generation, or null while signed out.
  final String? Function() scope;
  final Future<String> Function(native.Attachment) _describe;
  static const _channel = MethodChannel("dev.petalcat.loom/openbubbles");
  Future<void> _tail = Future.value();
  int _generation = 0;

  /// Changes when history is cleared, so a running download can stop.
  int get generation => _generation;

  static bool valid(String source) =>
      RegExp("^$_prefix[A-Za-z0-9_-]{32}\$").hasMatch(source);

  static Future<T?> _call<T>(
    String method,
    String scope, [
    Map<String, Object?> data = const {},
  ]) => _channel.invokeMethod<T>(method, {"scope": scope, ...data});

  // One at a time, so forgetting an attachment never overtakes saving it.
  Future<T> _queue<T>(Future<T> Function() job) {
    final result = _tail.then((_) => job());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  /// A failed save only costs playback after a restart, never the message.
  Future<void> save(String source, native.Attachment attachment) async {
    final id = scope();
    if (id == null) return;
    final generation = _generation;
    try {
      await _queue(() async {
        final bytes = utf8.encode(await _describe(attachment));
        if (generation != _generation) return;
        await _call<void>("mediaSave", id, {
          "id": source.substring(_prefix.length),
          "bytes": bytes,
        });
      });
    } on Object {
      // Still playable from the live row.
    }
  }

  Future<void> forget(String source) async {
    final id = scope();
    if (id == null) return;
    try {
      await _queue(
        () => _call<void>("mediaForget", id, {
          "id": source.substring(_prefix.length),
        }),
      );
    } on Object {
      // The unsent row no longer names it.
    }
  }

  /// The original descriptor, or null when it was not kept.
  Future<String?> load(String source) async {
    final id = scope();
    if (id == null || !valid(source)) return null;
    final bytes = await _queue(
      () => _call<Uint8List>("mediaLoad", id, {
        "id": source.substring(_prefix.length),
      }),
    );
    return bytes == null ? null : utf8.decode(bytes);
  }

  Future<void> clear() async {
    _generation++;
    final id = scope();
    if (id != null) await _queue(() => clearScope(id));
  }

  static Future<void> clearScope(String scope) =>
      _call<void>("mediaClear", scope);
}
