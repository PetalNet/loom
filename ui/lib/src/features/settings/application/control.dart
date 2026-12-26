import "dart:async";
import "dart:convert";

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart";
import "package:hooks_riverpod/legacy.dart";
import "package:shared_preferences/shared_preferences.dart";

import "../../../shared/storage.dart";
import "../../ghost/ghost_store.dart";
import "../../inbox/data/room_list.dart";
import "../../openbubbles/application/contacts.dart";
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

/// Prefix of a [Control.mark] that is a [MatrixApp]'s own mark, by name.
const appMark = "app:";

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
          final IList<RoomSummary>? rooms = next.value;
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
  final SharedPreferences store = await SharedPreferences.getInstance();
  for (final String key in store.getKeys().where(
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

/// What a room's bridge reaches: a [Network] by name and, for one Loom
/// doesn't know, what its bridge calls it. Two such bridges with different
/// names have nothing in common.
typedef _Reach = (String service, String? name);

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
    final Map<String, bool> legacy = {
      for (final key in _legacyFlags.keys)
        if (prefs.get(key) case final bool value) key: value,
    };
    if (legacy.isEmpty) return;
    final Map<String, Object> global = _values.putIfAbsent("global", () => {});
    for (final MapEntry<String, bool> entry in legacy.entries) {
      global.putIfAbsent(_legacyFlags[entry.key]!, () => entry.value);
    }
    try {
      if (await prefs.setString(_key("global"), jsonEncode(global))) {
        for (final String key in legacy.keys) {
          await prefs.remove(key);
        }
      }
    } on Object {
      // Retry migration at next sign-in.
    }
  }

  int appearanceRevision = 0;
  int inboxRevision = 0;
  StreamSubscription<void>? _events;
  Future<void> _refresh() async {
    try {
      await reloadPrefs(store!);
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
    notifyListeners();
  }

  final String user;
  final SharedPreferences? store;
  final LoomSession? session;
  final _values = <String, Map<String, Object>>{};
  final _rooms = <String, String>{};
  final _services = <String, String>{};

  /// What each room's own bridge calls its network, and the mark it gives it.
  final _bridges = <String, ({String? name, String? icon})>{};

  /// The app the other person in a Matrix direct chat is known to use (#434).
  final _apps = <String, MatrixApp>{};

  /// Who runs each bridged room's bridge, and Beeper's name for that bridge
  /// when the room's account gives it.
  final _hosts = <String, ({String host, String? bridge})>{};

  /// What more than one bridge reaches (#43).
  var _shared = const <_Reach>{};

  /// Where two bridges with one host reach the same (two self-hosted
  /// bridges): only the bridge's own name tells them apart.
  var _named = const <(_Reach, String host)>{};

  /// The rooms of the last room list.
  var _present = const <String>{};
  final attempts = <String, ({DateTime at, String result})>{};
  DateTime? lastSync;
  bool _invalid = false;
  bool _disposed = false;
  static final _live = Expando<Control>();
  static Future<Control> forSession(LoomSession session) async {
    final Control? current = _live[session];
    if (current != null && !current._disposed) return current;
    return await load(session.userId());
  }

  static Future<Control> load(String userId) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await reloadPrefs(prefs);
    return Control(userId, prefs);
  }

  String _key(String scope) => "${_prefix(user)}$scope";
  void _readStore() {
    final String prefix = _prefix(user);
    for (final String key in store?.getKeys() ?? const <String>{}) {
      if (!key.startsWith(prefix)) continue;
      try {
        final Map<String, Object> data =
            (jsonDecode(store!.getString(key)!) as Map).cast<String, Object>();
        final String scope = key.substring(prefix.length);
        if (scope == "registry") {
          for (final MapEntry<String, Object> entry in data.entries) {
            final List<String> pair = (entry.value as List).cast<String>();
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
    if (isLocalRoom(room.id)) return _observeLocal(room);
    // A bridge bot's chat says which bridge its bot is, but is with no login.
    final String? id = room.isBridgeBot && _loginless(room.bridgeAccount)
        ? null
        : room.bridgeAccount;
    // A bridge bot's management chat is a Matrix chat with the bot, whatever
    // network the bot bridges: it belongs to the Matrix account, not to an
    // account on that network waiting to be assigned.
    final String n = room.isBridgeBot && id == null
        ? Network.matrix.name
        : networkOf(room.network).name;
    _services[room.id] = n;
    // Any member of a room can say it is bridged and choose the name and the
    // icon. They are repeated only when the core vouches that one of this
    // account's own bridges gave them, as in the chat's lock (#414).
    _bridges[room.id] = hostLabel(room.bridgeHost) == null
        ? (name: null, icon: null)
        : (name: room.bridgeName, icon: room.bridgeIcon);
    switch (matrixAppOf(room)) {
      case final MatrixApp app?:
        _apps[room.id] = app;
      case null:
        _apps.remove(room.id);
    }
    switch (room.bridgeHost) {
      case final String host? when !room.isBridgeBot:
        _hosts[room.id] = (host: host, bridge: bridgeOf(id));
      case _:
        _hosts.remove(room.id);
    }
    final String? before = _rooms[room.id];
    final String scope = _rooms[room.id] = id != null
        ? "account:$n:$id"
        : n == "matrix"
        ? "account:matrix:home"
        : "";
    // Any member can claim a login on one network and then on another, so
    // only a room the core vouches for says that an account was renamed. What
    // was saved while its bridge was unknown moves then too, whenever that is.
    // The login's own bridge saying so is enough, whoever runs it.
    if (id != null &&
        (hostLabel(room.bridgeHost) != null ||
            room.loginNetwork != null &&
                networkOf(room.loginNetwork!).name == n)) {
      for (final from in {?before, "account:${Network.bridge.name}:$id"}) {
        if (from != scope &&
            from.startsWith("account:") &&
            from.endsWith(":$id")) {
          _renameAccount(from, scope);
        }
      }
    }
    _followAccount(room.id);
  }

  void _observeLocal(RoomSummary room) {
    _services[room.id] = networkOf(room.network).name;
    _rooms[room.id] = localApple;
    _addresses[room.id] = (
      own: switch (room.bridgeAccount) {
        final String pair => (jsonDecode(pair) as List).last as String,
        null => null,
      },
      peer: room.isDirect ? room.dmIdentifiers.firstOrNull : null,
    );
  }

  /// Who the chats of this device's own iMessage are between.
  final _addresses = <String, ({String? own, String? peer})>{};
  String? ownAddress(String id) => _addresses[id]?.own;
  String? peerAddress(String id) => _addresses[id]?.peer;

  /// Whether the last room list had [id].
  bool present(String id) => _present.contains(id);

  /// A chat assigned by hand to an account that was renamed (see
  /// [_renameAccount]) follows it to the new name.
  void _followAccount(String id) {
    final String? n = _services[id];
    final String? manual = assigned(id);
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
    final Map<String, Object>? old = _values.remove(from);
    if (old == null) return;
    _values[to] = {...old, ...?_values[to]};
    _moved = true;
    _save(to);
    _save(from);
  }

  /// A rename since the last redraw.
  bool _moved = false;

  void _save(String scope) {
    final Map<String, Object>? items = _values[scope];
    unawaited(
      items == null || items.isEmpty
          ? store?.remove(_key(scope))
          : store?.setString(_key(scope), jsonEncode(items)),
    );
  }

  /// Whether [account], a room's `bridgeAccount`, is a bridge's name alone.
  static bool _loginless(String? account) {
    if (account == null) return false;
    try {
      return (jsonDecode(account) as List).length == 1;
    } on Object {
      return false;
    }
  }

  /// Takes the whole room list: a room missing from it has been left.
  void updateRooms(Iterable<RoomSummary> rooms) {
    var changed = false;
    var redraw = false;
    final present = <String>{};
    for (final room in rooms) {
      present.add(room.id);
      final String? previous = _rooms[room.id];
      final String? service = _services[room.id];
      final ({String? icon, String? name}) bridge =
          _bridges[room.id] ?? (name: null, icon: null);
      final MatrixApp? app = _apps[room.id];
      observe(room);
      if (networkOf(room.network).generic && bridge != _bridges[room.id]) {
        redraw = true;
      }
      if (app != _apps[room.id]) redraw = true;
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
    _present = present;
    if (present.any(isLocalRoom)) {
      final List<String> muted = [
        for (final room in rooms)
          if (room.muted) ?localRoomHash(room.id),
      ]..sort();
      if (!listEquals(muted, _mutedApple)) {
        _mutedApple = muted;
        redraw = true;
      }
    }
    // A bridge that was removed takes its rooms with it; they must stop
    // counting, or the bridge that is left keeps its "· Beeper" for good.
    _hosts.removeWhere((id, _) => !present.contains(id));
    _apps.removeWhere((id, _) => !present.contains(id));
    // Per network, per host: the bridge names seen there.
    final hosts = <_Reach, Map<String, Set<String>>>{};
    for (final MapEntry(:key, :value) in _hosts.entries) {
      if (_reach(key) case final reach?) {
        final Set<String> names = (hosts[reach] ??= {})[value.host] ??= {};
        if (value.bridge case final name?) names.add(name);
      }
    }
    final Set<(_Reach, String)> named = {
      for (final MapEntry(key: reach, value: by) in hosts.entries)
        for (final MapEntry(key: host, value: names) in by.entries)
          if (names.length > 1) (reach, host),
    };
    final Set<_Reach> shared = {
      for (final MapEntry(:key, :value) in hosts.entries)
        if (value.length > 1 || named.any((n) => n.$1 == key)) key,
    };
    if (!setEquals(shared, _shared) || !setEquals(named, _named)) {
      _shared = shared;
      _named = named;
      redraw = true;
    }
    if (_moved) inboxRevision++;
    if (redraw || _moved) {
      _moved = false;
      appearanceRevision++;
      notifyListeners();
    }
  }

  /// What a room's bridge reaches, or null when neither Loom nor the bridge
  /// can say: such a bridge is not known to share a network with any other.
  _Reach? _reach(String id) {
    final String? service = _services[id];
    if (service == null) return null;
    if (service != Network.bridge.name) return (service, null);
    final String? name = _bridges[id]?.name;
    return name == null ? null : (service, name);
  }

  /// [label] for a room, with who runs its bridge when another bridge
  /// reaches the same network: two "Google Messages" would look alike (#43).
  /// Nothing to name stays nothing: a notification asks only for a name that
  /// was chosen.
  String _hosted(String id, String label) => switch (_by(id)) {
    final String by? when label.isNotEmpty => "$label · $by",
    _ => label,
  };

  /// Who runs a room's bridge ("Self-hosted"), only when another bridge
  /// reaches the same network; with the bridge's own name, "Self-hosted
  /// (sh-gmessages2)", when that other bridge has the same host.
  String? _by(String id) {
    final _Reach? reach = _reach(id);
    final ({String? bridge, String host})? bridge = _hosts[id];
    if (reach == null || bridge == null || !_shared.contains(reach)) {
      return null;
    }
    final String? by = hostLabel(bridge.host);
    return by != null &&
            bridge.bridge != null &&
            _named.contains((reach, bridge.host))
        ? "$by (${bridge.bridge})"
        : by;
  }

  /// An account's name: the one chosen for it, else its network, with who
  /// runs the bridge when two bridges reach that network.
  String scopeName(String scope, Network network) {
    final String label = scopeNetworkLabel(scope, network);
    return value("name", switch (scopeHost(scope, network)) {
      final String by? => "$label · $by",
      null => label,
    }, scope: scope);
  }

  /// The network of an account, whatever name was chosen for it: [network],
  /// or its bridge's own name when that is one Loom doesn't know.
  String scopeNetworkLabel(String scope, Network network) => bridgesLabel(
    network,
    _present.where((id) => _bridges[id]?.name != null && account(id) == scope),
  );

  /// What [rooms], all on [network], call it: its name, or for a bridge Loom
  /// doesn't know the one name they all give it.
  String bridgesLabel(Network network, Iterable<String> rooms) {
    if (network != Network.bridge) return network.label;
    final Set<String?> names = {for (final id in rooms) _bridges[id]?.name};
    return (names.length == 1 ? names.single : null) ?? network.label;
  }

  /// Who runs an account's bridge, as [_by] words it, only when two bridges
  /// reach [network].
  String? scopeHost(String scope, Network network) =>
      _shared.any((reach) => reach.$1 == network.name)
      ? _hosts.keys
            .where((id) => account(id) == scope)
            .map(_by)
            .nonNulls
            .firstOrNull
      : null;

  /// Whether Beeper hosts a room's bridge while another bridge reaches the
  /// same network (#427): the room's mark then carries Beeper's own. Like
  /// [_by], it rests only on the core's `bridgeHost`, never on a name.
  bool beeperHosted(String id) =>
      _hosts[id]?.host == "beeper" && _shared.contains(_reach(id));

  /// [beeperHosted] for an account: whether its chats come through a bridge
  /// Beeper hosts.
  bool scopeBeeperHosted(String scope) =>
      _hosts.keys.any((id) => beeperHosted(id) && account(id) == scope);

  bool knows(String id) => _rooms.containsKey(id);
  String? service(String id) => _services[id];
  String? detected(String id) =>
      _rooms[id]?.isEmpty ?? true ? null : _rooms[id];
  String? assigned(String id) => local("assignment", roomScope(id)) as String?;
  String? account(String id) {
    if (isLocalRoom(id)) return localApple;
    final String? auto = detected(id);
    final String? manual = assigned(id);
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
      final String id = scope.substring(5);
      final String? serviceName = service(id);
      if (serviceName != null) return Network.values.asNameMap()[serviceName];
      return scopeNetwork(account(id));
    }
    if (scope.startsWith("account:") || scope.startsWith("local:")) {
      return Network.values.asNameMap()[scope.split(":")[1]];
    }
    return null;
  }

  /// What Android's own iMessage notifications know the muted chats by. Null
  /// until the chats are here, and with them which are muted.
  List<String>? get mutedAppleRooms => _mutedApple;
  List<String>? _mutedApple;

  /// The settings kept here for the chats of this device's own networks.
  Iterable<(String, Map<String, Object>)> get localRooms => [
    for (final MapEntry(:key, :value) in _values.entries)
      if (key.startsWith("room:") && isLocalRoom(key.substring(5)))
        (key.substring(5), value),
  ];

  Iterable<String> get savedAccounts => _values.keys.where(
    (k) => k.startsWith("account:") && _values[k]!.isNotEmpty,
  );
  Object? local(String key, String? scope) => _values[scope ?? "global"]?[key];

  /// Where [value] finds [key] for an account or chat [scope].
  SettingSource source(String key, String scope) {
    if (local(key, scope) != null) return SettingSource.here;
    if (scope.startsWith("room:")) {
      final String? owner = account(scope.substring(5));
      if (owner != null && local(key, owner) != null) {
        return SettingSource.account;
      }
    }
    return SettingSource.app;
  }

  T value<T extends Object>(String key, T fallback, {String? scope}) {
    // Carry forward an older service-wide preference only as the default.
    // Each account or chat can then override it independently.
    final Object? v = local(key, scope);
    if (v is T) return v;
    if (scope != null && scope.startsWith("room:")) {
      final String? owner = account(scope.substring(5));
      if (owner != null) {
        final Object? item = local(key, owner);
        if (item is T) return item;
      }
    }
    final Object? global = local(key, null);
    if (global is T) return global;
    // Before per-account settings, these booleans were stored by service.
    // Read them only when no global, account or room override exists.
    if (_networkKeys.contains(key)) {
      final Network? service = scopeNetwork(scope);
      if (service != null) {
        final Object? old = store?.get("network.$user.${service.name}.$key");
        if (old is T) return old;
      }
    }
    return fallback;
  }

  /// What a room's network chip says: the name chosen for its account, else
  /// the app its person is known to use (#434), else [accountLabel].
  String label(String id, String fallback) => value(
    "name",
    _apps[id]?.label ?? networkLabel(id, fallback),
    scope: roomScope(id),
  );

  /// The name of the account a room belongs to. A Matrix chat with someone
  /// on Beeper is still in the Matrix account.
  String accountLabel(String id, String fallback) =>
      value("name", networkLabel(id, fallback), scope: roomScope(id));

  /// A room's network, whatever name was chosen for its account. A bridge
  /// Loom doesn't know goes by its own name, not "Bridge".
  String networkLabel(String id, String fallback) => _hosted(
    id,
    fallback == Network.bridge.label
        ? _bridges[id]?.name ?? fallback
        : fallback,
  );
  String? icon(String id) => local("iconData", account(id)) as String?;

  /// What a room's network badge shows, for `customMark`: the icon chosen
  /// for its account, else the bridge's own when Loom has no logo for it,
  /// else the mark of the app its person is known to use.
  String mark(String id) =>
      icon(id) ??
      _bridgeMark(id) ??
      switch (_apps[id]) {
        final MatrixApp app? => "$appMark${app.name}",
        null => "",
      };

  /// [mark] for an account or room [scope].
  String scopeMark(String scope) {
    final String chosen = value("iconData", "", scope: scope);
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
    final String? icon = _bridges[id]?.icon;
    if (icon == null) return null;
    final Network? net = Network.values.asNameMap()[_services[id]];
    return net != null && net.generic ? "$mediaMark$icon" : null;
  }

  Future<void> set(String key, Object? value, {String? scope}) async {
    final String s = scope ?? "global";
    final Map<String, Object> items = _values.putIfAbsent(s, () => {});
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
    final Future<bool>? write = items.isEmpty
        ? store?.remove(_key(s))
        : store?.setString(_key(s), jsonEncode(items));
    if (!_disposed) notifyListeners();
    if (await write == false) {
      throw StateError("Could not save this device preference");
    }
  }

  /// Forgets every setting of [scope].
  Future<void> clear(String scope) async {
    if (_values.remove(scope) == null) return;
    if (!_disposed) notifyListeners();
    if (await store?.remove(_key(scope)) == false) {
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
