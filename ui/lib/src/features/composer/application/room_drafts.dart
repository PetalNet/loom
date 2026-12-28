import "dart:async";
import "dart:convert";
import "dart:math" show max;

import "package:clock/clock.dart";
import "package:flutter/foundation.dart";
import "package:shared_preferences/shared_preferences.dart";

import "../../../shared/storage.dart";
import "../../conversation/data/event_cache.dart";
import "../../media/data/media_drafts.dart";
import "../../openbubbles/application/contacts.dart";
import "../../session/domain/session.dart";
import "../data/sign_outs.dart"
    if (dart.library.js_interop) "../data/sign_outs_web.dart";

/// This login's draft keys in device settings.
bool isAccountDraft(String key, String user) =>
    _isDraft(key, user) || key.startsWith("drafted.[${jsonEncode(user)},");

bool _isDraft(String key, String user) =>
    key.startsWith("draft.[${jsonEncode(user)},");

typedef _Draft = ({String text, Event? reply});

/// A draft the account had, by its time.
typedef _Known = ({int ts, String text, String? reply});

typedef _Entry = ({
  String text,
  Event? reply,
  int ts,
  // The account holds exactly this draft.
  bool synced,
  // The account may hold a draft for this room, so clearing it here has to
  // reach the account too.
  bool remote,
  // The time of the account's draft this one was written over, 0 for none;
  // null where a build that didn't note it wrote this. Later ones, whatever
  // their time, are of a device that didn't know this text.
  int? replaces,
  // The time of the draft this device last gave the account.
  int? sent,
  // The time of what a build before 2027 wrote that was last taken over in
  // this one, or before it; null for none. docs/drafts.md has this one and the next.
  int? old,
  // The times of the account's drafts this one was joined with and still ends
  // with, each on lines of its own.
  List<int> joined,
  // The account's draft this one was written over, and those that one ends
  // with. Once this is sent they are too, and what comes back joined with one
  // of them is to lose it.
  List<_Known> known,
});

/// A message to reply to of which only the ID is known, as a draft from
/// another device has it.
Event replyById(String room, String id) => Event(
  id: id,
  eventId: id,
  roomId: room,
  body: "…",
  time: .fromMillisecondsSinceEpoch(0),
  delivery: .received,
);

/// Whether [reply] is only an ID, by [replyById].
bool isReplyById(Event reply) =>
    reply.sender == null && reply.id == reply.eventId;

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
    // Whoever's they are: the files are erased with the login.
    _local.clear();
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

  /// The drafts of the chats that are on this device alone, as they would be
  /// in [prefs]. Those are in the clear, and these chats are not, so they are
  /// in the encrypted store of the files instead, all of them together.
  static final _local = <String, String>{};
  static const _owner = "loom:text";
  static const _place = "!drafts:imessage.loom.localhost";
  static bool _loaded = false;
  static Future<void>? _saving;

  /// Reads the drafts of [_local]. To be done before a chat can be opened.
  static Future<void> loadLocal() async {
    try {
      await MediaDrafts.together(_load);
    } on Object {
      // Tried again before anything is saved over them.
    }
  }

  static Future<void> _load(DraftAccess saved) async {
    if (_loaded) return;
    final List<DraftItem> items = await saved.readable(_owner, _place);
    if (items case [final item, ...]) {
      final all = jsonDecode(item.caption) as Map<String, Object?>;
      // What was typed since is newer.
      for (final MapEntry(:key, :value) in all.entries) {
        _local.putIfAbsent(key, () => value! as String);
      }
    }
    _loaded = true;
  }

  /// Writes the drafts of [_local] with the [saved] store in hand.
  Future<void> saveLocal(DraftAccess saved) => _saveAll(saved);
  static Future<void> _saveAll(DraftAccess saved) async {
    await _load(saved);
    await saved.save(_owner, _place, [
      if (_local.isNotEmpty)
        (
          id: null,
          name: "",
          mime: "application/json",
          bytes: Uint8List(0),
          caption: jsonEncode(_local),
          voiceMs: null,
          voiceBars: null,
        ),
    ]);
  }

  /// Once for all that is typed until it is this one's turn.
  static void _changed() => _saving ??= MediaDrafts.together((saved) {
    _saving = null;
    return _saveAll(saved);
  }).catchError((Object _) {});

  @visibleForTesting
  static void reset() {
    _local.clear();
    _loaded = false;
    _saving = null;
  }

  static final _pushing = <String, Future<void>>{};

  /// The message bars open on each draft, the last opened last. One takes a
  /// newer draft and shows it, or is false where it keeps what was typed.
  static final _bars = <String, List<bool Function(_Draft)>>{};

  /// What an open bar keeps showing after a newer draft came for its room: the
  /// words it last saved, and the draft it doesn't show, without what that has
  /// of the bar's own, `known`. `joined` is as in an entry, for the two.
  static final _behind =
      <String, ({_Draft shows, _Draft newer, List<int> joined})>{};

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
    final String? raw = isLocalRoom(room)
        ? _local[_key(room)]
        : prefs?.getString(_key(room));
    if (raw == null) return null;
    final _Entry e = _decode(jsonDecode(raw) as Map<String, Object?>);
    if (!_tooLate(e.ts)) return e;
    // Saved by a clock that was wrong by more than a century. No device would
    // read it with that time.
    final _Entry now = (
      text: e.text,
      reply: e.reply,
      ts: clock.now().millisecondsSinceEpoch,
      synced: false,
      remote: true,
      replaces: 0,
      sent: null,
      old: e.old,
      joined: const [],
      known: const [],
    );
    _store(room, now);
    return now;
  }

  /// Whether [ts] is further ahead than any clock is wrong: 36500 days. A
  /// draft with such a time is none, or there might be no later one.
  static bool _tooLate(int ts) =>
      ts - clock.now().millisecondsSinceEpoch > 36500 * 24 * 60 * 60 * 1000;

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
      replaces: m["replaces"] as int?,
      sent: m["sent"] as int?,
      old: _time(m["old"]),
      joined: _times(m["joined"]),
      known: [
        for (final k in m["known"] as List<Object?>? ?? const [])
          if (k case {"ts": final int ts, "text": final String text})
            (ts: ts, text: text, reply: k["reply"] as String?),
      ],
    );
  }

  void _store(String room, _Entry e) {
    if (ended || (MediaDrafts.appleErased && isLocalRoom(room))) return;
    final String raw = jsonEncode({
      "text": e.text,
      "reply": e.reply == null ? null : eventToJson(e.reply!),
      "ts": e.ts,
      "synced": e.synced,
      "remote": e.remote,
      "replaces": ?e.replaces,
      "sent": ?e.sent,
      "old": ?e.old,
      if (e.joined.isNotEmpty) "joined": e.joined,
      if (e.known.isNotEmpty)
        "known": [
          for (final k in e.known)
            {"ts": k.ts, "text": k.text, "reply": ?k.reply},
        ],
    });
    if (isLocalRoom(room)) {
      _local[_key(room)] = raw;
      return _changed();
    }
    _save(_key(room), raw);
  }

  /// What goes to the account, as docs/draft-sync-msc.md has it. The message
  /// replied to is only named: what it says is for each device to look up.
  static String _payload(_Entry e) => jsonEncode({
    "body": e.text,
    if (e.reply?.eventId case final id?)
      "m.relates_to": {
        "m.in_reply_to": {"event_id": id},
      },
    "replaces": e.replaces,
    "ts": e.ts,
    _old: ?e.old,
    if (e.joined.isNotEmpty) _joined: e.joined,
  });

  /// The field of a draft with the same times.
  static const _old = "dev.petalnet.loom.old";

  /// The field with the times it was joined with.
  static const _joined = "dev.petalnet.loom.joined";

  static int? _time(Object? ts) => ts is int ? ts : null;

  static List<int> _times(Object? list) => switch (list) {
    final List<Object?> times => times.whereType<int>().toList(),
    _ => const [],
  };

  void _save(String key, String? data) {
    if (prefs case final prefs?) {
      unawaited(savePref(prefs, key, data));
    }
  }

  void _remove(String room) {
    // By now they may be those of the same person's next login.
    if (ended) return;
    final String key = _key(room);
    if (isLocalRoom(room)) {
      if (_local.remove(key) != null) _changed();
      return;
    }
    if (prefs?.containsKey(key) ?? false) _save(key, null);
  }

  /// Removes a draft whose clearing at [ts] the account has.
  void _clear(String room, int ts) {
    if (ended) return;
    if (ts > _cleared(room)) _save(_clearedKey(room), "$ts");
    _remove(room);
  }

  int _cleared(String room) {
    final int ts =
        int.tryParse(prefs?.getString(_clearedKey(room)) ?? "") ?? -1;
    return _tooLate(ts) ? -1 : ts;
  }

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

  /// Whether [_both] puts the one after the other.
  static bool _adds(String mine, String theirs) =>
      !_holds(mine, theirs) && !_holds(theirs, mine);

  /// [theirs] without the one of [known] it was joined with, which was typed
  /// on or sent here since. Only what the joining named goes, and only from
  /// where it put it: the same words elsewhere are somebody's own.
  static _Draft _without(_Entry theirs, List<_Known> known) {
    for (final _Known k in known.reversed) {
      if (k.text.isEmpty || !theirs.joined.contains(k.ts)) continue;
      final end = "\n${k.text}";
      if (theirs.text != k.text && !theirs.text.endsWith(end)) continue;
      return (
        text: theirs.text == k.text
            ? ""
            : theirs.text.substring(0, theirs.text.length - end.length),
        reply: theirs.reply?.eventId == k.reply ? null : theirs.reply,
      );
    }
    return (text: theirs.text, reply: theirs.reply);
  }

  /// What is known to a draft written over [theirs].
  static List<_Known> _over(_Entry theirs, List<_Known> known) => [
    for (final _Known k in known)
      if (theirs.joined.contains(k.ts)) k,
    (ts: theirs.ts, text: theirs.text, reply: theirs.reply?.eventId),
  ];

  /// The times of a draft with [theirs] put after its own text.
  static List<int> _after(_Entry theirs) {
    final List<int> all = [...theirs.joined, theirs.ts];
    return all.sublist(max(0, all.length - 8));
  }

  /// The room's draft, for a bar about to show it.
  ({String text, Event? reply}) read(String room) {
    _behind.remove(_key(room));
    final _Entry? e = _entry(room);
    return (text: e?.text ?? "", reply: e?.reply);
  }

  /// Saves what a bar holds.
  void write(String room, String text, Event? reply) {
    if (_behind[_key(room)] case (:final shows, :final newer, :final joined)?) {
      final _Draft now = (text: text, reply: reply);
      // Nothing was typed since, so the newer draft stands.
      if (_same(shows, now)) return;
      // Whoever typed on never saw the newer draft, so it is kept with this.
      _behind[_key(room)] = (shows: now, newer: newer, joined: joined);
      _write(
        room,
        _both(text, newer.text),
        reply ?? newer.reply,
        joined: _adds(text, newer.text) ? joined : const [],
      );
    } else {
      _write(room, text, reply);
    }
  }

  void _write(
    String room,
    String text,
    Event? reply, {
    List<int> joined = const [],
  }) {
    final _Entry? old = _entry(room);
    final bool remote = old?.remote ?? false;
    if (text.isEmpty && reply == null && !remote) return _remove(room);
    final int cleared = _cleared(room);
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
        clock.now().millisecondsSinceEpoch,
        max(old?.ts ?? 0, cleared) + 1,
      ),
      synced: false,
      remote: remote,
      replaces: old == null
          ? max(cleared, 0)
          : old.synced
          ? old.ts
          : old.replaces,
      sent: old?.sent,
      old: old?.old,
      joined: joined,
      known: old?.known ?? const [],
    ));
  }

  /// Sends this room's draft to the account if it has changed since the last
  /// time. Throws where the account can't take it (offline, or a device that
  /// hasn't been verified); the draft then stays here and is retried.
  Future<void> push(LoomSession session, String room) async {
    // A chat that is on this device alone has its draft there alone.
    if (isLocalRoom(room)) return;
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
      // Account data has no way to replace only what was read, so look just
      // before: another device's newer draft is taken in, not written over.
      final _Entry? theirs = _parse(
        room,
        await session.fetchDraft(roomId: room),
      );
      if (ended) return;
      if (theirs != null && _supersedes(room, theirs)) {
        _take(room, theirs);
        continue;
      }
      if (_entry(room)?.ts != e.ts) continue;
      final List<_Known> known = theirs == null
          ? e.known
          : _over(theirs, e.known);
      _Entry as({required bool synced}) => (
        text: e.text,
        reply: e.reply,
        ts: e.ts,
        synced: synced,
        remote: true,
        replaces: max(theirs?.ts ?? 0, e.replaces ?? 0),
        sent: e.ts,
        // One that nobody has read here must not be noted as taken over. The
        // note of a cleared draft can only be of one that was.
        old: theirs != null && _empty(theirs)
            ? theirs.old ?? e.old
            : e.old ?? theirs?.old,
        joined: e.joined,
        known: [...known, (ts: e.ts, text: e.text, reply: e.reply?.eventId)],
      );
      // From here the account may hold it, even if the answer is lost.
      _store(room, as(synced: false));
      await session.writeDraft(roomId: room, data: _payload(as(synced: true)));
      final _Entry? now = _entry(room);
      if (now == null) return;
      if (now.ts != e.ts) continue;
      if (_empty(e)) return _clear(room, e.ts);
      return _store(room, as(synced: true));
    }
  }

  /// The account's copy, or null for none or one that makes no sense.
  static _Entry? _parse(String room, String? raw) {
    if (raw == null) return null;
    try {
      final draft = jsonDecode(raw) as Map<String, Object?>;
      final ts = draft["ts"]! as int;
      if (ts < 0 || _tooLate(ts)) return null;
      return (
        text: draft["body"]! as String,
        reply: switch (draft["m.relates_to"]) {
          {"m.in_reply_to": {"event_id": final String id}} => replyById(
            room,
            id,
          ),
          _ => null,
        },
        ts: ts,
        synced: true,
        remote: true,
        replaces: switch (draft["replaces"]) {
          final int ts => ts,
          _ => null,
        },
        sent: null,
        old: _time(draft[_old]),
        joined: _times(draft[_joined]),
        known: const [],
      );
    } on Object {
      return null;
    }
  }

  /// Whether the account's copy changes what is here. Of two written at the
  /// same time the account's counts, as every device ends up with that one.
  bool _supersedes(String room, _Entry theirs) {
    if (_entry(room) case final mine?) {
      if (theirs.ts < mine.ts) {
        // Older, but nobody had seen it here when this was typed. A build
        // that didn't note what it had seen may not have either.
        final int seen = mine.replaces ?? 0;
        return !mine.synced &&
            !_empty(theirs) &&
            ((theirs.ts > seen && theirs.ts != mine.sent) ||
                // Or it has one of an older build, and none was noted here.
                (mine.old == null &&
                    theirs.old != null &&
                    theirs.old != seen) ||
                // Or it has the time of the one read here, but what an older
                // build wrote was joined with a draft that wasn't. That is the
                // last it names. What is here already isn't new again.
                (theirs.ts == seen &&
                    theirs.joined.isNotEmpty &&
                    !mine.known.any(
                      (k) =>
                          k.ts == theirs.joined.last ||
                          (k.ts == theirs.ts && k.text == theirs.text),
                    ) &&
                    !_holds(mine.text, _without(theirs, mine.known).text)));
      }
      return theirs.ts > mine.ts ||
          !_same(
            (text: theirs.text, reply: theirs.reply),
            (text: mine.text, reply: mine.reply),
          );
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
    // What was typed here went on from the draft the account had, or that was
    // sent: joined with another, it isn't wanted twice or back.
    final _Draft rest = _without(
      theirs,
      mine == null || mine.synced ? const [] : mine.known,
    );
    _Draft next = (
      text: rest.text,
      // The message itself, where it is known here.
      reply: rest.reply?.eventId == mine?.reply?.eventId
          ? mine?.reply
          : rest.reply,
    );
    var joined = const <int>[];
    // What was typed here never reached the account, or reached it only to be
    // written over by a device that hadn't seen it.
    if (mine != null &&
        !_empty(mine) &&
        (!mine.synced ||
            (mine.sent == mine.ts &&
                theirs.replaces != null &&
                theirs.replaces! < mine.ts))) {
      // The account's copy can't stand in for it. Keep this text, add theirs
      // after it if it says something else, and date the result after both so
      // it goes out as the newest.
      next = (
        text: _both(mine.text, rest.text),
        reply: mine.reply ?? rest.reply,
      );
      if (rest.text == theirs.text && _adds(mine.text, rest.text)) {
        joined = _after(theirs);
      }
    }
    if (mine != null &&
        !_same(next, (text: theirs.text, reply: theirs.reply))) {
      _store(room, (
        text: next.text,
        reply: next.reply,
        ts: max(mine.ts, theirs.ts) + 1,
        synced: false,
        remote: true,
        replaces: theirs.ts,
        sent: mine.sent,
        old: theirs.old ?? mine.old,
        joined: joined,
        known: _over(theirs, mine.known),
      ));
    } else if (_empty(theirs)) {
      _clear(room, theirs.ts);
    } else {
      _store(room, (
        text: next.text,
        reply: next.reply,
        ts: theirs.ts,
        synced: true,
        remote: true,
        replaces: theirs.replaces,
        sent: mine?.sent,
        old: theirs.old ?? mine?.old,
        joined: theirs.joined,
        known: _over(theirs, mine?.known ?? const []),
      ));
    }
    final String key = _key(room);
    final bool Function(_Draft)? show = _bars[key]?.lastOrNull;
    if (show == null || _same(had, next)) return;
    if (show(next)) {
      _behind.remove(key);
      return;
    }
    final ({List<int> joined, _Draft newer, _Draft shows})? was = _behind[key];
    // One kept earlier is still wanted where the draft here was: that hasn't
    // synced, or theirs has all of it.
    final bool within =
        mine != null && (!mine.synced || theirs.joined.contains(mine.ts));
    final _Draft? kept = within ? was?.newer : null;
    // The bar has its own part.
    final _Draft beside = _without(theirs, mine?.known ?? const []);
    _behind[key] = (
      shows: was?.shows ?? had,
      newer: (
        text: _both(kept?.text ?? "", beside.text),
        reply: kept?.reply ?? beside.reply,
      ),
      joined: kept == null && beside.text == theirs.text
          ? _after(theirs)
          : const [],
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
    if (isLocalRoom(room)) return read(room);
    if (thread == null) {
      _Entry? theirs;
      try {
        theirs = _parse(room, await session.readDraft(roomId: room));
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

  /// The rooms with a draft here. A thread's has its root after the room.
  List<String> get _rooms => [
    for (final key in prefs?.getKeys() ?? const <String>{})
      if (_isDraft(key, user))
        if (jsonDecode(key.substring("draft.".length)) case [
          _,
          final String room,
        ])
          room,
  ];

  /// Sends every draft the account doesn't have yet, then counts the ones
  /// that still exist only on this device.
  Future<int> flush(LoomSession session) async {
    for (final String room in _rooms) {
      try {
        await push(session, room);
      } on Object {
        // Counted below.
      }
    }
    return unsynced;
  }

  /// How many drafts exist only on this device.
  int get unsynced => _count((_, e) => !e.synced);

  int _count(bool Function(String key, _Entry e) which) {
    var n = 0;
    for (final String key in prefs?.getKeys() ?? const <String>{}) {
      if (!_isDraft(key, user)) continue;
      final _Entry e = _decode(
        jsonDecode(prefs!.getString(key)!) as Map<String, Object?>,
      );
      if (!_empty(e) && which(key, e)) n++;
    }
    return n;
  }

  /// Removes the drafts of the chats that are on this device alone.
  Future<void> eraseLocal() async {
    // The phone's iMessage goes for everyone who used Loom on it.
    _local.clear();
    _loaded = true;
    // Signing out has erased the file already.
    if (!MediaDrafts.appleErased) await MediaDrafts.together(_saveAll);
  }

  /// Before signing out erases this device's drafts: sends what the account
  /// doesn't have, and asks for the rest again. After the account's identity
  /// was reset it can't return what it was given before, and what a device of
  /// the one before writes or reads there is lost to the others: then nothing
  /// is sent, and none is safe. Counts the drafts that would be lost, and
  /// those that weren't checked within [limit].
  Future<({int unsynced, int unchecked})> settle(
    LoomSession session,
    Duration limit,
  ) async {
    final safe = <String>{};
    final Iterator<String> rooms = _rooms.iterator;
    Future<void> some() async {
      while (rooms.moveNext()) {
        final String room = rooms.current;
        try {
          await _check(session, room);
          safe.add(_key(room));
        } on Object {
          // Counted below.
        }
      }
    }

    Future<void> all() async {
      if (!await session.identityIsPublished()) return;
      await Future.wait([for (var i = 0; i < 8; i++) some()]);
    }

    try {
      await all().timeout(limit);
    } on Object {
      // Counted below.
    }
    return (
      unsynced: unsynced,
      unchecked: _count((key, e) => e.synced && !safe.contains(key)),
    );
  }

  /// Has the account's copy of [room] match this one. Throws where it can't.
  Future<void> _check(LoomSession session, String room) async {
    final _Entry? e = _entry(room);
    if (e == null) return;
    if (e.synced) {
      final _Entry? theirs = _parse(
        room,
        await session.fetchDraft(roomId: room),
      );
      if (_entry(room)?.ts == e.ts) {
        if (theirs != null && _supersedes(room, theirs)) {
          _take(room, theirs);
        } else if (theirs == null || theirs.ts < e.ts) {
          _store(room, (
            text: e.text,
            reply: e.reply,
            ts: e.ts,
            synced: false,
            remote: true,
            replaces: e.replaces ?? 0,
            sent: e.sent,
            old: e.old,
            joined: e.joined,
            known: e.known,
          ));
        }
      }
    }
    await push(session, room);
  }
}
