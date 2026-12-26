import "dart:convert";

import "package:flutter/foundation.dart";
import "package:flutter/services.dart";

import "../../openbubbles/application/contacts.dart" show isLocalRoom;
import "damaged_draft.dart";
import "media_drafts_native.dart"
    if (dart.library.js_interop) "media_drafts_web.dart"
    as storage;

export "damaged_draft.dart";

typedef DraftItem = ({
  /// The staged file's own. One read from a draft always has one: files saved
  /// before they had any get one made from their place, the same each time.
  String? id,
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
          item.id,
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
    // Drafts saved before waveforms were kept have no sixth entry, and those
    // before files had an ID no seventh.
    ...final List<Object?> rest,
  ]) {
    if (rest case [] || [Uint8List? _] || [Uint8List? _, String? _]) {
      return (
        id: rest.length > 1 ? rest[1] as String? : null,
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
  } on Object catch (e) {
    // That says nothing about the draft.
    if (e is OutOfMemoryError) rethrow;
    // Never expose message data through a codec error.
  }
  throw const DamagedDraft();
}

/// [items] with an ID for each saved before files had one. It says which draft
/// it is of, since IDs are compared across rooms, and is saved with the file
/// the next time the draft is.
List<DraftItem> _named(String scope, List<DraftItem> items) => [
  for (final (i, item) in items.indexed)
    if (item.id != null)
      item
    else
      (
        id: "$scope $i",
        name: item.name,
        mime: item.mime,
        bytes: item.bytes,
        caption: item.caption,
        voiceMs: item.voiceMs,
        voiceBars: item.voiceBars,
      ),
];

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
    _damaged.clear();
  }

  /// The drafts found damaged, until something is saved in their place.
  static final _damaged = <String>{};

  /// Whether iMessage was signed out of this phone and not set up since.
  static bool _appleErased = false;
  static bool get appleErased => _appleErased;

  /// Runs iMessage's [erase], which takes its drafts with it. The chat that
  /// was open, or a send that failed with the sign-out, saves its words as it
  /// goes; those saves come after this one in the queue and are dropped, so
  /// nothing of that login is written back. A failed [erase] changes nothing.
  static Future<void> eraseApple(Future<void> Function() erase) =>
      _queue._run(() async {
        await erase();
        _appleErased = true;
        _damaged.clear();
      });

  /// An iMessage login is on this phone again, so its drafts are kept.
  static void keepApple() => _appleErased = false;

  static Future<int> count() => _queue._run(storage.countDrafts);
  static Future<void> discardAll() => _queue._run(() async {
    await storage.discardDrafts();
    _damaged.clear();
  });

  /// Several reads and writes with no other draft operation between them. The
  /// place in the queue is taken as this is called.
  static Future<T> together<T>(Future<T> Function(DraftAccess drafts) action) =>
      _queue._run(() => action(const DraftAccess._()));

  static Future<List<DraftItem>> load(String user, String room) =>
      together((drafts) => drafts.load(user, room));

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

  /// What is saved. Fails with [DamagedDraft] if that can never be read, which
  /// the next [save] then keeps apart; any other failure may pass.
  Future<List<DraftItem>> load(String user, String room) async {
    final String scope = _scope(user, room);
    try {
      final Uint8List? data = await storage.readDraft(scope);
      final List<DraftItem> items = data == null
          ? []
          : data.length < _small
          ? _decode(data)
          : await compute(_decode, data);
      MediaDrafts._damaged.remove(scope);
      return _named(scope, items);
    } on DamagedDraft {
      MediaDrafts._damaged.add(scope);
      rethrow;
    }
  }

  /// Like [load], but a damaged draft holds nothing.
  Future<List<DraftItem>> readable(String user, String room) async {
    try {
      return await load(user, room);
    } on DamagedDraft {
      return [];
    }
  }

  Future<void> save(String user, String room, List<DraftItem> items) async {
    final String scope = _scope(user, room);
    if (MediaDrafts._appleErased && isLocalRoom(room)) return;
    // Having nothing to save is no reason to lose the damaged one.
    final bool apart = MediaDrafts._damaged.contains(scope);
    if (apart && items.isEmpty) return;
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
      apart: apart,
    );
    MediaDrafts._damaged.remove(scope);
  }
}
