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
    this.fileId,
  });

  final String id;
  final String text;
  final int time;
  final String? reply;

  /// The name of the file, saved on its own beside the list.
  final String? file;

  /// The ID it was staged with.
  final String? fileId;

  /// Given to the worker, which may have sent it whatever happened since.
  bool _handed = false;
  bool _stored = false;

  Map<String, Object?> _json() => {
    "id": id,
    "text": text,
    "time": time,
    "reply": ?reply,
    "file": ?file,
    "fileId": ?fileId,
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
        fileId: json["fileId"] as String?,
      ).._handed = json["handed"] == true;
    }
    throw const FormatException("Cannot open unsent messages");
  }
}

/// A chat with messages waiting, as it is found again after a restart: the
/// worker may have no message of its own there.
typedef UnsentChat = ({String scope, String sender, String peer});

class _Room {
  /// The chat, once something of this run waits there, and since when.
  (UnsentChat, int)? chat;

  /// What came back is in the draft, and may be all there is of the chat.
  bool drafted = false;

  /// What the last run left: nothing until the room is opened.
  List<UnsentItem> before = [];
  final now = <UnsentItem>[];
  bool opened = false;

  /// What is saved can't be read for now. Nothing new is saved over it.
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

  /// Where [_index] is saved, among the rooms.
  static const _listed = "$localApple:rooms";
  final _rooms = <String, _Room>{};

  /// The chats with something waiting, by room, or null until it is read. A
  /// room's ID is a hash, so this is the only way back to its chat.
  Map<String, (UnsentChat, int)>? _index;
  bool _indexUnreadable = false;

  _Room _room(String id) => _rooms[id] ??= _Room();

  /// Saves [item], and [file]'s bytes with it. Its place among the drafts is
  /// taken as this is called, so it is saved before the bar is cleared. With
  /// no [chat] it can only be found by the room's ID.
  void add(String id, UnsentChat? chat, UnsentItem item, [DraftItem? file]) {
    final _Room room = _room(id);
    if (chat != null) room.chat ??= (chat, item.time);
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

  /// Marks an item as never taken after all: the worker turned it away. Until
  /// it is in its chat's draft this copy is all there is of it, so it is one
  /// to put back.
  void refused(String id, String itemId) {
    final _Room room = _room(id);
    final UnsentItem? item = room.now
        .where((item) => item.id == itemId)
        .firstOrNull;
    if (item == null || !item._handed) return;
    item._handed = false;
    room.version++;
    _flush(id, room).ignore();
  }

  /// Forgets an item that was [sent], or that is in its chat's draft again.
  /// There it may be all there is of a chat that is [bare]: one the worker
  /// has no message of. That chat stays listed, and [chats] looks on the next
  /// start whether its draft still holds anything.
  void remove(
    String id,
    String itemId, {
    required bool sent,
    bool bare = false,
  }) {
    final _Room room = _room(id);
    // The worker has a message of the chat now, so it needs no help.
    if (sent) {
      room.drafted = false;
    } else if (bare) {
      room.drafted = true;
    }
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

  /// Drops what [recover] returns, in every chat of [scope] and in [rooms],
  /// for when the history is cleared. A chat not opened since the restart is
  /// no exception.
  Future<void> forget(String? scope, Iterable<String> rooms) async {
    final ids = {...rooms};
    await MediaDrafts.together((drafts) async {
      ids.addAll([
        for (final MapEntry(:key, :value) in (await _open(drafts)).entries)
          if (value.$1.scope == scope) key,
      ]);
      for (final id in ids) {
        final _Room room = _room(id);
        try {
          await _write(drafts, id, room);
          final int had = room.before.length;
          room.before.removeWhere((item) => item._handed);
          if (room.before.length == had) continue;
          room.version++;
          await _write(drafts, id, room);
        } on Object {
          // The others are cleared all the same.
        }
      }
    });
  }

  /// The chats of [scope] an earlier run left something in, with when it was
  /// written and whether it is in the chat's draft. Puts it there first.
  Future<List<({UnsentChat chat, int time, bool draft})>> chats(String scope) =>
      MediaDrafts.together((drafts) async {
        final found = <({UnsentChat chat, int time, bool draft})>[];
        final gone = <String>[];
        final Map<String, (UnsentChat, int)> index = {...await _open(drafts)};
        for (final MapEntry(key: id, value: (chat, time)) in index.entries) {
          if (chat.scope != scope) continue;
          final _Room room = _room(id);
          var draft = true;
          try {
            await _write(drafts, id, room);
            draft = await _hasDraft(drafts, id);
          } on Object {
            // What can't be written is still there.
          }
          if (draft ||
              room.unreadable ||
              room.before.isNotEmpty ||
              room.now.isNotEmpty) {
            found.add((chat: chat, time: time, draft: draft));
          } else {
            gone.add(id);
          }
        }
        if (gone.isNotEmpty) {
          await _saveIndex(
            drafts,
            {..._index!}..removeWhere((id, _) => gone.contains(id)),
          );
        }
        return found;
      });

  /// Whether the chat's draft holds anything. What can't be read is there.
  static Future<bool> _hasDraft(DraftAccess drafts, String id) async {
    try {
      return (await drafts.load(appleTextDrafts, id)).isNotEmpty ||
          (await drafts.load(localApple, id)).isNotEmpty;
    } on Object {
      return true;
    }
  }

  Future<Map<String, (UnsentChat, int)>> _open(DraftAccess drafts) async {
    if (_index case final index?) return index;
    try {
      return _index = _chats(await drafts.readable(_user, _listed));
    } on Object {
      _indexUnreadable = true;
      return _index = {};
    }
  }

  static Map<String, (UnsentChat, int)> _chats(List<DraftItem> saved) => {
    if (saved.firstOrNull case final list?)
      for (final MapEntry(:key, :value) in (jsonDecode(
        utf8.decode(list.bytes),
      ) as Map<String, Object?>).entries)
        if (value case [
          final String scope,
          final String sender,
          final String peer,
          final int time,
        ])
          key: ((scope: scope, sender: sender, peer: peer), time),
  };

  /// Without it a chat may not be listed after a restart, but nothing saved
  /// is lost, so failing to write it holds nothing up.
  Future<void> _saveIndex(
    DraftAccess drafts,
    Map<String, (UnsentChat, int)> index,
  ) async {
    try {
      final Map<String, (UnsentChat, int)> all = _indexUnreadable
          ? {..._chats(await drafts.readable(_user, _listed)), ...index}
          : index;
      await drafts.save(_user, _listed, [
        if (all.isNotEmpty)
          _json({
            for (final MapEntry(:key, value: (chat, time)) in all.entries)
              key: [chat.scope, chat.sender, chat.peer, time],
          }),
      ]);
      _indexUnreadable = false;
      _index = all;
    } on Object {
      // The next change writes it again.
    }
  }

  static DraftItem _json(Object value) => (
    id: null,
    name: "",
    mime: "application/json",
    bytes: utf8.encode(jsonEncode(value)),
    caption: "",
    voiceMs: null,
    voiceBars: null,
  );

  /// Everything saved was erased with the login.
  void reset() {
    _rooms.clear();
    _index = null;
    _indexUnreadable = false;
  }

  Future<void> _flush(String id, _Room room) =>
      MediaDrafts.together((drafts) => _write(drafts, id, room));

  Future<void> _write(DraftAccess drafts, String id, _Room room) async {
    if (!room.opened) {
      room.opened = true;
      try {
        room.before = _list(await drafts.readable(_user, id));
      } on Object {
        room.unreadable = true;
      }
      if (room.before.isNotEmpty) await _putBack(drafts, id, room);
    } else if (room.unreadable && room.now.isNotEmpty) {
      try {
        // The chat can be open by now, so its draft is left alone. What is
        // found here goes into it on the next start.
        room
          ..before = _list(await drafts.readable(_user, id))
          ..unreadable = false;
      } on Object {
        // Nothing is saved over it. The next change tries again.
      }
    }
    if (room.unreadable || room.written == room.version) return;
    final int version = room.version;
    final List<UnsentItem> items = [...room.before, ...room.now];
    final Map<String, (UnsentChat, int)> index = await _open(drafts);
    if (room.chat case final chat?
        when (items.isNotEmpty || room.drafted) && !index.containsKey(id)) {
      await _saveIndex(drafts, {...index, id: chat});
    }
    await drafts.save(_user, id, [
      if (items.isNotEmpty) _json([for (final item in items) item._json()]),
    ]);
    room.written = version;
    if (items.isEmpty && !room.drafted && index.containsKey(id)) {
      await _saveIndex(drafts, {...index}..remove(id));
    }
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
      // The draft can still hold a file that was on its way. What was handed
      // over shows as unconfirmed, and the rest is back already.
      final Set<String> handed = {
        for (final item in room.before)
          if (item._handed) ?item.fileId,
      };
      final List<DraftItem> saved = await drafts.readable(localApple, id);
      final List<DraftItem> staged = [
        for (final item in saved)
          if (!handed.contains(item.id)) item,
      ];
      final AppleDraft draft = readAppleDraft(
        await drafts.readable(appleTextDrafts, id),
      );
      final Set<String> back = {for (final item in staged) ?item.id};
      final taken = <UnsentItem>[];
      final files = <DraftItem>[];
      final words = <String>[];
      // Leaves room for the captions, which the limit counts too.
      int left =
          draftByteLimit -
          1024 * 1024 -
          staged.fold(0, (n, item) => n + item.bytes.length);
      for (final UnsentItem item in room.before.where((i) => !i._handed)) {
        // One that was handed over as well shows as unconfirmed already. What
        // was written anew for this try is nowhere else.
        if (back.contains(item.fileId) || handed.contains(item.fileId)) {
          // What the draft keeps can have joined them to other words, on a
          // start that was cut off before the copies went.
          final bool said =
              _holds(draft.text, item.text) ||
              staged.any(
                (file) =>
                    (file.id == item.fileId || file == staged.first) &&
                    _holds(file.caption, item.text),
              ) ||
              room.before.any(
                (other) =>
                    other._handed &&
                    other.fileId == item.fileId &&
                    other.text == item.text,
              ) ||
              taken.any(
                (other) =>
                    other.fileId == item.fileId && other.text == item.text,
              );
          if (!said) words.add(item.text);
          taken.add(item);
          continue;
        }
        final DraftItem? file = item.file == null
            ? null
            : (await drafts.readable(_user, "$id:${item.id}")).firstOrNull;
        if (file != null) {
          left -= file.bytes.length;
          // The rest keeps its order, and waits for the next start.
          if (left < 0 || staged.length + files.length >= draftItemLimit) break;
        }
        if (file == null || files.isEmpty) words.add(item.text);
        if (file != null) files.add(_captioned(file, item.text));
        taken.add(item);
      }
      if (taken.isNotEmpty || staged.length < saved.length) {
        words.add(draft.text);
        final all = <DraftItem>[...files, ...staged];
        if (all.isEmpty) {
          if (saved.isNotEmpty) await drafts.save(localApple, id, []);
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
      if (taken.isNotEmpty) room.drafted = true;
      room.version++;
    } on Object {
      // Still saved where it was, to try again on the next start.
    }
  }

  static bool _holds(String all, String text) =>
      "\n$all\n".contains("\n$text\n");

  static String _lines(List<String> words) =>
      words.where((text) => text.trim().isNotEmpty).join("\n");

  static DraftItem _captioned(DraftItem file, String caption) => (
    id: file.id,
    name: file.name,
    mime: file.mime,
    bytes: file.bytes,
    caption: caption,
    voiceMs: file.voiceMs,
    voiceBars: file.voiceBars,
  );
}
