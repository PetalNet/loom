import "dart:convert";

import "package:flutter/foundation.dart";
import "package:flutter/services.dart";

import "media_drafts_native.dart"
    if (dart.library.js_interop) "media_drafts_web.dart"
    as storage;

typedef DraftItem = ({
  String name,
  String? mime,
  Uint8List bytes,
  String caption,
  int? voiceMs,

  /// The waveform a voice note's recorder drew, each level from 0 to 255.
  Uint8List? voiceBars,
});

const _codec = StandardMessageCodec();
const draftItemLimit = 100;

/// What is quicker to pack than starting an isolate for it.
const int _small = 32 * 1024;
const int draftByteLimit = 32 * 1024 * 1024;

String _scope(String user, String room) {
  if (user.isEmpty || room.isEmpty) {
    throw ArgumentError("Missing draft destination");
  }
  return jsonEncode(["loom.media.v1", user, room]);
}

Uint8List _encode(List<DraftItem> items) {
  if (items.length > draftItemLimit ||
      items.fold<int>(0, (n, item) => n + item.bytes.length) > draftByteLimit) {
    throw StateError("Draft exceeds local storage limit");
  }
  final ByteData data = _codec.encodeMessage([
    1,
    [
      for (final item in items)
        [
          item.name,
          item.mime,
          item.bytes,
          item.caption,
          item.voiceMs,
          item.voiceBars,
        ],
    ],
  ])!;
  if (data.lengthInBytes > draftByteLimit) {
    throw StateError("Draft exceeds local storage limit");
  }
  return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
}

DraftItem _item(Object? item) {
  if (item case [
    final String name,
    final String? mime,
    final Uint8List bytes,
    final String caption,
    final int? voiceMs,
    // Drafts saved before waveforms were kept have no sixth entry.
    ...final List<Object?> rest,
  ]) {
    if (rest case [] || [Uint8List? _]) {
      return (
        name: name,
        mime: mime,
        bytes: bytes,
        caption: caption,
        voiceMs: voiceMs,
        voiceBars: rest.firstOrNull as Uint8List?,
      );
    }
  }
  throw const FormatException();
}

List<DraftItem> _decode(Uint8List data) {
  try {
    if (data.length > draftByteLimit) throw const FormatException();
    if (_codec.decodeMessage(ByteData.sublistView(data))
        case [1, final List<Object?> items]
        when items.length <= draftItemLimit) {
      return items.map(_item).toList();
    }
  } on Object {
    // Never expose message data through a codec error.
  }
  throw const FormatException("Cannot open saved media draft");
}

/// Ordered across save/load/clear, including time spent encoding and sealing.
/// A failed update leaves the previous committed snapshot intact.
final class MediaDrafts {
  new _();
  static final _queue = MediaDrafts._();
  Future<void> _tail = Future.value();

  Future<T> _run<T>(Future<T> Function() action) {
    final Future<T> result = _tail.then((_) => action());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  /// For widget tests, which each run on a clock of their own: an operation
  /// queued behind one from an earlier test would wait on that test's clock,
  /// which never moves again.
  @visibleForTesting
  static void reset() {
    _queue._tail = Future.value();
    _appleErased = false;
  }

  /// Whether iMessage was signed out of this phone and not set up since.
  static bool _appleErased = false;

  /// Runs iMessage's [erase], which takes its drafts with it. The chat that
  /// was open, or a send that failed with the sign-out, saves its words as it
  /// goes; those saves come after this one in the queue and are dropped, so
  /// nothing of that login is written back. A failed [erase] changes nothing.
  static Future<void> eraseApple(Future<void> Function() erase) =>
      _queue._run(() async {
        await erase();
        _appleErased = true;
      });

  /// An iMessage login is on this phone again, so its drafts are kept.
  static void keepApple() => _appleErased = false;

  static Future<int> count() => _queue._run(storage.countDrafts);
  static Future<void> discardAll() => _queue._run(storage.discardDrafts);

  /// Several reads and writes with no other draft operation between them. The
  /// place in the queue is taken as this is called.
  static Future<T> together<T>(Future<T> Function(DraftAccess drafts) action) =>
      _queue._run(() => action(const DraftAccess._()));

  static Future<List<DraftItem>> load(
    String user,
    String room, {
    bool orAside = false,
  }) => together((drafts) => drafts.load(user, room, orAside: orAside));

  static Future<void> save(String user, String room, List<DraftItem> items) {
    final snapshot = List<DraftItem>.of(items);
    return savePrepared(user, room, () async => snapshot);
  }

  /// Acquire the same position in the queue before reading any picked files.
  static Future<void> savePrepared(
    String user,
    String room,
    Future<List<DraftItem>> Function() read,
  ) => together((drafts) async => await drafts.save(user, room, await read()));
}

/// Drafts, for as long as [MediaDrafts.together] has them to itself.
final class DraftAccess {
  const new _();

  /// What is saved. With [orAside], for when there is something to save in its
  /// place, a draft that can't be read is tried once more and then moved out
  /// of the way, as it would otherwise stop the chat saving drafts for good.
  /// Nothing reads it there, and it goes with the others on sign-out.
  Future<List<DraftItem>> load(
    String user,
    String room, {
    bool orAside = false,
  }) async {
    final String scope = _scope(user, room);
    if (!orAside) return await _read(scope);
    try {
      return await _read(scope);
    } on Object {
      // The phone's keystore can be busy for a moment.
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    try {
      return await _read(scope);
    } on Object {
      await storage.setDraftAside(scope);
      return [];
    }
  }

  static Future<List<DraftItem>> _read(String scope) async {
    final Uint8List? data = await storage.readDraft(scope);
    if (data == null) return [];
    return data.length < _small ? _decode(data) : await compute(_decode, data);
  }

  Future<void> save(String user, String room, List<DraftItem> items) async {
    final String scope = _scope(user, room);
    if (MediaDrafts._appleErased && user.startsWith("local:imessage")) return;
    final int size = items.fold(
      0,
      (n, item) => n + item.bytes.length + item.caption.length,
    );
    await storage.writeDraft(
      scope,
      items.isEmpty
          ? null
          : size < _small
          ? _encode(items)
          : await compute(_encode, items),
    );
  }
}
