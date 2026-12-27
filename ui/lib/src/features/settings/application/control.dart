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

/// Holds the bridge bots the person added, by room ([Control.addedBots]).
const _botScope = "bridge-bots";

/// Prefixes icon data that is a media source rather than a chosen icon.
const mediaMark = "media:";

/// Prefix of a [Control.mark] that is a [MatrixApp]'s own mark, by name.
const appMark = "app:";

/// Global setting key for Olm-encrypted Loom client discovery (#434).
const loomDiscoveryKey = "loomDiscovery";

/// Who this account negotiates Loom client discovery with.
enum LoomDiscovery {
  verified(
    "Verified people",
    "Encrypted direct chats with verified people.",
    "Only negotiate in encrypted direct chats with people you’ve verified.",
  ),
  direct(
    "Direct chats",
    "Joined encrypted Matrix direct chats.",
    "Automatically negotiate in joined encrypted Matrix direct chats. Never in public rooms, groups, or unencrypted chats.",
  ),
  off(
    "Off",
    "Never send or answer discovery messages.",
    "Never send or answer Loom discovery messages. Matrix chats stay plain Matrix.",
  );

  const new(this.label, this.shortDetail, this.detail);

  final String label;
  final String shortDetail;
  final String detail;

  static LoomDiscovery parse(String? raw) => switch (raw) {
    "off" => LoomDiscovery.off,
    "direct" => LoomDiscovery.direct,
    _ => LoomDiscovery.verified,
  };
}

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
/// the chat's account, one saved for its whole network before accounts had
/// their own, or the app-wide setting.
enum SettingSource { here, account, network, app }

const _alerts = "notifications";

/// Beside the values of an account or chat: what its network's old alerts
/// setting means for it is settled, so that one no longer applies. It is
/// [_carried] while the value is the one that came from there, and true once
/// somebody chose for the account.
const _alertsSettled = "notifications.settled";
const _carried = "network";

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
      _syncDiscovery();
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
    _syncDiscovery();
    appearanceRevision++;
    inboxRevision++;
    notifyListeners();
  }

  /// Who this account runs Loom client discovery with (#434).
  LoomDiscovery get loomDiscovery => LoomDiscovery.parse(
    value<String>(loomDiscoveryKey, LoomDiscovery.verified.name),
  );

  void _syncDiscovery() {
    if (session case final ClientDiscovery discovery) {
      unawaited(
        discovery.setLoomDiscovery(loomDiscovery.name).catchError((Object _) {
          // Keeps the core's last applied mode until the next change.
        }),
      );
    }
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
  /// name wins. Only a choice does: alerts carried over from a whole network
  /// give way to what somebody chose, under either name.
  void _renameAccount(String from, String to) {
    final Map<String, Object>? old = _values.remove(from);
    if (old == null) return;
    final Map<String, Object> now = _values[to] ?? const {};
    bool chosen(Map<String, Object> v) =>
        v[_alertsSettled] != _carried &&
        (v.containsKey(_alerts) || v.containsKey(_alertsSettled));
    final Map<String, Object> alerts =
        chosen(now) || !chosen(old) && now.containsKey(_alertsSettled)
        ? now
        : old;
    // The mark says whose the value is, so the two stay together.
    _values[to] = {...old, ...now}
      ..remove(_alerts)
      ..remove(_alertsSettled)
      ..addAll({
        _alerts: ?alerts[_alerts],
        _alertsSettled: ?alerts[_alertsSettled],
      });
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
          // One muted before it was a Matrix room is until that has moved.
          if (room.muted || local("muted", roomScope(room.id)) == true)
            ?localRoomHash(room.id),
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
    if (_settleAlerts()) redraw = true;
    if (_moved) inboxRevision++;
    if (redraw || _moved) {
      _moved = false;
      appearanceRevision++;
      notifyListeners();
    }
  }

  /// Before accounts had their own settings, alerts were turned off for a
  /// whole network. Every account of that network takes that as its own
  /// value, which its page can show and change. Returns whether any did.
  ///
  /// It only writes down what already applies: an app-wide choice outranks
  /// the old one, and so does an account's own. Nothing is touched when some
  /// of what is saved can't be read, since that may be such a choice.
  ///
  /// With [chats], so does every chat with no account, whose alerts an
  /// app-wide choice about to be made would otherwise turn on.
  bool _settleAlerts({bool chats = false}) {
    if (store == null || _invalid || local(_alerts, null) != null) return false;
    final Set<String> scopes = {
      localApple,
      ...savedAccounts,
      // Every chat known, as a list can come in parts.
      for (final id in _rooms.keys)
        ?account(id) ??
            (chats && local(_alerts, roomScope(id)) == null
                ? roomScope(id)
                : null),
    };
    var changed = false;
    for (final scope in scopes) {
      if (_old(_alerts, scope) == null) continue;
      final Map<String, Object> items = _values.putIfAbsent(scope, () => {});
      final bool own = items.containsKey(_alerts);
      items.putIfAbsent(_alerts, () => false);
      items[_alertsSettled] = own ? true : _carried;
      _save(scope);
      changed = true;
    }
    return changed;
  }

  /// The value saved for the whole network of an account or chat [scope],
  /// before each account had its own. Alerts that were on are what the app
  /// does anyway, and follow it.
  bool? _old(String key, String? scope) {
    if (scope == null || !_networkKeys.contains(key)) return null;
    if (key == _alerts) {
      final String? owner = scope.startsWith("room:")
          ? account(scope.substring(5))
          : scope;
      if (owner != null && local(_alertsSettled, owner) != null) return null;
    }
    final Network? service = scopeNetwork(scope);
    if (service == null) return null;
    final Object? old = store?.get("network.$user.${service.name}.$key");
    return old is! bool || key == _alerts && old ? null : old;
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

  /// The bridge bots the person added to Settings > Bridges (#437): the
  /// bot's Matrix ID by the room of its chat. Kept on this device and for
  /// this account only, so no server can add one.
  Map<String, String> get addedBots => {
    for (final MapEntry(:key, :value)
        in _values[_botScope]?.entries ?? const <MapEntry<String, Object>>[])
      if (value is String) key: value,
  };

  /// The bot added for the chat [room].
  String? addedBot(String room) => switch (local(room, _botScope)) {
    final String bot => bot,
    _ => null,
  };

  /// Adds the bot [bot] with its chat [room], or with null removes it. Only
  /// ever for the person's own choice, made with the bot's ID in view.
  Future<void> setAddedBot(String room, String? bot) =>
      set(room, bot, scope: _botScope);

  Iterable<String> get savedAccounts => _values.keys.where(
    (k) =>
        k.startsWith("account:") &&
        _values[k]!.keys.any(
          (key) =>
              key != _alertsSettled &&
              (key != _alerts || local(_alertsSettled, k) != _carried),
        ),
  );

  /// Whether somebody turned alerts off for [account] itself. A value carried
  /// over from its whole network says nothing of a chat that might be its.
  bool turnedOff(String account) =>
      local(_alerts, account) == false &&
      local(_alertsSettled, account) != _carried;

  Object? local(String key, String? scope) => _values[scope ?? "global"]?[key];

  /// Whether [key] of a chat was carried over from its whole network, when
  /// nothing said whose chat it is. Nobody chose it for the chat, so an
  /// account that has its say outranks it.
  bool _carriedChat(String key, String? scope) =>
      key == _alerts &&
      scope != null &&
      scope.startsWith("room:") &&
      local(_alertsSettled, scope) == _carried;

  /// Whether somebody chose that [scope]'s account has alerts as the app does.
  bool _followsApp(String scope) =>
      local(_alertsSettled, account(scope.substring(5))) == true;

  /// Where [value] finds [key] for an account or chat [scope].
  SettingSource source(String key, String scope) {
    if (!_carriedChat(key, scope)) {
      return local(key, scope) != null
          ? SettingSource.here
          : sourceAbove(key, scope);
    }
    final SettingSource above = sourceAbove(key, scope);
    return above == SettingSource.account || _followsApp(scope)
        ? above
        : SettingSource.network;
  }

  /// Where [value] would find [key] once [scope] gave up its own value.
  SettingSource sourceAbove(String key, String scope) {
    if (scope.startsWith("room:")) {
      final String? owner = account(scope.substring(5));
      if (owner != null && local(key, owner) != null) {
        return SettingSource.account;
      }
    } else if (key == _alerts && local(key, scope) != null) {
      // An account that gives up its own follows the app; see [set].
      return SettingSource.app;
    }
    return local(key, null) == null && _old(key, scope) != null
        ? SettingSource.network
        : SettingSource.app;
  }

  T value<T extends Object>(String key, T fallback, {String? scope}) {
    // Carry forward an older service-wide preference only as the default.
    // Each account or chat can then override it independently.
    final Object? v = local(key, scope);
    final bool carried = _carriedChat(key, scope);
    if (v is T && !carried) return v;
    if (scope != null && scope.startsWith("room:")) {
      final String? owner = account(scope.substring(5));
      if (owner != null) {
        final Object? item = local(key, owner);
        if (item is T) return item;
      }
      if (v is T && carried && !_followsApp(scope)) return v;
    }
    final Object? global = local(key, null);
    if (global is T) return global;
    // Before per-account settings, these booleans were stored by service.
    // Read them only when no global, account or room override exists.
    final Object? old = _old(key, scope);
    return old is T ? old : fallback;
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
    // An app-wide choice does not turn on what was off for one network.
    if (key == _alerts && scope == null) _settleAlerts(chats: true);
    final bool settles =
        key == _alerts &&
        scope != null &&
        !scope.startsWith("room:") &&
        (local(_alertsSettled, scope) != null || _old(key, scope) != null);
    final Map<String, Object> items = _values.putIfAbsent(s, () => {});
    // Chosen for this account from here on, so that giving it up again
    // follows the app and not the network's old value.
    if (settles) {
      items[_alertsSettled] = true;
    } else if (_carriedChat(key, scope)) {
      items.remove(_alertsSettled);
    }
    if (value == null) {
      items.remove(key);
    } else {
      items[key] = value;
    }
    if (items.isEmpty) _values.remove(s);
    if (s == _botScope ||
        const {"iconData", "assignment", "colour", "icon"}.contains(key)) {
      appearanceRevision++;
    }
    if (key == "assignment" || key == "inAll") inboxRevision++;
    final Future<bool>? write = items.isEmpty
        ? store?.remove(_key(s))
        : store?.setString(_key(s), jsonEncode(items));
    if (key == loomDiscoveryKey && scope == null) _syncDiscovery();
    if (!_disposed) notifyListeners();
    if (await write == false) {
      throw StateError("Could not save this device preference");
    }
  }

  /// Forgets every setting of [scope].
  Future<void> clear(String scope) async {
    if (_values.remove(scope) == null) return;
    if (scope == "global") _syncDiscovery();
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
