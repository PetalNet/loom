import "dart:async";
import "dart:convert";

import "package:shared_preferences/shared_preferences.dart";

import "../../../shared/storage.dart";
import "../../conversation/data/event_cache.dart";
import "../../session/domain/session.dart";
import "../data/sign_outs.dart"
    if (dart.library.js_interop) "../data/sign_outs_web.dart";

/// This login's draft keys in device settings.
bool isAccountDraft(String key, String user) =>
    key.startsWith("draft.[${jsonEncode(user)},");

typedef _Entry = ({
  String text,
  Event? reply,
  int ts,
  // The account holds exactly this draft.
  bool synced,
  // The account may hold a draft for this room, so clearing it here has to
  // reach the account too.
  bool remote,
});

/// Unsent text and reply targets, one per room. Device settings hold the
/// working copy so typing never waits on the network; [push] and [pull] keep
/// it in step with the copy that travels with the Matrix account (#413), so a
/// draft opens on the account's other devices and survives signing out. The
/// newer of the two copies wins, except that text typed here which never
/// reached the account is never dropped for it.
class RoomDrafts {
  const new(this.prefs, this.user, [this.login, this.thread]);
  final SharedPreferences? prefs;
  final String user;

  /// Whose drafts these are, so that nothing is saved for it once it [ended].
  final LoomSession? login;

  /// Set for the drafts of the threads under this message (#236). They stay on
  /// this device: the account holds one draft per room, the chat's.
  final String? thread;

  static final _ended = Expando<bool>();

  /// What this browser calls a login that began here, and the last sign-out
  /// it had of that one, in any tab.
  static final _began = Expando<({String? name, String? signOut})>();

  /// Notes that [login] begins, for a sign-out in another tab to end it.
  static void begin(LoomSession login) {
    if (_began[login] != null) return;
    final String? name = signOuts.login();
    _began[login] = (name: name, signOut: signOuts.last(name));
  }

  /// Signing out erases this [login]'s drafts from here on. A chat that closes
  /// or a send that fails after it writes none of them back, in this tab or
  /// another. A sign-in starts another login, whose drafts are kept.
  static void end(LoomSession login) {
    _ended[login] = true;
    forgetPrefs((key) => isAccountDraft(key, login.userId()));
    begin(login);
    signOuts.note(_began[login]!.name);
  }

  /// Looked up each time: a tab in the background hears of nothing before it
  /// saves on its way out.
  bool get ended {
    final LoomSession? login = this.login;
    if (login == null) return false;
    if (_ended[login] ?? false) return true;
    begin(login);
    final (:String? name, :String? signOut) = _began[login]!;
    if (signOut == signOuts.last(name)) return false;
    forgetPrefs((key) => isAccountDraft(key, login.userId()));
    return _ended[login] = true;
  }

  String _key(String room) => "draft.${jsonEncode([user, room, ?thread])}";

  static final _pushing = <String, Future<void>>{};

  _Entry? _entry(String room) {
    final String? raw = prefs?.getString(_key(room));
    return raw == null
        ? null
        : _decode(jsonDecode(raw) as Map<String, Object?>);
  }

  static _Entry _decode(Map<String, Object?> m) {
    final reply = m["reply"] as Map<String, Object?>?;
    return (
      text: m["text"]! as String,
      // A reply saved without its event ID (an older build, or a local
      // echo not yet sent) can't reach its original after a reload; keep
      // the text and send it as a plain message instead.
      reply: reply == null || reply["eid"] == null
          ? null
          : eventFromJson(reply),
      // Drafts saved before they synced carry neither a time nor a flag.
      ts: m["ts"] as int? ?? 0,
      synced: m["synced"] as bool? ?? false,
      remote: m["remote"] as bool? ?? false,
    );
  }

  static Map<String, Object?> _encode(_Entry e) => {
    "text": e.text,
    "reply": e.reply == null ? null : eventToJson(e.reply!),
    "ts": e.ts,
  };

  void _store(String room, _Entry e) {
    if (ended) return;
    _save(
      _key(room),
      jsonEncode({..._encode(e), "synced": e.synced, "remote": e.remote}),
    );
  }

  void _save(String key, String? data) {
    if (prefs case final prefs?) {
      unawaited(savePref(prefs, key, data));
    }
  }

  void _remove(String room) {
    // By now they may be those of the same person's next login.
    if (ended) return;
    final String key = _key(room);
    if (prefs?.containsKey(key) ?? false) _save(key, null);
  }

  static bool _empty(_Entry e) => e.text.isEmpty && e.reply == null;

  ({String text, Event? reply}) read(String room) {
    final _Entry? e = _entry(room);
    return (text: e?.text ?? "", reply: e?.reply);
  }

  void write(String room, String text, Event? reply) {
    final _Entry? old = _entry(room);
    final bool remote = old?.remote ?? false;
    if (text.isEmpty && reply == null && !remote) return _remove(room);
    if (old != null &&
        old.text == text &&
        old.reply?.eventId == reply?.eventId) {
      return;
    }
    final int now = DateTime.now().millisecondsSinceEpoch;
    _store(room, (
      text: text,
      reply: reply,
      // Strictly later than the copy it replaces, whatever the clock says.
      ts: old == null || now > old.ts ? now : old.ts + 1,
      synced: false,
      remote: remote,
    ));
  }

  /// Sends this room's draft to the account if it has changed since the last
  /// time. Throws where the account can't take it (offline, or a device that
  /// hasn't been verified); the draft then stays here and is retried.
  Future<void> push(LoomSession session, String room) async {
    if (thread != null) return;
    final String key = _key(room);
    // One upload per room at a time; it picks up whatever is newest.
    final Future<void> running = _pushing[key] ??= _push(session, room);
    try {
      await running;
    } finally {
      if (identical(_pushing[key], running)) unawaited(_pushing.remove(key));
    }
  }

  Future<void> _push(LoomSession session, String room) async {
    while (true) {
      final _Entry? e = _entry(room);
      if (e == null || e.synced) return;
      // From here the account may hold it, even if the reply is lost.
      if (!e.remote) {
        _store(room, (
          text: e.text,
          reply: e.reply,
          ts: e.ts,
          synced: false,
          remote: true,
        ));
      }
      await session.writeDraft(roomId: room, data: jsonEncode(_encode(e)));
      final _Entry? now = _entry(room);
      if (now == null) return;
      if (now.ts != e.ts) continue;
      if (_empty(e)) return _remove(room);
      return _store(room, (
        text: e.text,
        reply: e.reply,
        ts: e.ts,
        synced: true,
        remote: true,
      ));
    }
  }

  /// The room's draft after taking the account's copy where that is newer:
  /// typed on another device, or cleared there by sending it. Waits on the
  /// session, so nothing that shows the draft should wait on this; [read]
  /// answers at once.
  Future<({String text, Event? reply})> pull(
    LoomSession session,
    String room,
  ) async {
    _Entry? theirs;
    try {
      final String? raw = await session.readDraft(roomId: room);
      if (raw != null) {
        theirs = _decode(jsonDecode(raw) as Map<String, Object?>);
      }
    } on Object {
      // Not readable on this device: keep working from the copy here.
    }
    final _Entry? mine = _entry(room);
    if (theirs == null || theirs.ts <= (mine?.ts ?? -1)) return read(room);
    if (mine != null && !mine.synced && !_empty(mine)) {
      // What was typed here never reached the account, so the account's
      // copy was written without knowing about it and can't stand in for
      // it. Keep this text, add theirs after it if it says something else,
      // and date the result after both so it goes out as the newest.
      final String text = _empty(theirs) || mine.text.contains(theirs.text)
          ? mine.text
          : mine.text.isEmpty
          ? theirs.text
          : "${mine.text}\n${theirs.text}";
      final Event? reply = mine.reply ?? theirs.reply;
      _store(room, (
        text: text,
        reply: reply,
        ts: theirs.ts + 1,
        synced: false,
        remote: true,
      ));
      return (text: text, reply: reply);
    }
    if (_empty(theirs)) {
      _remove(room);
    } else {
      _store(room, (
        text: theirs.text,
        reply: theirs.reply,
        ts: theirs.ts,
        synced: true,
        remote: true,
      ));
    }
    return (text: theirs.text, reply: theirs.reply);
  }

  /// Sends every draft the account doesn't have yet, then counts the ones
  /// that still exist only on this device.
  Future<int> flush(LoomSession session) async {
    final List<String> rooms = [
      for (final key in prefs?.getKeys() ?? const <String>{})
        if (isAccountDraft(key, user))
          // A thread's has its root after the room.
          if (jsonDecode(key.substring("draft.".length)) case [
            _,
            final String room,
          ])
            room,
    ];
    for (final room in rooms) {
      try {
        await push(session, room);
      } on Object {
        // Counted below.
      }
    }
    return unsynced;
  }

  /// How many drafts exist only on this device.
  int get unsynced {
    var n = 0;
    for (final String key in prefs?.getKeys() ?? const <String>{}) {
      if (!isAccountDraft(key, user)) continue;
      final _Entry e = _decode(
        jsonDecode(prefs!.getString(key)!) as Map<String, Object?>,
      );
      if (!e.synced && !_empty(e)) n++;
    }
    return n;
  }
}
