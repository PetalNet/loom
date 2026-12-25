import "dart:convert";

import "package:crypto/crypto.dart";

import "../../../components/preview_label.dart";
import "../../composer/data/location.dart" show GeoPoint, coords, parseGeo;
import "../../conversation/domain/room_events.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart" show localApple;
import "../data/backup.dart";
import "network.dart";

/// The URL, settings and selected chat only need a stable opaque ID. Include
/// the connection, so an old screen cannot act on a replacement login.
String localRoomId(Direct route, String? scope) =>
    "$localApple:${sha256.convert(utf8.encode(jsonEncode([scope, route.sender, route.peer])))}";

bool isLocalRoom(String id) => id.startsWith("$localApple:");

/// A single index per live connection. Never retain old accounts or return
/// stale routes after sign-out, history deletion or recipient cancellation.
final _indexes = Expando<_DirectIndex>();

class _DirectIndex {
  new(this.scope);
  final String? scope;
  final byDirect = <Direct, String>{};
  final byId = <String, Direct>{};

  String id(Direct route) => byDirect.putIfAbsent(route, () {
    final String id = localRoomId(route, scope);
    byId[id] = route;
    return id;
  });

  void prune(OpenBubblesNetwork network) {
    byDirect.removeWhere((route, id) {
      if (network.chats.containsKey(route)) return false;
      byId.remove(id);
      return true;
    });
  }
}

_DirectIndex _index(OpenBubblesNetwork network) {
  final _DirectIndex? current = _indexes[network];
  if (current != null && current.scope == network.historyScope) return current;
  return _indexes[network] = _DirectIndex(network.historyScope);
}

Map<Direct, String> indexedRoomIds(OpenBubblesNetwork network) {
  final _DirectIndex index = _index(network)..prune(network);
  network.chats.keys.forEach(index.id);
  return index.byDirect;
}

Direct? localDirect(String roomId, OpenBubblesNetwork network) {
  if (!isLocalRoom(roomId) || roomId.startsWith("$localApple:archive:")) {
    return null;
  }
  final _DirectIndex index = _index(network);
  final Direct? route = index.byId[roomId];
  if (route != null && network.chats.containsKey(route)) return route;
  indexedRoomIds(network);
  return index.byId[roomId];
}

MediaInfo? _media(Wire? row) {
  if (row == null || row["unsent"] == true) return null;
  final Object? info = row["media"];
  if (info is! Wire ||
      info["source"] is! String ||
      !(info["source"]! as String).startsWith("loom-imessage:")) {
    return null;
  }
  final mime = info["mimetype"] as String?;
  return MediaInfo(
    source: info["source"]! as String,
    filename: info["filename"] as String? ?? "Attachment",
    // The sender's voice flag outranks a missing or generic type.
    mimetype: info["voice"] == true && mime?.startsWith("audio/") != true
        ? "audio/mp4"
        : mime,
    caption: info["caption"] as String?,
    size: info["size"] is int ? BigInt.from(info["size"]! as int) : null,
  );
}

String localBody(Wire row) {
  if (row["unsent"] == true) return "Message unsent";
  final String text = row["text"] as String? ?? "";
  final MediaInfo? media = _media(row);
  // The worker writes this where a message held an attachment. Older saved
  // rows kept only the placeholder, so there is nothing left to open.
  if (text == "[Attachment]" && media == null) return "Attachment unavailable";
  if (media != null && (text.isEmpty || text.contains("[Attachment]"))) {
    return mediaPreview(media).text;
  }
  return text.isEmpty ? "Attachment" : text;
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

List<Event> localEvents(
  String me,
  String roomId,
  Direct d,
  Map<String, Wire> messages, {
  bool Function(String)? hidden,
  Map<String, String> replies = const {},
}) {
  Event project(String guid, Wire row) {
    final mine = row["mine"] == true;
    final removed = row["unsent"] == true;
    final MediaInfo? media = _media(row);
    final reactions = <String, List<String>>{};
    final own = <String, String>{};
    if (row["reactions"] case final Wire actors when !removed) {
      for (final MapEntry<String, Object?> entry in actors.entries) {
        final String? emoji = tapbacks[entry.value];
        if (emoji == null) continue;
        final self = entry.key == d.sender;
        if (self) own[emoji] = "sent";
        (reactions[emoji] ??= []).add(self ? me : entry.key);
      }
    }
    final String? reply = removed
        ? null
        : row["replyTo"] as String? ?? replies[guid];
    final Wire? parent = reply != null && hidden?.call(reply) == true
        ? null
        : messages[reply];
    final bool read = mine && row["receipt"] == "read";
    final uncertain = row["status"] == "uncertain";
    return Event(
      id: guid,
      roomId: roomId,
      eventId: guid,
      time: DateTime.fromMillisecondsSinceEpoch(row["time"]! as int),
      body: localBody(row),
      edited: !removed && row["edited"] == true,
      sender: mine ? me : d.peer,
      senderName: mine ? null : appleHandleLabel(d.peer),
      reactions: reactions,
      myReactions: own,
      geo: removed ? null : _sharedPoint(row["text"] as String?),
      kind: removed
          ? "redacted"
          : media == null
          ? "text"
          : switch (media.mimetype?.split("/").first) {
              "image" => "image",
              "audio" => "audio",
              "video" => "video",
              _ => "file",
            },
      media: media,
      readers: [if (read) ReadReceipt(userId: d.peer)],
      delivery: !mine
          ? Delivery.received
          : read
          ? Delivery.read
          : row["receipt"] == "delivered"
          ? Delivery.delivered
          : row["status"] == "sending"
          ? Delivery.queued
          : uncertain
          ? Delivery.failed
          : Delivery.sent,
      rejected: uncertain
          ? "Delivery unconfirmed. Check before sending again."
          : row["actionError"] != null
          ? "Change unconfirmed"
          : null,
      reply: reply == null
          ? null
          : ReplyQuote(
              eventId: reply,
              sender: parent == null
                  ? null
                  : parent["mine"] == true
                  ? me
                  : d.peer,
              senderName: parent == null || parent["mine"] == true
                  ? null
                  : appleHandleLabel(d.peer),
              body: parent == null ? null : localBody(parent),
              media: _media(parent),
            ),
    );
  }

  return byTime([
    [
      for (final entry in messages.entries)
        if (hidden?.call(entry.key) != true) project(entry.key, entry.value),
    ],
  ]);
}

// A plain-text transport can carry Loom's location fallback. Only render a
// pin for the exact two-line format we send, never arbitrary prose.
String? _sharedPoint(String? text) {
  if (text == null || !text.startsWith("Location: ")) return null;
  final List<String> parts = text.split("\n");
  if (parts.length != 2) return null;
  final GeoPoint? point = parseGeo(parts.last);
  return point != null && parts.first == "Location: ${coords(point)}"
      ? parts.last
      : null;
}
