import "dart:async";
import "dart:convert";

import "package:flutter/foundation.dart";
import "package:hooks_riverpod/legacy.dart";
import "package:shared_preferences/shared_preferences.dart";

import "control_events.dart"
    if (dart.library.js_interop) "control_events_web.dart";
import "loom.dart";
import "providers.dart";

String roomScope(String roomId) => "room:$roomId";
String _prefix(String user) =>
    "loom.controls.${base64Url.encode(utf8.encode(user))}.";
const localApple = "local:imessage";

abstract interface class PresenceControl {
  Future<void> setGhostPresence({required bool offline});
}

final ChangeNotifierProviderFamily<Control, LoomSession> controlProvider =
    ChangeNotifierProvider.autoDispose.family<Control, LoomSession>((
      ref,
      session,
    ) {
      ref.retainSession(session);
      final control = Control(
        session.userId(),
        ref.watch(deviceSettingsProvider),
        session: session,
      );
      ref
        ..listen(roomListProvider(session), (_, next) {
          final rooms = next.value;
          if (rooms != null) control.updateRooms(rooms);
        }, fireImmediately: true)
        ..listen(syncStatusProvider(session), (_, next) {
          if (next.value == "synced") control.lastSync = DateTime.now();
        }, fireImmediately: true);
      return control;
    });

const _legacyFlags = {
  "privacy.sendTyping": "typing",
  "notify.web": "notify.web",
};

Future<void> purgeSettings(String userId) async {
  final store = await SharedPreferences.getInstance();
  for (final key in store.getKeys().where(
    (k) =>
        _legacyFlags.containsKey(k) ||
        k.startsWith(_prefix(userId)) ||
        k.startsWith("network.$userId."),
  )) {
    await store.remove(key);
  }
}

/// Room assignments only select preferences. Send destinations always come from the timeline.
class Control extends ChangeNotifier {
  new(this.user, this.store, {this.session}) {
    _readStore();
    if (session != null) {
      _live[session!] = this;
      if (store != null && !_invalid) unawaited(_carryForwardFlags(store!));
      _schedule();
      if (kIsWeb && store != null) {
        _events = preferenceChanges(_prefix(user))
            .listen((_) => unawaited(_refresh()));
      }
    }
  }
  static final Set<String> _networkKeys = NetworkOption.values
      .map((v) => v.name)
      .toSet();

  // Claim the old device-wide preferences once, for the current login.
  // Never overwrite an explicit setting or delete the only copy on failure.
  Future<void> _carryForwardFlags(SharedPreferences prefs) async {
    final legacy = {
      for (final key in _legacyFlags.keys)
        if (prefs.get(key) case final bool value) key: value,
    };
    if (legacy.isEmpty) return;
    final global = _values.putIfAbsent("global", () => {});
    for (final entry in legacy.entries) {
      global.putIfAbsent(_legacyFlags[entry.key]!, () => entry.value);
    }
    try {
      if (await prefs.setString(_key("global"), jsonEncode(global))) {
        for (final key in legacy.keys) {
          await prefs.remove(key);
        }
      }
    } on Object {
      // Retry migration at next sign-in.
    }
  }

  int appearanceRevision = 0;
  int inboxRevision = 0;
  int localRoomsRevision = 0;
  int localTimelineRevision = 0;
  StreamSubscription<void>? _events;
  Future<void> _refresh() async {
    try {
      await store!.reload();
      if (_disposed) return;
      _values.clear();
      _invalid = false;
      _readStore();
    } on Object {
      _invalid = true;
    }
    if (_disposed) return;
    appearanceRevision++;
    inboxRevision++;
    localRoomsRevision++;
    localTimelineRevision++;
    _schedule();
    notifyListeners();
    await updatePresence();
  }

  final String user;
  final SharedPreferences? store;
  final LoomSession? session;
  final _values = <String, Map<String, Object>>{};
  final _rooms = <String, String>{};
  final _services = <String, String>{};
  final attempts = <String, ({DateTime at, String result})>{};
  DateTime? lastSync;
  bool _invalid = false;
  Timer? _timer;
  bool _disposed = false;
  static final _live = Expando<Control>();
  static Future<Control> forSession(LoomSession session) async {
    final current = _live[session];
    if (current != null && !current._disposed) return current;
    return await load(session.userId());
  }

  static Future<Control> load(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    return Control(userId, prefs);
  }

  String _key(String scope) => "${_prefix(user)}$scope";
  void _readStore() {
    final prefix = _prefix(user);
    for (final key in store?.getKeys() ?? const <String>{}) {
      if (!key.startsWith(prefix)) continue;
      try {
        final data = (jsonDecode(store!.getString(key)!) as Map)
            .cast<String, Object>();
        final scope = key.substring(prefix.length);
        if (scope == "registry") {
          for (final entry in data.entries) {
            final pair = (entry.value as List).cast<String>();
            _services[entry.key] = pair.first;
            _rooms[entry.key] = pair.last;
          }
        } else {
          _values[scope] = Map.of(data);
        }
      } on Object {
        _invalid = true;
      }
    }
  }

  void observe(RoomSummary room) {
    final n = networkOf(room.network).name;
    _services[room.id] = n;
    final id = room.bridgeAccount;
    _rooms[room.id] = id != null
        ? "account:$n:$id"
        : n == "matrix"
        ? "account:matrix:home"
        : "";
  }

  void updateRooms(Iterable<RoomSummary> rooms) {
    var changed = false;
    for (final room in rooms) {
      final previous = _rooms[room.id];
      final service = _services[room.id];
      observe(room);
      if (previous != _rooms[room.id] || service != _services[room.id]) {
        changed = true;
      }
    }
    if (changed) {
      unawaited(
        store?.setString(
          _key("registry"),
          jsonEncode({
            for (final id in _rooms.keys) id: [_services[id], _rooms[id]],
          }),
        ),
      );
    }
  }

  bool knows(String id) => _rooms.containsKey(id);
  String? service(String id) => _services[id];
  String? detected(String id) =>
      _rooms[id]?.isEmpty ?? true ? null : _rooms[id];
  String? assigned(String id) => local("assignment", roomScope(id)) as String?;
  String? account(String id) {
    if (id.startsWith("local:")) {
      final end = id.indexOf(":", 6);
      return end < 0 ? id : id.substring(0, end);
    }
    final auto = detected(id);
    final manual = assigned(id);
    if (auto != null && manual != null && auto != manual) return null;
    return auto ??
        (manual != null && manual.startsWith("account:${service(id)}:")
            ? manual
            : null);
  }

  /// Scope resolution is independent of transport. Room preferences inherit
  /// the service vocabulary even when an account has no custom name yet.
  Network? scopeNetwork(String? scope) {
    if (scope == null) return null;
    if (scope.startsWith("room:")) {
      final id = scope.substring(5);
      final serviceName = service(id);
      if (serviceName != null) return Network.values.asNameMap()[serviceName];
      return scopeNetwork(account(id));
    }
    if (scope.startsWith("account:") || scope.startsWith("local:")) {
      return Network.values.asNameMap()[scope.split(":")[1]];
    }
    return null;
  }

  Iterable<String> get mutedAppleRooms {
    final prefix = roomScope("$localApple:");
    return _values.keys
        .where(
          (scope) => scope.startsWith(prefix) && local("muted", scope) == true,
        )
        .map((scope) => scope.substring(prefix.length))
        .where((hash) => RegExp(r"^[a-f0-9]{64}$").hasMatch(hash));
  }

  Iterable<String> get savedAccounts => _values.keys.where(
    (k) => k.startsWith("account:") && _values[k]!.isNotEmpty,
  );
  Object? local(String key, String? scope) => _values[scope ?? "global"]?[key];
  T value<T>(String key, T fallback, {String? scope}) {
    // Carry forward an older service-wide preference only as the default.
    // Each account or chat can then override it independently.
    final v = local(key, scope);
    if (v is T) return v;
    if (scope != null && scope.startsWith("room:")) {
      final owner = account(scope.substring(5));
      if (owner != null) {
        final item = local(key, owner);
        if (item is T) return item;
      }
    }
    final global = local(key, null);
    if (global is T) return global;
    // Before per-account settings, these booleans were stored by service.
    // Read them only when no global, account or room override exists.
    if (_networkKeys.contains(key)) {
      final service = scopeNetwork(scope);
      if (service != null) {
        final old = store?.get("network.$user.${service.name}.$key");
        if (old is T) return old;
      }
    }
    return fallback;
  }

  String label(String id, String fallback) =>
      value("name", fallback, scope: roomScope(id));
  String? icon(String id) => local("iconData", account(id)) as String?;
  Future<void> set(String key, Object? value, {String? scope}) async {
    final s = scope ?? "global";
    final items = _values.putIfAbsent(s, () => {});
    if (value == null) {
      items.remove(key);
    } else {
      items[key] = value;
    }
    if (items.isEmpty) _values.remove(s);
    if (const {"iconData", "assignment", "colour", "icon"}.contains(key)) {
      appearanceRevision++;
    }
    if (key == "assignment" || key == "inAll") inboxRevision++;
    if (s.startsWith("room:local:")) {
      if (key.startsWith("hidden.")) localTimelineRevision++;
      if (key.startsWith("hidden.") ||
          const {
            "readThrough",
            "markedUnread",
            "favourite",
            "archived",
            "archiveThrough",
            "muted",
            "lowPriority",
          }.contains(key)) {
        localRoomsRevision++;
      }
    }
    final write = items.isEmpty
        ? store?.remove(_key(s))
        : store?.setString(_key(s), jsonEncode(items));
    // A receipt watermark only guards future automatic sends. Updating it
    // should not redraw the inbox or restart local timeline subscriptions.
    if (!_disposed && key != "cleared") notifyListeners();
    if (await write == false) {
      throw StateError("Could not save this device preference");
    }
  }

  int get _now => DateTime.now().millisecondsSinceEpoch;
  int until(String? scope) => (local("ghost", scope) as int?) ?? 0;
  bool active(String? scope) => until(scope) > _now;
  Iterable<String> get rules => _values.keys.where(active);
  String ruleTitle(String key) {
    if (key == "global") return "This device";
    if (key == localApple) return "Local iMessage";
    if (key.startsWith("account:")) {
      return value("name", key.split(":")[1], scope: key);
    }
    return "${key.startsWith("swipe:") ? "Swipe" : "Chat"} · ${key.substring(key.indexOf(":") + 1)}";
  }

  bool get anyGhost => _invalid || _values.keys.any(active);
  bool get valid => !_invalid;
  Iterable<String> _scopes(String id) sync* {
    yield "global";
    yield roomScope(id);
    yield "swipe:$id";
    final owner = account(id);
    if (owner != null) {
      yield owner;
    } else {
      final n = service(id);
      for (final key in _values.keys) {
        if (key.startsWith(n == null ? "account:" : "account:$n:")) yield key;
      }
    }
  }

  bool protected(String id) => _invalid || _scopes(id).any(active);
  bool rowEnabled(List<String> ids) =>
      ids.isNotEmpty && ids.every((id) => active("swipe:$id"));
  static const forever = 8640000000000000;
  Future<void> toggleRow(List<String> ids) async {
    final end = rowEnabled(ids) ? 0 : forever;
    await Future.wait([for (final id in ids) ghost("swipe:$id", end)]);
  }

  Future<void> ghost(String? scope, int end) async {
    final s = scope ?? "global";
    final fields = _values.putIfAbsent(s, () => {});
    fields["boundary"] = end == 0 ? _now : end;
    final saved = set("ghost", end, scope: s);
    _schedule();
    await saved;
    await updatePresence();
  }

  bool get hasBoundaries =>
      _values.values.any((v) => v.containsKey("boundary"));
  bool hasBoundary(String id) =>
      _scopes(id).any((s) => local("boundary", s) != null);
  bool allowAutomatic(String room, DateTime? incoming, {String? eventId}) {
    final scope = roomScope(room);
    final previous = local("suppressed", scope);
    if (protected(room)) {
      if (eventId != null && eventId != previous) {
        final data = _values.putIfAbsent(scope, () => {});
        data["suppressed"] = eventId;
        unawaited(store?.setString(_key(scope), jsonEncode(data)));
      }
      return false;
    }
    if (eventId != null && eventId == previous) return false;
    final latest = (local("cleared", roomScope(room)) as int?) ?? 0;
    for (final s in _scopes(room)) {
      final b = (local("boundary", s) as int?) ?? 0;
      if (b > latest &&
          (incoming == null || incoming.millisecondsSinceEpoch <= b)) {
        return false;
      }
    }
    return true;
  }

  Future<void> updatePresence() async {
    final Object? live = session;
    if (live is PresenceControl) {
      try {
        await live.setGhostPresence(offline: anyGhost);
      } on Object {
        // The next sync will apply the saved policy.
      }
    }
  }

  void _schedule() {
    _timer?.cancel();
    final now = _now;
    final ends =
        _values.keys.map(until).where((t) => t > now && t < forever).toList()
          ..sort();
    if (ends.isEmpty) return;
    _timer = Timer(Duration(milliseconds: ends.first - now + 1), () {
      if (_disposed) return;
      notifyListeners();
      unawaited(updatePresence());
      _schedule();
    });
  }

  void record(String id, String result) {
    attempts[id] = (at: DateTime.now(), result: result);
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
