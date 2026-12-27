import "dart:async";
import "dart:convert";

import "package:flutter/foundation.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:hooks_riverpod/misc.dart" show ProviderFamily;

import "../../../shared/console.dart";
import "../../../shared/serial_queue.dart";
import "../../composer/application/room_drafts.dart";
import "../../media/data/media_drafts.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";
import "../data/backup.dart";
import "contacts.dart";
import "moved_drafts.dart";
import "network.dart";

/// Keeps this phone's iMessage chats among the rooms of a session. Null where
/// there are none to keep.
final ProviderFamily<ImessageRooms?, LoomSession> imessageRoomsProvider =
    Provider.autoDispose.family<ImessageRooms?, LoomSession>((ref, session) {
      if (!ref.watch(localIMessageProvider)) return null;
      if (session case final DeviceChats chats) {
        ref.retainSession(session);
        final rooms = ImessageRooms(
          session,
          chats,
          ref.watch(openBubblesProvider),
          ref.watch(controlProvider(session).select((p) => p)),
        );
        ref.onDispose(rooms.dispose);
        unawaited(rooms.start());
        return rooms;
      }
      return null;
    });

/// Settings of a chat from when the app itself kept iMessage chats. They are
/// the room's own now, and move there once it exists.
const _kept = {
  "readThrough",
  "markedUnread",
  "favourite",
  "archived",
  "archiveThrough",
  "muted",
  "lowPriority",
};

/// Carries what the worker says to the core, which makes Matrix rooms of it,
/// and the core's questions to the worker.
class ImessageRooms implements AppleChats {
  new(this._session, this._chats, this._network, this._prefs);
  final LoomSession _session;
  final DeviceChats _chats;
  final OpenBubblesNetwork _network;
  final Control _prefs;

  /// One thing at a time, in the order it was said.
  final _queue = SerialQueue();
  bool _open = false;
  bool _closed = false;
  bool _missed = false;

  /// The rooms [begin] made in this run that may still be empty.
  final _begun = <String>{};

  /// The login whose drafts this run has moved, or tried to.
  String? _moved;
  Backup? _archived;

  /// The login all of whose messages were told of in this run.
  String? _whole;

  Future<void> start() async {
    _network.addListener(_archives);
    // What was kept by an earlier run can be read without a connection.
    if (await _network.hasSavedData() && !_closed) {
      unawaited(_queue.run(_ready).catchError(_failed));
    }
    if (_closed) return;
    await _network.attach(this);
    _archives();
  }

  void dispose() {
    _closed = true;
    _network
      ..removeListener(_archives)
      ..detach(this);
  }

  /// Nothing of a chat is in the message: only what went wrong.
  void _failed(Object error) =>
      consoleError("iMessage chats: ${error.runtimeType}");

  Future<void> _ready() async {
    if (_open || _closed) return;
    // A reply saved without what it answers is looked up in the backup.
    await _network.historyLoaded;
    await _chats.openImessage(
      key: await _network.chatKey(),
      engine: (question, file) async {
        final ({Wire answer, Uint8List file})? said = await _network.ask(
          jsonDecode(question) as Wire,
          file,
        );
        return said == null
            ? null
            : (answer: jsonEncode(said.answer), file: said.file);
      },
    );
    _open = true;
  }

  @override
  void heard(Wire state) => unawaited(_queue.run(() => _heard(state)));

  Future<void> _heard(Wire state) async {
    final scope = state["historyScope"] as String?;
    if (_closed || (scope == null && !_open)) return;
    if (state["historyRestored"] == true ||
        state["historyUnavailable"] == true) {
      _whole = scope;
    }
    final List<Wire> rows;
    try {
      await _ready();
      final Map<String, String> replies = backupReplies(_network.backup);
      rows = [
        // An answer from before all were asked for has the latest alone, and
        // older ones would then come after those. It has nothing they lack.
        if (_whole == scope)
          for (final row
              in (state["messages"] as List<Object?>? ?? const [])
                  .whereType<Wire>())
            if (replies[row["id"]] case final reply?
                when row["replyTo"] == null)
              {...row, "replyTo": reply}
            else
              row,
      ];
      await _chats.imessageNews(
        jsonEncode({
          "connected": state["connected"] == true,
          "historyScope": scope,
          "messages": rows,
          "typing": state["typing"],
          "readThrough": {
            for (final MapEntry(key: room, value: items) in _old.entries)
              if (items["readThrough"] case final int time)
                ?localRoomHash(room): time,
          },
        }),
      );
    } on Object catch (e) {
      _failed(e);
      // Once: what fails every time would have all of it sent every time.
      if (!_missed) await _network.repeat().catchError(_failed);
      _missed = true;
      return;
    }
    if (_missed) {
      // What it was told while it could take nothing in is still missing.
      _missed = false;
      await _network.repeat().catchError(_failed);
    }
    // Nothing the core lacks: what can't move now is tried again later.
    if (scope == null) return;
    await _move(scope, rows).catchError(_failed);
    // A poll has the latest messages alone. With those, the drafts of any
    // other chat would be left behind for good.
    if (state["historyRestored"] == true &&
        state["historyUnavailable"] != true) {
      await _moveDrafts(scope, rows).catchError(_failed);
    }
  }

  /// The settings still waiting to move, by room.
  Map<String, Map<String, Object>> get _old => {
    for (final (room, items) in _prefs.localRooms)
      if (items.keys.any((k) => _kept.contains(k) || k.startsWith("hidden.")))
        room: items,
  };

  /// The chats [rows] are in, each with the time of its last one.
  Map<Direct, int> _newest(List<Wire> rows) {
    final newest = <Direct, int>{};
    for (final row in rows) {
      final mine = row["mine"] == true;
      final Direct route = (
        sender: row[mine ? "sender" : "recipient"]! as String,
        peer: row[mine ? "recipient" : "sender"]! as String,
      );
      final time = row["time"]! as int;
      if (time >= (newest[route] ?? 0)) newest[route] = time;
    }
    return newest;
  }

  /// Gives the rooms of [rows] what the app kept for them before.
  Future<void> _move(String scope, List<Wire> rows) async {
    final Map<String, Map<String, Object>> old = _old;
    if (old.isEmpty) return;
    for (final MapEntry(key: route, value: time) in _newest(rows).entries) {
      final String room = localRoomId(route, scope);
      if (old[room] case final items?) {
        // One that can't move holds up no other.
        await _settings(room, items, time).catchError(_failed);
      }
    }
  }

  /// Moves the drafts of every chat, once. [rows] are all messages there are.
  Future<void> _moveDrafts(String scope, List<Wire> rows) async {
    if (_moved == scope || _prefs.local("imessageDrafts", null) == scope) {
      return;
    }
    // With the next start, if it fails.
    _moved = scope;
    final bool all = await moveAppleDrafts(
      scope: scope,
      routes: _newest(rows).keys,
      user: _session.userId(),
      drafts: _drafts,
      known: {for (final row in rows) row["id"]},
      open: (route) => _chat(route, scope),
      lost: (rows) => _chats.imessageNews(
        jsonEncode({
          "connected": _network.connected,
          "historyScope": scope,
          "messages": rows,
        }),
      ),
    );
    if (all) await _prefs.set("imessageDrafts", scope);
  }

  Future<void> _settings(
    String room,
    Map<String, Object> items,
    int newest,
  ) async {
    const hidden = "hidden.";
    final List<String> gone = [
      for (final key in items.keys)
        if (key.startsWith(hidden)) key.substring(hidden.length),
    ];
    if (items["muted"] == true) {
      await _session.setMuted(roomId: room, on: true);
    }
    if (items["lowPriority"] == true) {
      await _session.setLowPriority(roomId: room, on: true);
    }
    final through = items["archiveThrough"] as int?;
    if (items["archived"] == true && (through == null || newest <= through)) {
      await _session.setArchived(roomId: room, on: true);
    }
    if (items["markedUnread"] == true) {
      await _session.markUnread(roomId: room);
    }
    for (final String key in items.keys.toList()) {
      if (_kept.contains(key)) {
        await _prefs.set(key, null, scope: roomScope(room));
      }
    }
    // Last, as only this needs the homeserver.
    if (gone.isEmpty) return;
    await _chats.hideImessages(room, gone);
    for (final id in gone) {
      await _prefs.set("$hidden$id", null, scope: roomScope(room));
    }
  }

  RoomDrafts get _drafts =>
      RoomDrafts(_prefs.store, _session.userId(), _session);

  /// Which backup the core has, to not hand it all over with every start.
  static const _mark = "imessageArchives";

  void _archives() {
    final Backup? backup = _network.backup;
    if (!_network.historyRead || identical(backup, _archived)) return;
    _archived = backup;
    unawaited(_queue.run(() => _tellArchives(backup)).catchError(_failed));
  }

  Future<void> _tellArchives(Backup? backup) async {
    final List<BackupChat> chats = backup?.chats ?? const [];
    final String mark = chats.isEmpty
        ? ""
        : jsonEncode([
            for (final chat in chats)
              [archiveId(chat).substring(0, 8), chat.messages.length],
          ]);
    if (_closed || mark == (_prefs.local(_mark, null) ?? "")) return;
    await _ready();
    final ({bool connected, String? scope, List<BackupChat> chats}) told = (
      connected: _network.connected,
      scope: _network.historyScope,
      chats: chats,
    );
    final int size = chats.fold(0, (n, chat) => n + chat.messages.length);
    // Years of messages would hold up the screen.
    await _chats.imessageNews(
      size < 2000 ? _archiveNews(told) : await compute(_archiveNews, told),
    );
    var moved = true;
    final Map<String, Map<String, Object>> old = _old;
    for (final chat in chats) {
      final String room = archiveRoomId(chat);
      if (old[room] case final items? when chat.messages.isNotEmpty) {
        await _settings(room, items, 0).catchError((Object e) {
          moved = false;
          _failed(e);
        });
      }
    }
    // Told of again with the next start, which tries those again.
    if (moved) await _prefs.set(_mark, mark.isEmpty ? null : mark);
  }

  Future<String> _chat(Direct route, String scope) =>
      _chats.imessageChat(login: scope, me: route.sender, peer: route.peer);

  /// The room of a chat that may have nothing in it yet, or null when it
  /// can't be opened.
  Future<String?> begin(Direct route) async {
    final String? scope = _network.historyScope;
    final List<String> own = _network.handles;
    if (scope == null ||
        !_network.connected ||
        !own.contains(route.sender) ||
        address(route.peer) != route.peer ||
        own.any((h) => h.toLowerCase() == route.peer.toLowerCase())) {
      return null;
    }
    try {
      final String room = await _queue.run(() async {
        if (_network.signingOut || _network.historyScope != scope) {
          throw StateError("Signed out");
        }
        await _ready();
        return await _chat(route, scope);
      });
      // One opened before and left without a word goes again.
      for (final String other in _begun.toList()) {
        if (other != room) unawaited(release(other));
      }
      _begun.add(room);
      return room;
    } on Object catch (e) {
      _failed(e);
      return null;
    }
  }

  /// Lets go of a chat from [begin] that nothing was written in.
  Future<void> release(String room) async {
    _begun.remove(room);
    // Its page may close with the session, which is no reason to keep it.
    if (_closed) return;
    await _queue
        .run(() async {
          if (_drafts.read(room).text.isNotEmpty) return;
          // Files picked, or still being sent.
          final String user = _session.userId();
          if ((await MediaDrafts.load(user, room)).isNotEmpty) return;
          await _chats.dropUnusedImessageChat(room);
        })
        .catchError(_failed);
  }

  @override
  void cleared() => unawaited(
    _queue
        .run(() async {
          // The chats go, but one that comes back is still muted.
          for (final String hash
              in _prefs.mutedAppleRooms ?? const <String>[]) {
            await _prefs.set(
              "muted",
              true,
              scope: roomScope("!$hash:imessage.loom.localhost"),
            );
          }
          await _erase();
          _archived = null;
          _archives();
        })
        .catchError(_failed),
  );

  @override
  Future<void> erase() => _queue.run(_erase);

  Future<void> _erase() async {
    // First, since a failure halfway leaves it closed.
    _open = false;
    await _chats.eraseImessage();
    await _prefs.set(_mark, null);
  }

  @override
  Future<void> erased() async {
    await _drafts.eraseLocal();
    for (final (String room, _) in _prefs.localRooms.toList()) {
      await _prefs.clear(roomScope(room));
    }
    await _prefs.set("imessageDrafts", null);
  }
}

/// Imported chats as the core is told of them.
String _archiveNews(
  ({bool connected, String? scope, List<BackupChat> chats}) told,
) => jsonEncode({
  "connected": told.connected,
  "historyScope": told.scope,
  "archives": [
    for (final chat in told.chats)
      if (chat.messages.isNotEmpty)
        {
          "id": archiveId(chat),
          "title": chat.title,
          "messages": [
            for (final m in chat.messages)
              {
                "id": m.id,
                "sender": m.sender,
                "text": m.text.isEmpty && m.hasAttachments
                    ? "Attachment unavailable"
                    : m.text,
                "mine": m.mine,
                "time": m.time.millisecondsSinceEpoch,
                "replyTo": ?m.replyTo,
              },
          ],
        },
  ],
});
