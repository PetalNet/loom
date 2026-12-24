import "dart:convert";

import "package:fast_immutable_collections/fast_immutable_collections.dart";

import "../../session/domain/session.dart";
import "../domain/room_events.dart" show isRoomChange;

/// A timeline's newest 60 events, as the offline cache keeps them.
String timelineToCache(Iterable<Event> events) {
  final List<Event> all = events.toList();
  return jsonEncode([
    for (final e in all.skip(all.length > 60 ? all.length - 60 : 0))
      eventToJson(e),
  ]);
}

/// A cached timeline. A cache written while room changes were shown still
/// holds their lines; with [roomChanges] off they are left out here too,
/// or they would be drawn until the first live snapshot, and for good
/// offline (#241).
IList<Event> timelineFromCache(String raw, {required bool roomChanges}) => [
  for (final m in jsonDecode(raw) as List)
    if (eventFromJson(m as Map<String, Object?>) case final e
        when roomChanges || !isRoomChange(e.kind))
      e,
].lock;

Map<String, Object?> eventToJson(Event e) => {
  "id": e.id,
  // Item IDs hold for one timeline session; the event ID outlives it.
  "eid": e.eventId,
  "room": e.roomId,
  "body": e.body,
  "ts": e.time.millisecondsSinceEpoch,
  "w": e.written?.millisecondsSinceEpoch,
  "d": e.delivery.name,
  "rs": e.reactions,
  "s": e.sender,
  "sn": e.senderName,
  "sa": e.senderAvatar,
  "k": e.kind,
  "ed": e.edited,
  "me": e.mentionsMe,
  // Or a poll is its question in a text bubble until the chat is live, and
  // for good offline (#237).
  if (e.poll case final p?)
    "p": {
      "q": p.question,
      "a": [
        for (final a in p.answers)
          {
            "id": a.id,
            "t": a.text,
            // Kept results are never written down, whatever came with them.
            "v": p.revealed ? a.voters : const <String>[],
            "m": a.mine,
          },
      ],
      "max": p.maxSelections,
      "r": p.revealed,
      "e": p.ended,
    },
};

Event eventFromJson(Map<String, Object?> m) => Event(
  id: m["id"]! as String,
  roomId: m["room"]! as String,
  body: m["body"]! as String,
  time: DateTime.fromMillisecondsSinceEpoch(m["ts"]! as int),
  // A cache written by a newer build may carry a state this one lacks.
  delivery: Delivery.values.asNameMap()[m["d"]] ?? Delivery.received,
  written: switch (m["w"]) {
    final int ts => DateTime.fromMillisecondsSinceEpoch(ts),
    _ => null,
  },
  // Older caches stored counts under "r"; they reload without reactions.
  reactions: {
    for (final MapEntry(:key, :value)
        in (m["rs"] as Map<String, Object?>? ?? {}).entries)
      key: (value! as List<Object?>).cast<String>(),
  },
  eventId: m["eid"] as String?,
  sender: m["s"] as String?,
  senderName: m["sn"] as String?,
  senderAvatar: m["sa"] as String?,
  // Caches from before #233 lack these.
  kind: m["k"] as String? ?? "text",
  edited: m["ed"] as bool? ?? false,
  mentionsMe: m["me"] as bool? ?? false,
  poll: switch (m["p"]) {
    final Map<String, Object?> p => Poll(
      question: p["q"]! as String,
      answers: [
        for (final a in (p["a"]! as List<Object?>).cast<Map<String, Object?>>())
          PollAnswer(
            id: a["id"]! as String,
            text: a["t"]! as String,
            voters: (a["v"]! as List<Object?>).cast<String>(),
            mine: a["m"]! as bool,
          ),
      ],
      maxSelections: p["max"]! as int,
      revealed: p["r"]! as bool,
      ended: p["e"]! as bool,
    ),
    // A cache from before polls kept their answers has the question only.
    _ => null,
  },
);
