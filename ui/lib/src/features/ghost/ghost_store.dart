import "dart:async";
import "dart:convert";
import "dart:math" as math;

import "package:clock/clock.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart";
import "package:freezed_annotation/freezed_annotation.dart";
import "package:hooks_riverpod/legacy.dart";
import "package:shared_preferences/shared_preferences.dart";

import "../../shared/storage.dart";
import "../people/application/people.dart";
import "../session/application/account.dart";
import "../session/domain/session.dart";
import "../settings/application/control.dart";
import "../settings/data/control_events.dart"
    if (dart.library.js_interop) "../settings/data/control_events_web.dart";
import "window_turn.dart" if (dart.library.js_interop) "window_turn_web.dart";

part "ghost_store.freezed.dart";

/// An "until turned off" end time: the latest a [DateTime] can hold.
const ghostForever = 8640000000000000;

/// The one device preference that holds Ghost Mode for [user].
String ghostKey(String user) =>
    "loom.ghost.${base64Url.encode(utf8.encode(user))}";

/// Ghost Mode on this device: one Everywhere switch and one flag per
/// contact or group. Nothing else; no watermarks, no account rules.
@Freezed(makeCollectionsUnmodifiable: false)
abstract class GhostState with _$GhostState {
  const factory({
    /// Null when off, [ghostForever] for "until turned off", else epoch ms.
    int? globalUntil,

    /// Contact ID, or room ID for a group or unlinked chat, to its end time.
    @Default(<String, int>{}) Map<String, int> chats,

    /// Room ID to its chat target for the ghosted chats, so code with no
    /// address book (a background isolate) still covers every linked route.
    @Default(<String, String>{}) Map<String, String> rooms,
  }) = _GhostState;

  const new _();

  factory decode(String raw) {
    final data = jsonDecode(raw) as Map<String, dynamic>;
    return GhostState(
      globalUntil: data["global"] as int?,
      chats: Map<String, int>.from(data["chats"] as Map? ?? const {}),
      rooms: Map<String, String>.from(data["rooms"] as Map? ?? const {}),
    );
  }

  String encode() => jsonEncode({
    "global": ?globalUntil,
    if (chats.isNotEmpty) "chats": chats,
    if (rooms.isNotEmpty) "rooms": rooms,
  });

  /// This state without anything that ended at or before [now].
  GhostState pruned(int now) {
    final Map<String, int> live = {
      for (final e in chats.entries)
        if (e.value > now) e.key: e.value,
    };
    return GhostState(
      globalUntil: (globalUntil ?? 0) > now ? globalUntil : null,
      chats: live,
      rooms: {
        for (final e in rooms.entries)
          if (live.containsKey(e.value)) e.key: e.value,
      },
    );
  }
}

const _legacyFields = {"ghost", "boundary", "suppressed", "cleared"};

/// Moves the old multi-scope Ghost rules out of the chat preferences once.
///
/// Active device, account and local iMessage rules become Everywhere (the
/// broader rule never leaks a receipt the old one blocked); active chat and
/// swipe rules become that chat's flag, re-keyed to its contact once the
/// address book is known. The `ghost`, `boundary`, `suppressed` and
/// `cleared` fields and every `swipe:` scope are removed afterwards.
void migrateLegacyGhost(SharedPreferences store, String user) {
  final String key = ghostKey(user);
  if (store.containsKey(key)) return;
  final prefix = "loom.controls.${base64Url.encode(utf8.encode(user))}.";
  final int now = clock.now().millisecondsSinceEpoch;
  int? global;
  final chats = <String, int>{};
  for (final String name in store.getKeys().where(
    (k) => k.startsWith(prefix),
  )) {
    final String scope = name.substring(prefix.length);
    final bool swipe = scope.startsWith("swipe:");
    final Map<String, dynamic> data;
    try {
      data = jsonDecode(store.getString(name)!) as Map<String, dynamic>;
    } on Object {
      continue;
    }
    if (!swipe && !data.keys.any(_legacyFields.contains)) continue;
    if (data["ghost"] case final int until when until > now) {
      if (swipe || scope.startsWith("room:")) {
        final String id = scope.substring(scope.indexOf(":") + 1);
        chats[id] = math.max(chats[id] ?? 0, until);
      } else {
        global = math.max(global ?? 0, until);
      }
    }
    data.removeWhere((field, _) => _legacyFields.contains(field));
    // SharedPreferences updates its cache synchronously.
    unawaited(
      swipe || data.isEmpty
          ? store.remove(name)
          : store.setString(name, jsonEncode(data)),
    );
  }
  unawaited(
    store.setString(
      key,
      GhostState(globalUntil: global, chats: chats).encode(),
    ),
  );
}

/// Pulled out of [Control]: flipping Ghost Mode notifies only widgets that
/// watch this, never the inbox, people book or adapters.
final ChangeNotifierProviderFamily<GhostController, LoomSession> ghostProvider =
    ChangeNotifierProvider.autoDispose.family<GhostController, LoomSession>((
      ref,
      session,
    ) {
      ref.retainSession(session);
      final ghost = GhostController(
        session.userId(),
        ref.watch(deviceSettingsProvider),
        session: session,
      );
      ref.listen(contactsProvider(session), (_, next) {
        final IList<Contact>? people = next.value;
        if (people == null) return;
        ghost.updateTargets({
          for (final c in people)
            for (final r in c.routes) r.roomId: c.id,
        });
      }, fireImmediately: true);
      return ghost;
    });

class GhostController extends ChangeNotifier {
  new(this.user, this.store, {this.session}) {
    _read();
    if (session != null) {
      _live[session!] = this;
      _schedule();
      if (kIsWeb && store != null) {
        _events = preferenceChanges(ghostKey(user)).listen((_) async {
          try {
            await _reload();
          } on Object {
            // Looked up again below, for as long as that takes.
          }
          if (!_disposed) unawaited(_presence());
        });
      }
    }
  }

  final String user;
  final SharedPreferences? store;
  final LoomSession? session;
  GhostState _state = const GhostState();
  Map<String, String> _targets = const {};
  bool _invalid = false;
  bool _disposed = false;
  Timer? _timer;
  StreamSubscription<void>? _events;

  static final _live = Expando<GhostController>();

  /// The signed-in controller, or the saved state when none is running
  /// (background isolates, push handlers).
  static Future<GhostController> forSession(LoomSession session) async {
    final GhostController? current = _live[session];
    if (current != null && !current._disposed) return current;
    return await load(session.userId());
  }

  /// Whether anything is ghosted on this device as saved now, by this window
  /// or another. Throws if that can't be read.
  static Future<bool> activeNow(LoomSession session) async {
    final GhostController ghost = await forSession(session);
    if (!identical(ghost, _live[session])) return ghost.anyActive;
    return await ghost._reload();
  }

  static Future<GhostController> load(String user) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    if (_writes[user] case final writing?) await writing;
    await reloadPrefs(prefs);
    return GhostController(user, prefs);
  }

  GhostState get state => _state;
  int get _now => clock.now().millisecondsSinceEpoch;
  bool _on(int? until) => until != null && until > _now;

  /// An unreadable saved state protects everything until it is rewritten.
  bool get isGlobalActive => _invalid || _on(_state.globalUntil);
  int? get globalUntil => isGlobalActive ? _state.globalUntil : null;
  bool isChatActive(String target) => _on(_state.chats[target]);
  int? chatUntil(String target) =>
      isChatActive(target) ? _state.chats[target] : null;
  bool isProtected(String target) => isGlobalActive || isChatActive(target);
  bool get anyActive => isGlobalActive || _state.chats.values.any(_on);

  /// The ghosted chats, soonest added first.
  List<String> get activeChats => [
    for (final e in _state.chats.entries)
      if (_on(e.value)) e.key,
  ];

  /// The contact a room belongs to, or the room itself for a group or an
  /// unlinked chat.
  String targetOf(String roomId) =>
      _targets[roomId] ?? _state.rooms[roomId] ?? roomId;

  /// The rooms the directory lists under [target].
  List<String> roomsOf(String target) => [
    for (final e in _targets.entries)
      if (e.value == target) e.key,
  ];

  /// Whether this room's own chat flag is on (not Everywhere).
  bool isRoomChatActive(String roomId) =>
      isChatActive(targetOf(roomId)) || isChatActive(roomId);

  /// The one guard for reads, typing and receipts.
  bool isRoomProtected(String roomId) =>
      isGlobalActive || isRoomChatActive(roomId);

  Future<void> setGlobal(int? until) => _write(
    (now) => GhostState(globalUntil: until, chats: now.chats, rooms: now.rooms),
  );

  Future<void> toggleGlobal() =>
      setGlobal(isGlobalActive ? null : ghostForever);

  /// Turns [target]'s flag on until [until], or off when null.
  Future<void> setChat(
    String target,
    int? until, {
    Iterable<String> rooms = const [],
  }) {
    final Set<String> routed = {...rooms, ...roomsOf(target)};
    return _write((now) {
      final Map<String, int> chats = {...now.chats}..remove(target);
      final Map<String, String> routes = {...now.rooms}
        ..removeWhere((_, t) => t == target);
      if (until != null) {
        chats[target] = until;
        for (final room in routed) {
          if (room != target) routes[room] = target;
        }
      }
      return GhostState(
        globalUntil: now.globalUntil,
        chats: chats,
        rooms: routes,
      );
    });
  }

  Future<void> toggleChat(String target, {Iterable<String> rooms = const []}) =>
      setChat(target, isChatActive(target) ? null : ghostForever, rooms: rooms);

  Future<void> clearChats() =>
      _write((now) => GhostState(globalUntil: now.globalUntil));

  /// The address book's room-to-contact map. A chat ghosted by room before
  /// its contact was known moves to that contact, so a message on another
  /// linked network never drops the flag. A contact that is gone, such as one
  /// combined into another, hands its flag to whoever has its rooms.
  void updateTargets(Map<String, String> targets) {
    _targets = targets;
    final GhostState next = _retarget(_state);
    if (next == _state) return;
    final bool protects = !mapEquals(next.chats, _state.chats);
    _state = next;
    unawaited(_save(_retarget));
    if (protects && !_disposed) notifyListeners();
  }

  GhostState _retarget(GhostState now) {
    final Map<String, String> targets = _targets;
    final chats = <String, int>{};
    final Set<String> current = targets.values.toSet();
    for (final MapEntry<String, int> e in now.chats.entries) {
      final Set<String> heirs = {
        if (!current.contains(e.key))
          for (final MapEntry<String, String> room in now.rooms.entries)
            if (room.value == e.key) ?targets[room.key],
      };
      for (final String target in {
        ?targets[e.key],
        ...heirs,
        if (!targets.containsKey(e.key) && heirs.isEmpty) e.key,
      }) {
        chats[target] = math.max(chats[target] ?? 0, e.value);
      }
    }
    final Map<String, String> rooms = {
      for (final e in now.rooms.entries)
        if (!targets.containsKey(e.key) && chats.containsKey(e.value))
          e.key: e.value,
      for (final e in targets.entries)
        if (chats.containsKey(e.value) && e.key != e.value) e.key: e.value,
    };
    return GhostState(globalUntil: now.globalUntil, chats: chats, rooms: rooms);
  }

  void _read() {
    _invalid = false;
    final SharedPreferences? prefs = store;
    if (prefs == null) return;
    try {
      migrateLegacyGhost(prefs, user);
      final String? raw = prefs.getString(ghostKey(user));
      _state = raw == null ? const GhostState() : GhostState.decode(raw);
    } on Object {
      _invalid = true;
    }
  }

  Future<void> _write(GhostState Function(GhostState now) change) async {
    // A state that can't be read is replaced.
    _state = change(_invalid ? const GhostState() : _state).pruned(_now);
    _invalid = false;
    _schedule();
    if (!_disposed) notifyListeners();
    final Future<bool> saved = _save(change, replace: true);
    // Saved first, so that another window that looks it up after this has
    // been said finds it. Storage that hangs doesn't hold Ghost Mode up.
    await saved.timeout(const Duration(seconds: 1), onTimeout: () => false);
    await _presence();
    if (!await saved) {
      throw StateError("Could not save Ghost Mode on this device");
    }
  }

  /// Each account's writes under way, one after the other. Whoever reads
  /// what is saved waits for them.
  static final _writes = <String, Future<bool>>{};

  /// How long storage may take. After that a read counts as failed, which
  /// protects everything, and a write as not saved: one that is stuck must
  /// not hold up whatever comes after it.
  static const _patience = Duration(seconds: 2);
  int _saves = 0;

  /// Whether this window has something that storage would not take.
  bool _unsaved = false;

  /// Makes [change] to what is saved, which another window may have changed
  /// since this one read it. What can't be read is kept, and so protects
  /// everything, unless this is to [replace] it.
  Future<bool> _save(
    GhostState Function(GhostState now) change, {
    bool replace = false,
  }) {
    final Future<bool>? before = _writes[user];
    _saves++;
    Future<bool> save() async {
      if (before != null) await before;
      WindowTurn? turn;
      try {
        final SharedPreferences? prefs = store;
        if (prefs == null) return true;
        late GhostState mine;
        // Again if another window took this one for closed meanwhile: it may
        // have saved something since this one read.
        while (turn == null || !turn.held()) {
          turn?.done();
          // Each window reads what is saved and writes it changed, so two at
          // once would lose one of the changes.
          turn = await windowTurn(
            "saving ${ghostKey(user)}",
            patience: _patience * 3,
          );
          mine = _state;
          try {
            await reloadPrefs(prefs).timeout(_patience);
          } on Object {
            // What this window knows of it has to do.
          }
        }
        final GhostState? saved = _saved(prefs);
        if (saved == null && !replace) return true;
        final GhostState next = _unsaved
            ? mine
            : change(saved ?? const GhostState()).pruned(_now);
        final bool ok = await prefs
            .setString(ghostKey(user), next.encode())
            .timeout(_patience);
        _unsaved = !ok;
        if (ok && _saves == 1) _take(next);
        return ok;
      } on Object {
        _unsaved = true;
        return false;
      } finally {
        turn?.done();
        _saves--;
      }
    }

    late final Future<bool> writing;
    writing = save().whenComplete(() {
      if (identical(_writes[user], writing)) unawaited(_writes.remove(user));
    });
    return _writes[user] = writing;
  }

  /// What [prefs] holds, or null when it can't be read.
  GhostState? _saved(SharedPreferences prefs) {
    try {
      final String? raw = prefs.getString(ghostKey(user));
      return raw == null ? const GhostState() : GhostState.decode(raw);
    } on Object {
      return null;
    }
  }

  void _take(GhostState next) {
    if (next == _state || _disposed) return;
    _state = next;
    _schedule();
    notifyListeners();
  }

  /// Takes what another window has saved, and says whether anything is
  /// ghosted now.
  Future<bool> _reload() async {
    if (_writes[user] case final writing?) await writing;
    final SharedPreferences? prefs = store;
    if (prefs == null) return anyActive;
    await reloadPrefs(prefs).timeout(_patience);
    if (_saves > 0) return anyActive || _active(_saved(prefs));
    final GhostState? next = _saved(prefs);
    if (_unsaved || next == null) return anyActive || _active(next);
    final bool readable = !_invalid;
    _invalid = false;
    _take(next.pruned(_now));
    if (!readable && !_disposed) notifyListeners();
    return anyActive;
  }

  /// What can't be read protects everything.
  bool _active(GhostState? state) =>
      state == null || _on(state.globalUntil) || state.chats.values.any(_on);

  Future<void> _presence() async {
    final Object? live = session;
    if (live is! PresenceControl) return;
    try {
      // Said again even if it is nothing new here: another window may have
      // said otherwise since.
      await live.setGhostPresence(offline: anyActive);
    } on Object {
      // The next sync applies the saved state.
    }
  }

  void _schedule() {
    _timer?.cancel();
    final int now = _now;
    final Iterable<int> ends = [
      ?_state.globalUntil,
      ..._state.chats.values,
    ].where((t) => t > now && t < ghostForever);
    if (ends.isEmpty) return;
    _timer = Timer(Duration(milliseconds: ends.reduce(math.min) - now + 1), () {
      if (_disposed) return;
      _state = _state.pruned(_now);
      // Another window may have set a later end, which stays.
      unawaited(_save((now) => now).then((_) => _presence()));
      notifyListeners();
      _schedule();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    if (session != null && identical(_live[session!], this)) {
      _live[session!] = null;
    }
    unawaited(_events?.cancel());
    _timer?.cancel();
    super.dispose();
  }
}

/// "42m", "3h" or "Tomorrow"; null for "until turned off".
String? ghostRemaining(int? until, DateTime now) {
  if (until == null || until >= ghostForever) return null;
  final int left = until - now.millisecondsSinceEpoch;
  final int minutes = math.max(1, (left / 60000).ceil());
  if (minutes < 60) return "${minutes}m";
  final int hours = (minutes / 60).round();
  if (hours < 24) return "${hours}h";
  return "${(hours / 24).round()}d";
}
