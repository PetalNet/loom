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
            await store!.reload();
          } on Object {
            return;
          }
          if (_disposed) return;
          _read();
          _schedule();
          notifyListeners();
          unawaited(_presence());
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
  bool? _sent;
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

  static Future<GhostController> load(String user) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.reload();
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
    GhostState(globalUntil: until, chats: _state.chats, rooms: _state.rooms),
  );

  Future<void> toggleGlobal() =>
      setGlobal(isGlobalActive ? null : ghostForever);

  /// Turns [target]'s flag on until [until], or off when null.
  Future<void> setChat(
    String target,
    int? until, {
    Iterable<String> rooms = const [],
  }) {
    final Map<String, int> chats = {..._state.chats}..remove(target);
    final Map<String, String> routes = {..._state.rooms}
      ..removeWhere((_, t) => t == target);
    if (until != null) {
      chats[target] = until;
      for (final String room in {...rooms, ...roomsOf(target)}) {
        if (room != target) routes[room] = target;
      }
    }
    return _write(
      GhostState(
        globalUntil: _invalid ? null : _state.globalUntil,
        chats: chats,
        rooms: routes,
      ),
    );
  }

  Future<void> toggleChat(String target, {Iterable<String> rooms = const []}) =>
      setChat(target, isChatActive(target) ? null : ghostForever, rooms: rooms);

  Future<void> clearChats() =>
      _write(GhostState(globalUntil: _invalid ? null : _state.globalUntil));

  /// The address book's room-to-contact map. A chat ghosted by room before
  /// its contact was known moves to that contact, so a message on another
  /// linked network never drops the flag. A contact that is gone, such as one
  /// combined into another, hands its flag to whoever has its rooms.
  void updateTargets(Map<String, String> targets) {
    _targets = targets;
    final chats = <String, int>{};
    final Set<String> current = targets.values.toSet();
    for (final MapEntry<String, int> e in _state.chats.entries) {
      final Set<String> heirs = {
        if (!current.contains(e.key))
          for (final MapEntry<String, String> room in _state.rooms.entries)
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
      for (final e in _state.rooms.entries)
        if (!targets.containsKey(e.key) && chats.containsKey(e.value))
          e.key: e.value,
      for (final e in targets.entries)
        if (chats.containsKey(e.value) && e.key != e.value) e.key: e.value,
    };
    final next = GhostState(
      globalUntil: _state.globalUntil,
      chats: chats,
      rooms: rooms,
    );
    if (next == _state) return;
    final bool protects = !mapEquals(next.chats, _state.chats);
    _state = next;
    unawaited(_save().catchError((Object _) => false));
    if (protects && !_disposed) notifyListeners();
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

  Future<void> _write(GhostState next) async {
    _state = next.pruned(_now);
    _invalid = false;
    _schedule();
    if (!_disposed) notifyListeners();
    final Future<bool> saved = _save();
    await _presence();
    if (!await saved) {
      throw StateError("Could not save Ghost Mode on this device");
    }
  }

  Future<bool> _save() async =>
      await store?.setString(ghostKey(user), _state.encode()) ?? true;

  Future<void> _presence() async {
    final Object? live = session;
    final bool offline = anyActive;
    if (live is! PresenceControl || _sent == offline) return;
    _sent = offline;
    try {
      await live.setGhostPresence(offline: offline);
    } on Object {
      // The next sync applies the saved state.
      _sent = null;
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
      unawaited(_save().catchError((Object _) => false));
      notifyListeners();
      unawaited(_presence());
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
