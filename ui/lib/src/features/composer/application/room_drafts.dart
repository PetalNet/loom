import "dart:async";
import "dart:convert";
import "dart:math" show max;

import "package:shared_preferences/shared_preferences.dart";

import "../../../shared/storage.dart";
import "../../conversation/data/event_cache.dart";
import "../../session/domain/session.dart";
import "../data/sign_outs.dart"
    if (dart.library.js_interop) "../data/sign_outs_web.dart";

/// This login's draft keys in device settings.
bool isAccountDraft(String key, String user) =>
    _isDraft(key, user) || key.startsWith("drafted.[${jsonEncode(user)},");

bool _isDraft(String key, String user) =>
    key.startsWith("draft.[${jsonEncode(user)},");

typedef _Draft = ({String text, Event? reply});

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

  /// When the draft last cleared here was cleared. The account's copy from
  /// before that can still be on its way back to this device by sync, and
  /// must not return what was sent.
  String _clearedKey(String room) => "drafted.${jsonEncode([user, room])}";

  static final _pushing = <String, Future<void>>{};

  /// The message bars open on each draft, the last opened last. One takes a
  /// newer draft and shows it, or is false where it keeps what was typed.
  static final _bars = <String, List<bool Function(_Draft)>>{};

  /// What an open bar keeps showing after a newer draft came for its room: the
  /// words it last saved, and the draft it doesn't show.
  static final _behind = <String, ({_Draft shows, _Draft newer})>{};

  /// A bar opens on [room]. Until it is [closed], [show] is called with every
  /// newer draft from the account.
  void opened(String room, bool Function(({String text, Event? reply})) show) =>
      (_bars[_key(room)] ??= []).add(show);

  void closed(String room, bool Function(({String text, Event? reply})) show) {
    final List<bool Function(_Draft)>? bars = _bars[_key(room)]?..remove(show);
    if (bars?.isEmpty ?? false) _bars.remove(_key(room));
    if (!_bars.containsKey(_key(room))) _behind.remove(_key(room));
  }

  /// Offers the bar on [room] the newer draft it kept its own words over, as
  /// opening the chat again would.
  void offer(String room) {
    if (_behind[_key(room)] == null) return;
    final _Entry? e = _entry(room);
    if (_bars[_key(room)]?.lastOrNull?.call((
          text: e?.text ?? "",
          reply: e?.reply,
        )) ??
        false) {
      _behind.remove(_key(room));
    }
  }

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

  /// Removes a draft whose clearing at [ts] the account has.
  void _clear(String room, int ts) {
    if (ended) return;
    if (ts > _cleared(room)) _save(_clearedKey(room), "$ts");
    _remove(room);
  }

  int _cleared(String room) =>
      int.tryParse(prefs?.getString(_clearedKey(room)) ?? "") ?? -1;

  static bool _empty(_Entry e) => e.text.isEmpty && e.reply == null;

  static bool _same(_Draft a, _Draft b) =>
      a.text == b.text && a.reply?.eventId == b.reply?.eventId;

  /// Whether [whole] has [part] in it: it goes on from it, or holds it on
  /// lines of its own.
  static bool _holds(String whole, String part) =>
      whole.startsWith(part) || "\n$whole\n".contains("\n$part\n");

  /// Both texts, [mine] first, but for one that is in the other.
  static String _both(String mine, String theirs) => _holds(mine, theirs)
      ? mine
      : _holds(theirs, mine)
      ? theirs
      : "$mine\n$theirs";

  /// The room's draft, for a bar about to show it.
  ({String text, Event? reply}) read(String room) {
    _behind.remove(_key(room));
    final _Entry? e = _entry(room);
    return (text: e?.text ?? "", reply: e?.reply);
  }

  /// Saves what a bar holds.
  void write(String room, String text, Event? reply) {
    if (_behind[_key(room)] case (:final shows, :final newer)?) {
      final _Draft now = (text: text, reply: reply);
      // Nothing was typed since, so the newer draft stands.
      if (_same(shows, now)) return;
      // Whoever typed on never saw the newer draft, so it is kept with this.
      _behind[_key(room)] = (shows: now, newer: newer);
      _write(room, _both(text, newer.text), reply ?? newer.reply);
    } else {
      _write(room, text, reply);
    }
  }

  void _write(String room, String text, Event? reply) {
    final _Entry? old = _entry(room);
    final bool remote = old?.remote ?? false;
    if (text.isEmpty && reply == null && !remote) return _remove(room);
    if (old != null &&
        old.text == text &&
        old.reply?.eventId == reply?.eventId) {
      return;
    }
    _store(room, (
      text: text,
      reply: reply,
      // Strictly later than the copy it replaces, whatever the clock says.
      ts: max(
        DateTime.now().millisecondsSinceEpoch,
        max(old?.ts ?? 0, _cleared(room)) + 1,
      ),
      synced: false,
      remote: remote,
    ));
  }

  /// Sends this room's draft to the account if it has changed since the last
  /// time. Throws where the account can't take it (offline, or a device that
  /// hasn't been verified); the draft then stays here and is retried.
  Future<void> push(LoomSession session, String room) async {
    if (thread != null || ended) return;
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
      // Account data has no way to replace only what was read, so look just
      // before: another device's newer draft is taken in, not written over.
      final _Entry? theirs = _parse(await session.fetchDraft(roomId: room));
      if (ended) return;
      if (theirs != null && _supersedes(room, theirs)) {
        _take(room, theirs);
        continue;
      }
      if (_entry(room)?.ts != e.ts) continue;
      await session.writeDraft(roomId: room, data: jsonEncode(_encode(e)));
      final _Entry? now = _entry(room);
      if (now == null) return;
      if (now.ts != e.ts) continue;
      if (_empty(e)) return _clear(room, e.ts);
      return _store(room, (
        text: e.text,
        reply: e.reply,
        ts: e.ts,
        synced: true,
        remote: true,
      ));
    }
  }

  /// The last moment Dart and JavaScript can tell.
  static const _lastTime = 8640000000000000;

  /// The account's copy, or null for none or one that makes no sense.
  static _Entry? _parse(String? raw) {
    if (raw == null) return null;
    try {
      final _Entry e = _decode(jsonDecode(raw) as Map<String, Object?>);
      // There has to be room for a later one.
      return e.ts < 0 || e.ts > _lastTime ? null : e;
    } on Object {
      return null;
    }
  }

  /// Whether the account's copy replaces what is here. Of two written at the
  /// same time the account's counts, as every device ends up with that one.
  bool _supersedes(String room, _Entry theirs) {
    if (_entry(room) case final mine?) {
      return theirs.ts > mine.ts ||
          (theirs.ts == mine.ts &&
              !_same(
                (text: theirs.text, reply: theirs.reply),
                (text: mine.text, reply: mine.reply),
              ));
    }
    final int cleared = _cleared(room);
    return theirs.ts > cleared || (theirs.ts == cleared && !_empty(theirs));
  }

  /// Puts the account's copy here, and in the bar open on it unless something
  /// was typed there.
  void _take(String room, _Entry theirs) {
    if (ended) return;
    final _Entry? mine = _entry(room);
    final _Draft had = (text: mine?.text ?? "", reply: mine?.reply);
    _Draft next = (text: theirs.text, reply: theirs.reply);
    if (mine != null && !mine.synced && !_empty(mine)) {
      // What was typed here never reached the account, so the account's
      // copy was written without knowing about it and can't stand in for
      // it. Keep this text, add theirs after it if it says something else,
      // and date the result after both so it goes out as the newest.
      next = (
        text: _both(mine.text, theirs.text),
        reply: mine.reply ?? theirs.reply,
      );
      _store(room, (
        text: next.text,
        reply: next.reply,
        ts: theirs.ts + 1,
        synced: false,
        remote: true,
      ));
    } else if (_empty(theirs)) {
      _clear(room, theirs.ts);
    } else {
      _store(room, (
        text: theirs.text,
        reply: theirs.reply,
        ts: theirs.ts,
        synced: true,
        remote: true,
      ));
    }
    final String key = _key(room);
    final bool Function(_Draft)? show = _bars[key]?.lastOrNull;
    if (show == null || _same(had, next)) return;
    if (show(next)) {
      _behind.remove(key);
      return;
    }
    final ({_Draft newer, _Draft shows})? was = _behind[key];
    // One kept earlier is in what is here, which only an unsent draft keeps.
    final _Draft? kept = mine?.synced ?? true ? null : was?.newer;
    _behind[key] = (
      shows: was?.shows ?? had,
      newer: (
        text: _both(kept?.text ?? "", theirs.text),
        reply: kept?.reply ?? theirs.reply,
      ),
    );
  }

  /// Takes the account's copy where that is newer, typed on another device or
  /// cleared there by sending it, and returns the room's draft. Waits on the
  /// session, so nothing that shows the draft should wait on this; [read]
  /// answers at once.
  Future<({String text, Event? reply})> pull(
    LoomSession session,
    String room,
  ) async {
    if (thread == null) {
      _Entry? theirs;
      try {
        theirs = _parse(await session.readDraft(roomId: room));
      } on Object {
        // Not readable on this device: keep working from the copy here.
      }
      if (theirs != null && _supersedes(room, theirs)) _take(room, theirs);
    }
    final _Entry? e = _entry(room);
    return (text: e?.text ?? "", reply: e?.reply);
  }

  /// Goes over [room], or every room with a draft: a bar open there gets what
  /// is new, and what hasn't reached the account is sent.
  Future<void> sync(LoomSession session, [String? room]) async {
    for (final String key in _bars.keys.toList()) {
      if (!_isDraft(key, user)) continue;
      // The drafts of threads aren't the account's.
      if (jsonDecode(key.substring("draft.".length)) case [_, final String open]
          when room == null || room == open) {
        await pull(session, open);
      }
    }
    if (room == null) {
      await flush(session);
    } else {
      try {
        await push(session, room);
      } on Object {
        // It stays here for the next time.
      }
    }
  }

  /// Sends every draft the account doesn't have yet, then counts the ones
  /// that still exist only on this device.
  Future<int> flush(LoomSession session) async {
    final List<String> rooms = [
      for (final key in prefs?.getKeys() ?? const <String>{})
        if (_isDraft(key, user))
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
      if (!_isDraft(key, user)) continue;
      final _Entry e = _decode(
        jsonDecode(prefs!.getString(key)!) as Map<String, Object?>,
      );
      if (!e.synced && !_empty(e)) n++;
    }
    return n;
  }
}
