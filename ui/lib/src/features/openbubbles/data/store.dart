import "package:flutter/foundation.dart";
import "package:flutter/services.dart";

import "backup.dart";

/// Device-local Android history. No fallback to shared preferences, files,
/// a Matrix session or the network when the platform store is unavailable.
class HistoryStore {
  const new();

  static const _channel = MethodChannel(
    "dev.petalnet.loom/openbubbles_history",
  );

  // Serialize across instances, including time spent encoding in an isolate.
  // Clearing during a large import must not let that save finish after clear.
  static Future<void> _tail = Future.value();

  /// For widget tests, which each run on a clock of their own.
  @visibleForTesting
  static void reset() => _tail = Future.value();

  Future<T> _run<T>(Future<T> Function() action) {
    final Future<T> result = _tail.then((_) => action());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<Backup?> load() => _run(() async {
    final Uint8List? bytes = await _channel.invokeMethod<Uint8List>("load");
    if (bytes == null) return null;
    return await compute(_decode, bytes);
  });

  Future<void> save(Backup? value) => _run(() async {
    if (value == null) {
      await _channel.invokeMethod<void>("clear");
      return;
    }
    final Uint8List bytes = await compute(_encode, value);
    await _channel.invokeMethod<void>("save", bytes);
  });
}

// Versioned, private snapshot of projected data only. No raw archive,
// attachments, OpenBubbles settings or Matrix identifiers are stored.
const _codec = StandardMessageCodec();

Uint8List _encode(Backup backup) {
  final ByteData data = _codec.encodeMessage([
    1,
    backup.skipped,
    [
      for (final chat in backup.chats)
        [
          chat.id,
          chat.title,
          [
            for (final m in chat.messages)
              [
                m.id,
                m.sender,
                m.text,
                m.mine,
                m.time.millisecondsSinceEpoch,
                m.hasAttachments,
                ?m.replyTo,
              ],
          ],
        ],
    ],
  ])!;
  return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
}

Backup _decode(Uint8List data) {
  try {
    final Object? value = _codec.decodeMessage(ByteData.sublistView(data));
    if (value case [1, final int skipped, final List<Object?> chats]) {
      return Backup(
        skipped: skipped,
        chats: List.unmodifiable(chats.map(_chat)),
      );
    }
  } on Object {
    // Do not surface a codec exception that may contain private data.
  }
  throw const FormatException("Cannot read the saved iMessage history.");
}

BackupChat _chat(Object? row) {
  if (row
      case [final String id, final String title, final List<Object?> messages]
      when messages.isNotEmpty) {
    return BackupChat(
      id: id,
      title: title,
      messages: List.unmodifiable(messages.map(_message)),
    );
  }
  throw const FormatException();
}

BackupMessage _message(Object? row) {
  if (row
      case [
        final String id,
        final String sender,
        final String text,
        final bool mine,
        final int time,
        final bool media,
        // Saved before Loom kept replies, or not one.
        ...final List<Object?> reply,
      ]
      when reply.length < 2) {
    return BackupMessage(
      id: id,
      sender: sender,
      text: text,
      mine: mine,
      time: DateTime.fromMillisecondsSinceEpoch(time),
      hasAttachments: media,
      replyTo: reply.firstOrNull as String?,
    );
  }
  throw const FormatException();
}
