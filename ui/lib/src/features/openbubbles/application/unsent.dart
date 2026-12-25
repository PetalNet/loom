import "dart:async";
import "dart:convert";

import "../../media/data/media_drafts.dart";
import "../../settings/application/control.dart" show localApple;
import "drafts.dart";

/// A message on its way out: its words, or a file's caption.
class UnsentItem {
  new({
    required this.id,
    required this.text,
    required this.time,
    this.reply,
    this.file,
  });

  final String id;
  final String text;
  final int time;
  final String? reply;

  /// The name of the file, saved on its own beside the list.
  final String? file;

  /// Given to the worker, which may have sent it whatever happened since.
  bool _handed = false;
  bool _stored = false;

  Map<String, Object?> _json() => {
    "id": id,
    "text": text,
    "time": time,
    "reply": ?reply,
    "file": ?file,
    if (_handed) "handed": true,
  };

  static UnsentItem _read(Object? json) {
    if (json case {
      "id": final String id,
      "text": final String text,
      "time": final int time,
    }) {
      return UnsentItem(
        id: id,
        text: text,
        time: time,
        reply: json["reply"] as String?,
        file: json["file"] as String?,
      ).._handed = json["handed"] == true;
    }
    throw const FormatException("Cannot open unsent messages");
  }
}

class _Room {
  /// What the last run left: nothing until the room is opened.
  List<UnsentItem> before = [];
  final now = <UnsentItem>[];
  bool opened = false;

  /// What is saved can't be read. It is left as it is, and nothing new is
  /// saved over it.
  bool unreadable = false;
  int version = 0;
  int written = 0;
}

/// Keeps a copy of every message still waiting to go to the iMessage worker,
/// in the phone's encrypted draft store, so one the app was closed on is not
/// lost (#447). Nothing here sends anything: what never reached the worker
/// goes back into its chat's draft when that chat is next opened.
///
/// A copy that can't be saved never holds the message itself back.
class UnsentItems {
  static const _user = "$localApple:unsent";
  final _rooms = <String, _Room>{};

  _Room _room(String id) => _rooms[id] ??= _Room();

  /// Saves [item], and [file]'s bytes with it. Its place among the drafts is
  /// taken as this is called, so it is saved before the bar is cleared.
  void add(String id, UnsentItem item, [DraftItem? file]) {
    final _Room room = _room(id);
    room.now.add(item);
    room.version++;
    _flush(id, room).ignore();
    if (file == null) return;
    MediaDrafts.together((drafts) async {
      if (room.unreadable || item._handed || !room.now.contains(item)) return;
      item._stored = true;
      await drafts.save(_user, "$id:${item.id}", [file]);
    }).ignore();
  }

  /// Marks an item as given to the worker. Done once that is saved, so it can
  /// never come back as if it was certainly not sent.
  Future<void> handed(String id, String itemId) async {
    final _Room room = _room(id);
    room.now.where((item) => item.id == itemId).firstOrNull?._handed = true;
    room.version++;
    try {
      await _flush(id, room).timeout(const Duration(seconds: 5));
    } on TimeoutException {
      // It is still being written. The message has waited long enough.
    } on Object {
      // Without room to say so, having no copy is as good. The next change
      // writes the others again.
      room.written = -1;
      await MediaDrafts.together((drafts) => drafts.save(_user, id, []))
          .timeout(const Duration(seconds: 5))
          .catchError((Object _) {});
    }
  }

  /// Forgets an item that was sent, or that went back to its message bar.
  void remove(String id, String itemId) {
    final _Room room = _room(id);
    final List<UnsentItem> gone = [
      ...room.now,
      ...room.before,
    ].where((item) => item.id == itemId).toList();
    room.now.removeWhere(gone.contains);
    room.before.removeWhere(gone.contains);
    room.version++;
    MediaDrafts.together((drafts) async {
      if (gone.any((item) => item._stored)) {
        await drafts.save(_user, "$id:$itemId", []);
      }
      await _write(drafts, id, room);
    }).ignore();
  }

  /// Puts what the last run never handed over back into the chat's draft,
  /// once. Returns what it did hand over without hearing back.
  Future<List<UnsentItem>> recover(String id) async {
    final _Room room = _room(id);
    try {
      await _flush(id, room);
    } on Object {
      // What is saved stays, for the next start.
    }
    return [...room.before.where((item) => item._handed)];
  }

  /// Drops what [recover] returned, for when a chat's history is cleared.
  Future<void> forget(String id) async {
    await recover(id);
    final _Room room = _room(id);
    room.before.removeWhere((item) => item._handed);
    room.version++;
    await _flush(id, room);
  }

  /// Everything saved was erased with the login.
  void reset() => _rooms.clear();

  Future<void> _flush(String id, _Room room) =>
      MediaDrafts.together((drafts) => _write(drafts, id, room));

  Future<void> _write(DraftAccess drafts, String id, _Room room) async {
    if (!room.opened) {
      room.opened = true;
      try {
        room.before = _list(await drafts.load(_user, id));
      } on Object {
        room.unreadable = true;
      }
      if (room.before.isNotEmpty) await _putBack(drafts, id, room);
    }
    if (room.unreadable || room.written == room.version) return;
    final int version = room.version;
    final List<UnsentItem> items = [...room.before, ...room.now];
    await drafts.save(_user, id, [
      if (items.isNotEmpty)
        (
          name: "",
          mime: "application/json",
          bytes: utf8.encode(
            jsonEncode([for (final item in items) item._json()]),
          ),
          caption: "",
          voiceMs: null,
          voiceBars: null,
        ),
    ]);
    room.written = version;
  }

  static List<UnsentItem> _list(List<DraftItem> saved) => saved.isEmpty
      ? []
      : (jsonDecode(utf8.decode(saved.single.bytes)) as List<Object?>)
            .map(UnsentItem._read)
            .toList();

  /// Joins what was never handed over to the chat's draft, oldest first and
  /// above what the draft already holds, which was typed later. The words go
  /// into the first file's caption when there are files, since a chat's draft
  /// is either words or files. The draft is saved before the copies go: closed
  /// in between, the draft holds something twice rather than not at all.
  Future<void> _putBack(DraftAccess drafts, String id, _Room room) async {
    try {
      final List<DraftItem> staged = await drafts.load(localApple, id);
      final AppleDraft draft = readAppleDraft(
        await drafts.load(appleTextDrafts, id),
      );
      final taken = <UnsentItem>[];
      final files = <DraftItem>[];
      final words = <String>[];
      // Leaves room for the captions, which the limit counts too.
      int left =
          draftByteLimit -
          1024 * 1024 -
          staged.fold(0, (n, item) => n + item.bytes.length);
      for (final UnsentItem item in room.before.where((i) => !i._handed)) {
        final DraftItem? file = item.file == null
            ? null
            : (await drafts.load(_user, "$id:${item.id}")).firstOrNull;
        if (file != null) {
          left -= file.bytes.length;
          // The rest keeps its order, and waits for the next start.
          if (left < 0 || staged.length + files.length >= draftItemLimit) break;
        }
        if (file == null || files.isEmpty) words.add(item.text);
        if (file != null) files.add(_captioned(file, item.text));
        taken.add(item);
      }
      if (taken.isNotEmpty) {
        words.add(draft.text);
        final all = <DraftItem>[...files, ...staged];
        if (all.isEmpty) {
          await drafts.save(
            appleTextDrafts,
            id,
            writeAppleDraft(
              _lines(words),
              draft.reply ??
                  taken.map((item) => item.reply).nonNulls.firstOrNull,
            ),
          );
        } else {
          if (files.isEmpty) words.add(staged.first.caption);
          all.first = _captioned(all.first, _lines(words));
          await drafts.save(localApple, id, all);
          // Nor can a file answer a message there.
          await drafts.save(appleTextDrafts, id, []);
        }
      }
      for (final UnsentItem item in room.before) {
        if (item.file != null && (item._handed || taken.contains(item))) {
          await drafts.save(_user, "$id:${item.id}", []);
        }
      }
      room.before.removeWhere(taken.contains);
      room.version++;
    } on Object {
      // Still saved where it was, to try again on the next start.
    }
  }

  static String _lines(List<String> words) =>
      words.where((text) => text.trim().isNotEmpty).join("\n");

  static DraftItem _captioned(DraftItem file, String caption) => (
    name: file.name,
    mime: file.mime,
    bytes: file.bytes,
    caption: caption,
    voiceMs: file.voiceMs,
    voiceBars: file.voiceBars,
  );
}
