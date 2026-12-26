import "dart:convert";
import "dart:typed_data";

import "package:crypto/crypto.dart";
import "package:flutter/foundation.dart" show listEquals;
import "package:shared_preferences/shared_preferences.dart";

import "../data/backup.dart";

/// A chat between one of the login's own addresses and another.
typedef Direct = ({String sender, String peer});

/// The server name of every room the core makes for iMessage on this device
/// (`docs/local-networks.md`). No homeserver can have it.
const _server = ":imessage.loom.localhost";

/// Whether a room is of a network on this device, which the core lets no
/// server bring in.
bool isLocalRoom(String id) => id.endsWith(".loom.localhost");

String _room(Object key) =>
    "!${sha256.convert(utf8.encode(jsonEncode(key)))}$_server";

/// The room of [route] under the login [scope]. The core and Android's own
/// notifications name it by the same hash.
String localRoomId(Direct route, String scope) =>
    _room([scope, route.sender, route.peer]);

/// The hash in the ID of an iMessage room.
String? localRoomHash(String id) =>
    RegExp("^!([a-f0-9]{64})$_server\$").firstMatch(id)?.group(1);

/// What the core knows an imported chat by.
String archiveId(BackupChat chat) => _archive(utf8.encode(chat.id));
String _archive(List<int> id) => "${sha256.convert(id)}";
String archiveRoomId(BackupChat chat) => _archiveRoom(archiveId(chat));
String _archiveRoom(String id) => _room(["archive", id]);

/// The core's event for the network's message [id] in [room], unless it was
/// sent from there.
String localEventId(String room, String id) {
  final bytes = BytesBuilder();
  for (final Uint8List part in [room, "message", id].map(utf8.encode)) {
    bytes
      ..add(Uint8List(8)..buffer.asByteData().setUint32(4, part.length))
      ..add(part);
  }
  final List<int> hash = sha256.convert(bytes.takeBytes()).bytes;
  return "\$${base64Url.encode(hash).replaceAll("=", "")}";
}

final _old = RegExp("local:imessage:(archive:)?([a-f0-9]{64})");

/// [text] with the room IDs from before iMessage chats were Matrix rooms
/// (`local:imessage:…`) replaced by those of the same chats now.
String movedRooms(String text) => text.replaceAllMapped(
  _old,
  (m) => m[1] == null ? "!${m[2]}$_server" : _archiveRoom(m[2]!),
);

/// Has the settings, pins, contacts and drafts saved for iMessage chats before
/// they were Matrix rooms stand for the same chats now. To be done before
/// anything reads [prefs].
Future<void> moveRoomSettings(SharedPreferences prefs) async {
  for (final String key in prefs.getKeys().toList()) {
    final Object? value = prefs.get(key);
    final String to = movedRooms(key);
    if (value is List<Object?>) {
      final List<String> all = value.cast<String>().toList();
      final List<String> now = all.map(movedRooms).toList();
      if (!listEquals(now, all)) await prefs.setStringList(key, now);
      continue;
    }
    final String? text = value is String ? movedRooms(value) : null;
    if (to == key && text == value || text == null) continue;
    await prefs.setString(to, text);
    if (to != key) await prefs.remove(key);
  }
}

final _backupReplies = Expando<Map<String, String>>();

/// The message each reply in [backup] answers. Loom once saved incoming
/// replies without it, so a backup is where those can still find it.
Map<String, String> backupReplies(Backup? backup) => backup == null
    ? const {}
    : _backupReplies[backup] ??= {
        for (final chat in backup.chats)
          for (final m in chat.messages)
            if (m.replyTo case final reply?)
              m.id.toLowerCase(): reply.toLowerCase(),
      };
