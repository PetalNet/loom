import "dart:async";
import "dart:convert";

import "package:flutter/foundation.dart";
import "package:hooks_riverpod/legacy.dart";
import "package:shared_preferences/shared_preferences.dart";

import "../../../shared/storage.dart";
import "../../ghost/ghost_store.dart";
import "../../inbox/data/room_list.dart";
import "../../session/application/account.dart";
import "../../session/application/sync.dart";
import "../../session/domain/session.dart";
import "../data/control_events.dart"
    if (dart.library.js_interop) "../data/control_events_web.dart";
import "preferences.dart";

String roomScope(String roomId) => "room:$roomId";
String _prefix(String user) =>
    "loom.controls.${base64Url.encode(utf8.encode(user))}.";
const localApple = "local:imessage";

/// Prefixes icon data that is a media source rather than a chosen icon.
const mediaMark = "media:";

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
        k == ghostKey(userId) ||
        k.startsWith("network.$userId."),
  )) {
    await store.remove(key);
  }
}

/// Where a chat account or chat gets a setting: its own value, the value of
/// the chat's account, or the app-wide setting.
enum SettingSource { here, account, app }

/// Room assignments only select preferences. Send destinations always come from the timeline.
class Control extends ChangeNotifier {
  new(this.user, this.store, {this.session}) {
    // Ghost Mode lives in its own store; strip the old rules first so a
    // later write here can never resurrect them.
    if (store != null) migrateLegacyGhost(store!, user);
    _readStore();
    if (session != null) {
      _live[session!] = this;
      if (store != null && !_invalid) unawaited(_carryForwardFlags(store!));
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
    notifyListeners();
  }

  final String user;
  final SharedPreferences? store;
  final LoomSession? session;
  final _values = <String, Map<String, Object>>{};
  final _rooms = <String, String>{};
  final _services = <String, String>{};
  final _bridges = <String, ({String? name, String? icon})>{};
  final _hosts = <String, String>{};

  /// Networks more than one bridge reaches (#43), by [Network] name.
  var _shared = const <String>{};
  final attempts = <String, ({DateTime at, String result})>{};
  DateTime? lastSync;
  bool _invalid = false;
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
    _bridges[room.id] = (name: room.bridgeName, icon: room.bridgeIcon);
    switch (room.bridgeHost) {
      case final host? when !room.isBridgeBot:
        _hosts[room.id] = host;
      case _:
        _hosts.remove(room.id);
    }
    final id = room.bridgeAccount;
    final before = _rooms[room.id];
    final scope = _rooms[room.id] = id != null
        ? "account:$n:$id"
        : n == "matrix"
        ? "account:matrix:home"
        : "";
    if (id != null &&
        before != null &&
        before != scope &&
        before.startsWith("account:") &&
        before.endsWith(":$id")) {
      _renameAccount(before, scope);
    }
    _followAccount(room.id);
  }

  /// A chat assigned by hand to an account that was renamed (see
  /// [_renameAccount]) follows it to the new name.
  void _followAccount(String id) {
    final n = _services[id];
    final manual = assigned(id);
    if (n == null ||
        manual == null ||
        !manual.startsWith("account:") ||
        manual.startsWith("account:$n:") ||
        _values.containsKey(manual) ||
        _rooms.containsValue(manual)) {
      return;
    }
    final moved = "account:$n:${manual.split(":").skip(2).join(":")}";
    if (_values.containsKey(moved) || _rooms.containsValue(moved)) {
      _values[roomScope(id)]!["assignment"] = moved;
      _moved = true;
      _save(roomScope(id));
    }
  }

  /// Loom learned which network a bridge is (a "Bridge" became Zalo, say),
  /// which renames its account's scope. The name, icon and settings chosen
  /// for the account move with it; anything already saved under the new
  /// name wins.
  void _renameAccount(String from, String to) {
    final old = _values.remove(from);
    if (old == null) return;
    _values[to] = {...old, ...?_values[to]};
    _moved = true;
    _save(to);
    _save(from);
  }

  /// A rename since the last redraw.
  bool _moved = false;

  void _save(String scope) {
    final items = _values[scope];
    unawaited(
      items == null || items.isEmpty
          ? store?.remove(_key(scope))
          : store?.setString(_key(scope), jsonEncode(items)),
    );
  }

  void updateRooms(Iterable<RoomSummary> rooms) {
    var changed = false;
    var redraw = false;
    for (final room in rooms) {
      final previous = _rooms[room.id];
      final service = _services[room.id];
      final bridge = _bridges[room.id] ?? (name: null, icon: null);
      observe(room);
      if (networkOf(room.network).generic && bridge != _bridges[room.id]) {
        redraw = true;
      }
      if (previous != _rooms[room.id] || service != _services[room.id]) {
        changed = true;
      }
    }
    // Whichever order the chats came in.
    if (changed) rooms.map((r) => r.id).forEach(_followAccount);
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
    final hosts = <String, Set<String>>{};
    for (final MapEntry(:key, :value) in _hosts.entries) {
      if (_services[key] case final service?) {
        (hosts[service] ??= {}).add(value);
      }
    }
    final shared = {
      for (final MapEntry(:key, :value) in hosts.entries)
        if (value.length > 1) key,
    };
    if (!setEquals(shared, _shared)) {
      _shared = shared;
      redraw = true;
    }
    if (_moved) inboxRevision++;
    if (redraw || _moved) {
      _moved = false;
      appearanceRevision++;
      notifyListeners();
    }
  }

  /// [label] for a room, with who runs its bridge when another bridge
  /// reaches the same network: two "Google Messages" would look alike (#43).
  String _hosted(String id, String label) =>
      _shared.contains(_services[id]) ? hostedLabel(label, _hosts[id]) : label;

  /// An account's name: the one chosen for it, else its network, with who
  /// runs the bridge when two bridges reach that network.
  String scopeName(String scope, Network network) => value(
    "name",
    hostedLabel(network.label, scopeHost(scope, network)),
    scope: scope,
  );

  /// Who runs an account's bridge, only when two bridges reach [network].
  String? scopeHost(String scope, Network network) =>
      _shared.contains(network.name)
      ? _hosts.keys
            .where((id) => account(id) == scope)
            .map((id) => _hosts[id])
            .firstOrNull
      : null;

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

  /// Where [value] finds [key] for an account or chat [scope].
  SettingSource source(String key, String scope) {
    if (local(key, scope) != null) return SettingSource.here;
    if (scope.startsWith("room:")) {
      final owner = account(scope.substring(5));
      if (owner != null && local(key, owner) != null) {
        return SettingSource.account;
      }
    }
    return SettingSource.app;
  }

  T value<T extends Object>(String key, T fallback, {String? scope}) {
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

  /// A bridge Loom doesn't know goes by its own name, not "Bridge".
  String label(String id, String fallback) => value(
    "name",
    fallback == Network.bridge.label
        ? _bridges[id]?.name ?? fallback
        : _hosted(id, fallback),
    scope: roomScope(id),
  );
  String? icon(String id) => local("iconData", account(id)) as String?;

  /// What a room's network badge shows, for `customMark`: the icon chosen
  /// for its account, else the bridge's own when Loom has no logo for it.
  String mark(String id) => icon(id) ?? _bridgeMark(id) ?? "";

  /// [mark] for an account or room [scope].
  String scopeMark(String scope) {
    final chosen = value("iconData", "", scope: scope);
    if (chosen.isNotEmpty) return chosen;
    if (scope.startsWith("room:")) return _bridgeMark(scope.substring(5)) ?? "";
    return _bridges.keys
            .where((id) => account(id) == scope)
            .map(_bridgeMark)
            .nonNulls
            .firstOrNull ??
        "";
  }

  String? _bridgeMark(String id) {
    final icon = _bridges[id]?.icon;
    if (icon == null) return null;
    final net = Network.values.asNameMap()[_services[id]];
    return net != null && net.generic ? "$mediaMark$icon" : null;
  }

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
    if (!_disposed) notifyListeners();
    if (await write == false) {
      throw StateError("Could not save this device preference");
    }
  }

  bool get valid => !_invalid;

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
    super.dispose();
  }
}
