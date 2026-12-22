import "dart:async";
import "dart:convert";

import "package:shared_preferences/shared_preferences.dart";

import "../../conversation/data/event_cache.dart";
import "../../session/domain/session.dart";

/// The bridge doesn't expose the SDK draft store yet. Use the same device
/// settings as the timeline cache; reply context is scoped to the send route.
class RoomDrafts {
  const new(this.prefs, this.user);
  final SharedPreferences? prefs;
  final String user;
  String _key(String room) => "draft.${jsonEncode([user, room])}";

  ({String text, Event? reply}) read(String room) {
    final raw = prefs?.getString(_key(room));
    if (raw != null) {
      final m = jsonDecode(raw) as Map<String, Object?>;
      final reply = m["reply"] as Map<String, Object?>?;
      return (
        text: m["text"]! as String,
        // A reply saved without its event ID (an older build, or a local
        // echo not yet sent) can't reach its original after a reload; keep
        // the text and send it as a plain message instead.
        reply: reply == null || reply["eid"] == null
            ? null
            : eventFromJson(reply),
      );
    }
    return (text: "", reply: null);
  }

  void write(String room, String text, Event? reply) {
    final key = _key(room);
    if (text.isEmpty && reply == null) {
      if (prefs?.containsKey(key) ?? false) unawaited(prefs?.remove(key));
    } else {
      unawaited(
        prefs?.setString(
          key,
          jsonEncode({
            "text": text,
            "reply": reply == null ? null : eventToJson(reply),
          }),
        ),
      );
    }
  }
}
