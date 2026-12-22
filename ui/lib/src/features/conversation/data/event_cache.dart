import "../../session/domain/session.dart";

Map<String, Object?> eventToJson(Event e) => {
  "id": e.id,
  // Item IDs hold for one timeline session; the event ID outlives it.
  "eid": e.eventId,
  "room": e.roomId,
  "body": e.body,
  "ts": e.time.millisecondsSinceEpoch,
  "d": e.delivery.name,
  "rs": e.reactions,
  "s": e.sender,
  "sn": e.senderName,
  "sa": e.senderAvatar,
  "k": e.kind,
  "ed": e.edited,
};

Event eventFromJson(Map<String, Object?> m) => (
  id: m["id"]! as String,
  roomId: m["room"]! as String,
  body: m["body"]! as String,
  time: DateTime.fromMillisecondsSinceEpoch(m["ts"]! as int),
  // A cache written by a newer build may carry a state this one lacks.
  delivery: Delivery.values.asNameMap()[m["d"]] ?? Delivery.received,
  uploadPercent: null,
  readAt: null,
  // Older caches stored counts under "r"; they reload without reactions.
  reactions: {
    for (final MapEntry(:key, :value)
        in (m["rs"] as Map<String, Object?>? ?? {}).entries)
      key: (value! as List<Object?>).cast<String>(),
  },
  media: null,
  reply: null,
  readers: const <ReadReceipt>[],
  rejected: null,
  myReactions: const <String, String>{},
  tapbacks: const <String, Tapback>{},
  eventId: m["eid"] as String?,
  geo: null,
  html: null,
  sender: m["s"] as String?,
  senderName: m["sn"] as String?,
  senderAvatar: m["sa"] as String?,
  // Caches from before #233 lack these.
  kind: m["k"] as String? ?? "text",
  edited: m["ed"] as bool? ?? false,
);
