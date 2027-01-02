import "dart:async";
import "dart:convert";

import "package:clock/clock.dart";
import "package:crypto/crypto.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart"
    show defaultTargetPlatform, kIsWeb, listEquals;
import "package:flutter/services.dart";
import "package:hooks_riverpod/experimental/persist.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:hooks_riverpod/legacy.dart";
import "package:hooks_riverpod/misc.dart" show ProviderFamily;
import "package:loom_contacts/loom_contacts.dart";
import "package:material_ui/material_ui.dart";

import "../../../shared/storage.dart";
import "../../conversation/application/room_move.dart";
import "../../networks/registry.dart" show unifiedRoomsProvider;
import "../../openbubbles/application/contacts.dart" show isLocalRoom;
import "../../session/application/account.dart";
import "../../session/application/sync.dart";
import "../../session/data/live_session.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";
import "../domain/agents.dart";
import "../domain/app_profile.dart";
import "../domain/people_book.dart";
import "auto_join.dart";

final ChangeNotifierProviderFamily<AddressBook, LoomSession>
addressBookProvider = ChangeNotifierProvider.autoDispose
    .family<AddressBook, LoomSession>((ref, session) {
      ref.retainSession(session);
      final Control prefs = ref.read(controlProvider(session));
      final legacy = prefs.local("deviceLinks", null) as String?;
      final book = AddressBook(
        session,
        ref.watch(cacheStorageProvider) as PrefsStorage?,
        legacy == null ? noLinks : parseLinks(legacy),
        saved: ref.watch(savedAddressBookProvider(session)),
      );
      ref
        ..listen(unifiedRoomsProvider(session), (_, next) {
          final IList<RoomSummary>? rows = next.value;
          if (rows == null) return;
          prefs.updateRooms(rows);
          final List<Contact> before = book.cards;
          book.update(rows.toList());
          if (prefs.local(chatsLeftKey, null) == null &&
              book.leftChats(before)) {
            unawaited(prefs.set(chatsLeftKey, "due"));
          }
        }, fireImmediately: true)
        ..listen(syncStatusProvider(session), (prev, next) {
          if (next.value == "synced") {
            if (!book.ready) {
              book
                ..ready = true
                ..update(book.rooms);
              unawaited(book.loadLegacy());
            } else if (prev?.value != "synced" &&
                !book.locked &&
                book.status != "Verify device to sync") {
              unawaited(book.sync());
            }
          }
        }, fireImmediately: true);
      // A chat the user put somewhere by hand keeps its place through an
      // upgrade of its room (#246). Only those are asked where they went.
      final asked = <String>{};
      void follow() {
        for (final String room in book.placedRooms) {
          if (!asked.add(room)) continue;
          ref.listen(roomMoveProvider((session, room)), (_, next) {
            if (next.value case RoomMove(linked: true, :final successor)) {
              book.upgraded(room, to: successor);
            }
          }, fireImmediately: true);
        }
      }

      book.addListener(follow);
      follow();
      // Only where the app's own sync runs: a push that starts Loom in the
      // background builds no provider, and joins nothing (#336).
      if (session case final RoomInvites invites) {
        ref.onDispose(AutoJoiner(book, invites).dispose);
      }
      book.start();
      if (session is LiveSession &&
          defaultTargetPlatform == TargetPlatform.android &&
          !kIsWeb) {
        final lifecycle = AppLifecycleListener(
          onHide: book.pauseRefresh,
          onShow: book.resumeRefresh,
        );
        ref.onDispose(lifecycle.dispose);
        if (WidgetsBinding.instance.lifecycleState ==
                AppLifecycleState.paused ||
            WidgetsBinding.instance.lifecycleState ==
                AppLifecycleState.hidden) {
          book.pauseRefresh();
        }
      }
      return book;
    });

/// Where this device keeps whether chats have left Chats by themselves (#42):
/// nothing until they do, then "due", and "said" once Chats has said so.
const chatsLeftKey = "channels.left";

/// Who each account is, for every screen that shows one ([Profiles]).
final ProviderFamily<Profiles, LoomSession> profilesProvider = Provider
    .autoDispose
    .family<Profiles, LoomSession>(
      (ref, session) => Profiles(
        ref.watch(addressBookProvider(session).select((b) => b.profiles)),
      ),
    );

/// The saved copy of [AddressBook.profiles], which notifications read when
/// the app isn't running.
String profilesKey(String user) => "profiles.v1.$user";

/// This device's copy of the address book.
String addressKey(String user) => "address.v1.$user";

/// The address book this device starts from: the copy [AddressBook] saved, as
/// `{"store", "local", "pending"}`. The offline preview puts its people here.
final ProviderFamily<String?, LoomSession> savedAddressBookProvider = Provider
    .autoDispose
    .family<String?, LoomSession>(
      (ref, session) => (ref.watch(cacheStorageProvider) as PrefsStorage?)
          ?.read(addressKey(session.userId()))
          ?.data,
    );

/// An account linked to a contact by hand, known only from group chats.
/// `source` is its entry in the store.
typedef LinkedAccount = ({String source, String userId, String name});

/// The field of the user's own mark, by contact. Not `agent/<id>`: apps from
/// before the Agents tab take a chat marked there out of Chats and list it
/// nowhere else.
String _agentField(String id) => "agentMark/$id";

/// What `agent_room/<id>` holds.
const toAgents = "agents";
const toChats = "chats";

/// The name of a card that has none.
const unnamed = "Contact";

abstract interface class ContactSyncPort {
  Future<void> unlockContacts({required String key});
  Future<String?> readContacts();
  Future<void> writeContacts({required String data});
  Stream<Object?> updates();
}

class _LiveContactSyncPort implements ContactSyncPort {
  const new(this._session);
  final LiveSession _session;

  @override
  Future<void> unlockContacts({required String key}) async =>
      await (await _session.ready).unlockContacts(key: key);

  @override
  Future<String?> readContacts() async =>
      await (await _session.ready).readContacts();

  @override
  Future<void> writeContacts({required String data}) async =>
      await (await _session.ready).writeContacts(data: data);

  @override
  Stream<Object?> updates() => _session.contactsUpdates();
}

class AddressBook extends ChangeNotifier {
  new(
    this.session,
    this.cache,
    this.deviceLinks, {
    String? saved,
    ContactSyncPort? remote,
  }) : _remote =
           remote ??
           (session is LiveSession ? _LiveContactSyncPort(session) : null) {
    if (saved != null) {
      final data = jsonDecode(saved) as Map<String, dynamic>;
      store.merge(data["store"] as String);
      local.addAll((data["local"] as Map).cast<String, String>());
      pending = data["pending"] == true;
    }
  }
  final LoomSession session;
  final ContactSyncPort? _remote;
  final PrefsStorage? cache;
  final PeopleLinks deviceLinks;
  PeopleLinks? legacy;
  final store = ContactStore();
  final local = <String, String>{};
  String get _cacheKey => addressKey(session.userId());
  List<Contact> cards = [];
  Map<String, String> names = {};

  // Keep the underlying label distinct so pinning or editing a contact
  // never bakes a private title into the name that Clear should restore.
  final _underlying = <String, String>{};
  String originalName(Contact card) => _underlying[card.id] ?? card.name;
  List<RoomSummary> rooms = [];

  /// The [rooms] that are direct, and those that are with one person.
  Set<String> _direct = {};
  Set<String> _oneToOne = {};
  final sources = <String, String>{};
  Map<String, List<String>> members = {};
  List<String> pinIds = [];

  /// The [rooms] a chat shows as groups, by ID, each message under its
  /// sender: all that aren't direct, but for those of a person ([isPerson]).
  ISet<String> groupRooms = const ISetConst({});

  /// The user's own choice of Channels (true) or Chats, by contact (#426).
  /// It wins over where a chat's rooms would put it.
  /// Stored as `channel/<id>` in [store], so every verified device agrees.
  IMap<String, bool> channelMoves = const IMapConst({});

  /// The user's own choice of Agents or Chats ([toAgents], [toChats]), by
  /// room. Stored as `agent_room/<id>`; it wins over every other placing.
  IMap<String, String> agentMoves = const IMapConst({});

  /// The MXID rules that make an account an agent ([matchesAgentRule]),
  /// sorted. Stored as `agentRule/<rule>`.
  IList<String> agentRules = const IListConst([]);

  /// Whether Loom shows anything of agents (the tab, moves to and from it):
  /// once there is a rule, a marked agent or a chat listed there.
  bool agentsShown = false;

  /// What was marked by hand, by account.
  Map<String, bool> _marked = {};

  /// What the core was last asked to look for.
  (IList<String>, ISet<String>)? _watched;

  /// The senders last asked to be kept quiet, and how that went.
  (List<String>, Future<void>)? _quieted;

  /// Accounts linked by hand, by contact.
  Map<String, List<LinkedAccount>> accounts = {};

  /// The contact each known account belongs to, by user ID, and by phone or
  /// email for networks that name senders that way.
  IMap<String, AppProfile> profiles = const IMapConst({});
  Map<String, _RoomStructure>? _lastStructure;
  int _lastStoreRevision = -1;
  bool _lastReady = false;
  PeopleLinks? _lastLegacy;
  bool _lastJoinsSynced = false;
  int _stateVersion = 0;
  int _lastStateVersion = -1;
  List<List<String>> _mergedRoutes = const [];
  final _photoHashes = <String, (String, String)>{};
  final _photos = <String, (String, Uint8List)>{};
  final _banners = <String, (String, Uint8List)>{};

  Uint8List? _decode(
    Map<String, (String, Uint8List)> cache,
    String key,
    Object? value,
  ) {
    if (value is! String || value.isEmpty) {
      cache.remove(key);
      return null;
    }
    if (cache[key]?.$1 == value) return cache[key]!.$2;
    try {
      final Uint8List data = base64Decode(value);
      cache[key] = (value, data);
      return data;
    } on FormatException {
      return null;
    }
  }

  /// User-uploaded custom avatar bytes for [id], if explicitly set.
  Uint8List? customAvatar(String id) =>
      _decode(_photos, "avatar/$id", store.get("avatar/$id"));

  /// The photo the user uploaded for [id]: the one in use, else the one set
  /// aside when another choice was picked, so that looking at a different
  /// photo never deletes it. Only [removeAvatarUpload] does.
  Uint8List? uploadedAvatar(String id) =>
      customAvatar(id) ??
      _decode(_photos, "avatarKept/$id", store.get("avatarKept/$id"));

  /// Moves the uploaded photo in use, if any, out of use without losing it.
  void _setAvatarAside(String id) {
    final Object? raw = store.get("avatar/$id");
    if (raw is String && raw.isNotEmpty) {
      store
        ..save(id)
        ..put("avatarKept/$id", raw);
    }
    _photos.remove("avatar/$id");
    store.put("avatar/$id", null);
  }

  /// Explicitly chosen linked-account avatar source (e.g. an `mxc://` URL) for
  /// [id], if any.
  String? avatarSource(String id) {
    if (customAvatar(id) != null) return null;
    final Object? value = store.get("avatarSource/$id");
    return value is String && value.isNotEmpty ? value : null;
  }

  /// Decoded bytes for a single member's phone-imported photo, if stored.
  Uint8List? memberPhoto(String key) =>
      _decode(_photos, key, store.get("photo/$key"));

  Uint8List? photo(String id) {
    final Uint8List? custom = customAvatar(id);
    if (custom != null) return custom;
    if (avatarSource(id) != null) return null;
    for (final String key in members[id] ?? [id]) {
      final Uint8List? data = memberPhoto(key);
      if (data != null) return data;
    }
    return null;
  }

  /// The photo a [contactPhoto] source names.
  Uint8List? photoField(String field) {
    final (String kind, String id) = switch (field.split("/")) {
      [final String kind, ...final List<String> id] => (kind, id.join("/")),
      _ => ("", ""),
    };
    return switch (kind) {
      "avatar" => customAvatar(id),
      "photo" => memberPhoto(id),
      _ => null,
    };
  }

  /// What [photo] and [avatarSource] pick for [id], without decoding it.
  String? _profileAvatar(String id, Iterable<RoomSummary> linked) {
    String? stored(String field) {
      final Object? raw = store.get(field);
      if (raw is! String || raw.isEmpty) return null;
      final (String, String)? known = _photoHashes[field];
      final String hash = known != null && known.$1 == raw
          ? known.$2
          : "${sha256.convert(utf8.encode(raw))}".substring(0, 16);
      _photoHashes[field] = (raw, hash);
      return contactPhoto(field, hash);
    }

    return stored("avatar/$id") ??
        avatarSource(id) ??
        (members[id] ?? [id])
            .map((m) => stored("photo/$m"))
            .nonNulls
            .firstOrNull ??
        linked.map((r) => r.avatar).nonNulls.firstOrNull;
  }

  /// Accounts linked by hand, by contact ([accounts]).
  void _indexAccounts() {
    accounts = {};
    for (final String source in store.ids("account")) {
      final String main = store.root(source);
      final Object? user = store.get("account/$source");
      if (main == source || user is! String) continue;
      (accounts[main] ??= []).add((
        source: source,
        userId: user,
        name: store.get("accountName/$source") as String? ?? user,
      ));
    }
  }

  void _indexProfiles(Map<String, List<RoomSummary>> groups) {
    final next = <String, AppProfile>{};
    // Groups have no single partner. Save their private title under the
    // room, separately from the sender, for background notifications.
    for (final Contact card in cards) {
      if (chatAlias(card.id) == null) continue;
      for (final Endpoint route in card.routes) {
        next[route.roomId] = (
          contactId: card.id,
          name: card.name,
          avatar: null,
        );
      }
    }
    final byHandle = <String, AppProfile>{};
    final shared = <String>{};
    final String me = session.userId();
    // Saved contacts first: of two chats with one account, theirs names it.
    final List<Contact> people = [
      for (final saved in [true, false])
        for (final p in cards)
          if (p.kind != Kind.channels && store.saved(p.id) == saved) p,
    ];
    for (final p in people) {
      final List<RoomSummary> linked = groups[p.id] ?? const <RoomSummary>[];
      // A group is no one, and a card without a name has none to give.
      if (p.name == unnamed ||
          linked.any((r) => r.isBridgeBot) ||
          !isPerson(p)) {
        continue;
      }
      // A chat titled with a bare number or user ID is worse than any name
      // a room has.
      if (!store.saved(p.id) &&
          chatAlias(p.id) == null &&
          (p.name.startsWith("@") ||
              RegExp(r"^[+\d\s().-]+$").hasMatch(p.name))) {
        continue;
      }
      final AppProfile profile = (
        contactId: p.id,
        name: p.name,
        avatar: _profileAvatar(p.id, linked),
      );
      for (final r in linked) {
        if (r.partner case final user? when user != me) {
          next.putIfAbsent(user, () => profile);
        }
      }
      for (final String key in handles(p.id).map(mergeKey).nonNulls.toSet()) {
        if (byHandle.containsKey(key)) shared.add(key);
        byHandle[key] = profile;
      }
      // A link made by hand always wins.
      for (final LinkedAccount a in accounts[p.id] ?? const <LinkedAccount>[]) {
        next[a.userId] = profile;
      }
    }
    byHandle.removeWhere((key, _) => shared.contains(key));
    final IMap<String, ({String? avatar, String contactId, String name})> all =
        IMap({...byHandle, ...next});
    if (all == profiles) return;
    profiles = all;
    if (!_closed) {
      unawaited(
        cache?.write(
          profilesKey(me),
          encodeProfiles(all),
          const StorageOptions(cacheTime: StorageCacheTime.unsafe_forever),
        ),
      );
    }
  }

  /// Whether [p] can be combined with someone: every chat of theirs is with
  /// one person.
  bool canCombine(Contact p) =>
      p.routes.every((r) => _oneToOne.contains(r.roomId));

  /// Whether [p] is a person and not a group. A room of two that isn't marked
  /// direct may be about anything, so it is a person only once combined.
  bool isPerson(Contact p) =>
      p.routes.every((r) => _direct.contains(r.roomId)) ||
      (members[p.id]?.length ?? 0) >= 2 && canCombine(p);

  /// Whether the user set any explicit avatar override (uploaded image or
  /// picked linked-account source) for [id].
  bool hasAvatarOverride(String id) =>
      customAvatar(id) != null || avatarSource(id) != null;

  /// Custom full-bleed banner bytes for [id], if set.
  Uint8List? banner(String id) =>
      _decode(_banners, id, store.get("banner/$id"));

  /// Optional per-handle labels (`mobile`, `work`, `personal`, …) saved by the
  /// Loom contact editor, keyed by normalized `mergeKey` or raw handle.
  Map<String, String> handleLabels(String id) {
    final Object? raw = store.get("labels/$id");
    if (raw is! String || raw.isEmpty) return const {};
    try {
      return (jsonDecode(raw) as Map<String, dynamic>).map(
        (k, v) => MapEntry(k, v.toString()),
      );
    } on Object {
      return const {};
    }
  }

  Future<void> setBanner(String id, Uint8List? bytes) async {
    if (bytes == null || bytes.isEmpty) {
      store.put("banner/$id", null);
      _banners.remove(id);
    } else {
      final String encoded = base64Encode(bytes);
      _banners[id] = (encoded, bytes);
      store
        ..save(id)
        ..put("banner/$id", encoded);
    }
    await commit();
  }

  Future<void> setAvatarBytes(String id, Uint8List bytes) async {
    final String encoded = base64Encode(bytes);
    _photos["avatar/$id"] = (encoded, bytes);
    store
      ..save(id)
      ..put("avatar/$id", encoded)
      ..put("avatarKept/$id", null)
      ..put("avatarSource/$id", null);
    _photos.remove("avatarKept/$id");
    await commit();
  }

  /// Uses a linked account's photo. An uploaded photo is kept as a choice.
  Future<void> setAvatarSource(String id, String source) async {
    _setAvatarAside(id);
    store
      ..save(id)
      ..put("avatarSource/$id", source);
    await commit();
  }

  /// Goes back to the default photo. An uploaded photo is kept as a choice.
  Future<void> resetAvatar(String id) async {
    _setAvatarAside(id);
    store.put("avatarSource/$id", null);
    await commit();
  }

  /// Deletes the uploaded photo for [id], in use or set aside.
  Future<void> removeAvatarUpload(String id) async {
    _photos
      ..remove("avatar/$id")
      ..remove("avatarKept/$id");
    store
      ..put("avatar/$id", null)
      ..put("avatarKept/$id", null);
    await commit();
  }

  bool pending = false;
  bool ready = false;
  int _reads = 0;
  bool _busy = false;
  bool _resync = false;
  String? _pendingRecoveryKey;
  Completer<void>? _syncDone;
  bool _closed = false;
  Timer? _timer;
  Timer? _flush;
  StreamSubscription<Object?>? _updates;
  String status = "Pending";
  bool locked = false;
  Future<void> loadLegacy() async {
    if (_closed) return;
    try {
      legacy = store.has("migrated")
          ? noLinks
          : parseLinks(await session.peopleLinks());
      if (_closed) return;
      update(rooms);
      await sync();
    } on Object {
      // Preserve unimported links until the account is available again.
    }
  }

  void start() {
    unawaited(importPhone(automatic: true).catchError((Object _) {}));
    final ContactSyncPort? remote = _remote;
    if (remote == null) return;
    unawaited(_updates?.cancel());
    _updates = remote.updates().listen(
      (_) => unawaited(sync()),
      onError: (Object _) {},
    );
    scheduleMicrotask(() => unawaited(sync()));
    resumeRefresh();
  }

  // Only the safety poll sleeps. Edits, remote changes and reconnects
  // continue to sync, including notification names.
  void pauseRefresh() {
    _timer?.cancel();
    _timer = null;
  }

  void resumeRefresh() {
    if (_closed || _remote == null) return;
    _timer ??= Timer.periodic(
      const Duration(minutes: 2),
      (_) => unawaited(sync()),
    );
  }

  @override
  void dispose() {
    _closed = true;
    unawaited(_updates?.cancel());
    _timer?.cancel();
    _flush?.cancel();
    super.dispose();
  }

  Future<void> _persist() async {
    if (_closed) return;
    await cache?.write(
      _cacheKey,
      jsonEncode({"store": store.encode(), "local": local, "pending": pending}),
      const StorageOptions(cacheTime: StorageCacheTime.unsafe_forever),
    );
  }

  void _changed() {
    pending = true;
    status = "Pending";
    unawaited(_persist());
    if (_remote != null) {
      _flush?.cancel();
      _flush = Timer(
        const Duration(milliseconds: 500),
        () => unawaited(sync()),
      );
    }
  }

  Future<void> sync({String? recoveryKey}) {
    // What could not be saved while offline is asked for again.
    _quieted = null;
    if (_closed || _remote == null) return Future.value();
    if (_busy) {
      _resync = true;
      if (recoveryKey != null) _pendingRecoveryKey = recoveryKey;
      return _syncDone!.future;
    }
    _syncDone = Completer<void>();
    return _runSync(recoveryKey);
  }

  Future<void> _runSync(String? initialKey) async {
    _busy = true;
    var nextKey = initialKey;
    try {
      while (!_closed) {
        _resync = false;
        await _syncOnce(recoveryKey: nextKey);
        nextKey = _pendingRecoveryKey;
        _pendingRecoveryKey = null;
        if (!_resync && nextKey == null) break;
      }
    } finally {
      _busy = false;
      final Completer<void>? done = _syncDone;
      _syncDone = null;
      done?.complete();
    }
  }

  Future<void> _syncOnce({String? recoveryKey}) async {
    final ContactSyncPort? remote = _remote;
    if (_closed || remote == null) return;
    final (int, String, bool, bool) previous = (
      store.revision,
      status,
      pending,
      locked,
    );
    var first = false;
    try {
      if (recoveryKey != null) await remote.unlockContacts(key: recoveryKey);
      final String? remoteData = await remote.readContacts();
      if (ready && legacy == null) {
        legacy = parseLinks(await session.peopleLinks());
      }
      if (_closed) return;
      locked = false;
      if (remoteData != null) store.merge(remoteData);
      first = _reads++ == 0;
      // The book is published only once Beeper's pins are in it, which
      // waits for a synced room snapshot. A cleared list keeps the marker.
      update(rooms, notify: false);
      pinIds = store.pins;
      final String data = store.encode();
      final int version = store.revision;
      if (remoteData != data && store.has("imported")) {
        await remote.writeContacts(data: data);
      }
      pending = store.revision != version || !store.has("imported");
      if (!pending) _flush?.cancel();
      status = pending ? "Pending" : "Synced";
    } on Object catch (e) {
      final message = e.toString();
      final bool unverified = message.contains("Device verification required");
      locked =
          !unverified &&
          (message.contains("Unlock contact sync") ||
              message.contains("Contact store key changed") ||
              recoveryKey != null);
      status = unverified
          ? "Verify device to sync"
          : locked
          ? "Unlock with recovery key"
          : "Pending";
    } finally {
      if (!_closed &&
          (first || previous != (store.revision, status, pending, locked))) {
        if (previous.$1 != store.revision || previous.$3 != pending) {
          await _persist();
        }
        if (!_closed) notifyListeners();
      }
    }
  }

  void _import() {
    final List<RoomSummary> entries =
        rooms.where((r) => r.favourite && !r.isSpace).toList()..sort((a, b) {
          final int localOrder = (isLocalRoom(a.id) ? 1 : 0).compareTo(
            isLocalRoom(b.id) ? 1 : 0,
          );
          if (localOrder != 0) return localOrder;
          final int order = (a.pinOrder ?? double.infinity).compareTo(
            b.pinOrder ?? double.infinity,
          );
          return order != 0 ? order : a.id.compareTo(b.id);
        });
    store.importPins(entries.map((r) => sources[r.id]).nonNulls);
  }

  /// Matrix rooms of the chats the user put somewhere by hand.
  Iterable<String> get placedRooms => [
    ...agentMoves.keys.where((r) => r.startsWith("!") && !isLocalRoom(r)),
    if (channelMoves.isNotEmpty)
      for (final card in cards)
        if (channelMoves.containsKey(card.id))
          for (final route in card.routes)
            if (route.roomId.startsWith("!") && !isLocalRoom(route.roomId))
              route.roomId,
  ];

  /// New rooms by the room each replaced, once both sides confirm it.
  final _upgrades = <String, String>{};

  /// [room] was replaced by [to], which both rooms say. The user's choice of
  /// Chats, Channels or Agents goes along to the new room when it is in the list,
  /// unless there is a choice for that one already.
  void upgraded(String room, {required String to}) {
    if (_closed || _upgrades[room] == to) return;
    _upgrades[room] = to;
    _stateVersion++;
    update(rooms);
  }

  void _carryChoices() {
    for (final MapEntry(key: old, value: next) in _upgrades.entries) {
      if (store.get("agent_room/$old") case final String where) {
        store.initial("agent_room/$next", where);
      }
      final String? from = sources[old];
      final String? to = sources[next];
      if (from == null || to == null) continue;
      if (store.get("channel/${store.root(from)}") case final bool on) {
        store.initial("channel/${store.root(to)}", on);
      }
    }
  }

  /// Whether a chat of [before] has since gone from Chats to Channels by
  /// itself: neither the user's choice, nor a chat that has just come.
  bool leftChats(List<Contact> before) {
    final Set<String> chats = {
      for (final p in before)
        if (p.kind == Kind.chats && p.routes.isNotEmpty) p.id,
    };
    if (chats.isEmpty) return false;
    final Map<String, RoomSummary> byId = {for (final r in rooms) r.id: r};
    return cards.any((p) {
      if (p.kind != Kind.channels ||
          !chats.contains(p.id) ||
          channelMoves.containsKey(p.id)) {
        return false;
      }
      final Iterable<RoomSummary> group = p.routes
          .map((r) => byId[r.roomId])
          .nonNulls;
      // An archived or low priority chat was not in the list it left.
      return group.every(placedByLoom) &&
          group.any((r) => !r.archived && !r.lowPriority);
    });
  }

  bool _structureUnchanged(List<RoomSummary> next) {
    final Map<String, _RoomStructure>? prev = _lastStructure;
    if (prev == null ||
        prev.length != next.length ||
        store.revision != _lastStoreRevision ||
        ready != _lastReady ||
        !identical(legacy, _lastLegacy) ||
        joinsSynced != _lastJoinsSynced ||
        _stateVersion != _lastStateVersion) {
      return false;
    }
    for (final r in next) {
      final _RoomStructure? old = prev[r.id];
      if (old == null || !old.matches(r)) return false;
    }
    // Merged contacts order their routes by the core's recency rank (used for
    // chip order, fallback name, and avatar), so a relative reorder within a
    // multi-room contact must still rebuild.
    if (_mergedRoutes.isNotEmpty) {
      final rank = <String, int>{};
      for (var i = 0; i < next.length; i++) {
        rank[next[i].id] = i;
      }
      for (final List<String> routes in _mergedRoutes) {
        var last = -1;
        for (final id in routes) {
          final int? at = rank[id];
          if (at == null || at < last) return false;
          last = at;
        }
      }
    }
    return true;
  }

  void update(List<RoomSummary> next, {bool notify = true}) {
    if (_structureUnchanged(next)) {
      rooms = next;
      if (ready && !store.has("imported") && next.isNotEmpty && !_busy) {
        unawaited(sync());
      }
      return;
    }
    final int before = store.revision;
    rooms = next;
    _direct = {
      for (final r in rooms)
        if (r.isDirect) r.id,
    };
    _oneToOne = {
      for (final r in rooms)
        if (r.oneToOne) r.id,
    };
    sources.clear();
    final groups = <String, List<RoomSummary>>{};
    final byHandle = <String, Set<String>>{};
    for (final String id in {...store.ids("phone"), ...store.ids("edited")}) {
      if (!store.saved(id)) continue;
      for (final String key in handles(id).map(mergeKey).nonNulls) {
        (byHandle[key] ??= {}).add(store.root(id));
      }
    }
    final direct = <String>{};
    final int known = local.length;
    for (final RoomSummary r in rooms) {
      // An invite is nobody yet (#242): it is no saved person's room, and
      // nothing it says about itself is written to the contacts.
      if (r.isSpace || r.invite) continue;
      final String seed = local.putIfAbsent(
        r.id,
        () => isLocalRoom(r.id)
            ? ContactStore.id()
            : ContactStore.key(session.userId(), r.id),
      );
      final String id = store.get("route/$seed") as String? ?? seed;
      sources[r.id] = id;
      if (!r.isDirect) continue;
      direct.add(r.id);
      if (!store.has("profile/$id") ||
          store.get("profile/$id") == "" ||
          // What such a room was once called for want of a name.
          (r.onOtherDevice &&
              r.name.isEmpty &&
              store.get("profile/$id") == "Empty Room")) {
        store.put("profile/$id", r.name);
      }
      if (!store.has("handles/$id") && r.dmIdentifiers.isNotEmpty) {
        store.put(
          "handles/$id",
          jsonEncode(
            r.dmIdentifiers
                .where((h) => !isLocalRoom(r.id) || mergeKey(h) != null)
                .toList(),
          ),
        );
      }
    }
    // Which rooms this device has been in is kept: see [_inviter].
    if (local.length != known) unawaited(_persist());
    if (ready && legacy != null && !store.has("migrated")) {
      for (final PeopleLinks links in [legacy!, deviceLinks]) {
        links.apart.map((r) => sources[r]).nonNulls.forEach(store.unlink);
        for (final Set<String> link in links.links) {
          final List<String> ids = link
              .where(direct.contains)
              .map((r) => sources[r]!)
              .toList();
          for (final String id in ids.skip(1)) {
            store.link(ids.first, id);
          }
        }
      }
      if (ready && rooms.isNotEmpty) store.put("migrated", true);
    }
    // An account linked by hand brings its chat along once there is one.
    final Map<Object?, String> byAccount = {
      for (final source in store.ids("account"))
        if (store.root(source) case final main when main != source)
          store.get("account/$source"): main,
    };
    final Map<String, _Endpoints?> pairs = {
      for (final RoomSummary room in rooms)
        if (sources[room.id] case final String source) source: _endpoints(room),
    };
    // Only undo links this matcher made and nobody subsequently changed.
    // Never store the sender or recipient in the sync record.
    for (final String source in pairs.keys) {
      final Object? other = store.get("pairedWith/$source");
      if (other is String &&
          pairs.containsKey(other) &&
          store.get("pairedAt/$source") == store.stamp("parent/$source") &&
          (pairs[source] == null || pairs[source] != pairs[other])) {
        store
          ..put("parent/$source", null)
          ..put("pairedWith/$source", null);
      }
    }
    // A saved phone contact can supply a name to a first chat, but it
    // must never join two logins just because they share a destination.
    final occupied = <String>{};
    // Prefer an existing pin or saved name to a newer duplicate.
    final byPair = <_Endpoints, String>{};
    for (final RoomSummary room in rooms) {
      final String? source = sources[room.id];
      if (source == null) continue;
      final String owner = store.root(source);
      occupied.add(owner);
      if (store.get("apart/$source") == true ||
          store.get("saved/$owner") == false) {
        continue;
      }
      final _Endpoints? pair = pairs[source];
      if (pair == null) continue;
      if (store.pinned(owner) ||
          !byPair.containsKey(pair) ||
          store.saved(owner) && !store.pinned(store.root(byPair[pair]!))) {
        byPair[pair] = source;
      }
    }
    for (final RoomSummary r in rooms.where((r) => r.isDirect && !r.invite)) {
      final String id = sources[r.id]!;
      final String? owner = byAccount[r.dmUser];
      if (owner != null &&
          store.get("saved/$owner") != false &&
          store.root(id) != owner &&
          !store.has("parent/$id") &&
          store.get("apart/$id") != true) {
        store.link(owner, id);
      }
      if (store.get("apart/$id") == true ||
          store.get("parent/$id") != null ||
          store.get("saved/$id") == false) {
        continue;
      }
      final _Endpoints? pair = pairs[id];
      final String? match = byPair[pair];
      if (match != null && store.root(match) != id) {
        store
          ..link(match, id)
          ..put("pairedWith/$id", match)
          ..put("pairedAt/$id", store.stamp("parent/$id"));
        continue;
      }
      final Set<String> candidates = {
        for (final key in r.dmIdentifiers.map(mergeKey).nonNulls)
          ...?byHandle[key],
      };
      final String? contact = candidates.singleOrNull;
      if (contact != null && !occupied.contains(contact)) {
        store.link(contact, id);
        occupied.add(contact);
      }
    }
    _carryChoices();
    for (final RoomSummary r in rooms) {
      final String? source = sources[r.id];
      if (source == null) continue;
      (groups[store.root(source)] ??= []).add(r);
    }
    members = {};
    for (final String id in {
      ...store.ids("profile"),
      ...store.ids("phone"),
      ...store.ids("saved"),
    }) {
      final String main = store.root(id);
      (members[main] ??= []).add(id);
      if (store.saved(main)) groups.putIfAbsent(main, () => []);
    }
    cards = [
      for (final r in rooms)
        if (r.invite)
          Contact(
            // Its own, so it can never be the card of a saved person whose
            // room this was.
            id: "invite:${r.id}",
            name: inviterName(r),
            kind: Kind.chats,
            routes: [
              Endpoint(roomId: r.id, network: Network.matrix, handle: r.id),
            ],
          ),
    ];
    _underlying.clear();
    names = {
      for (final r in rooms)
        if (r.invite) r.id: inviterName(r),
    };
    final Map<String, String> bots = bridgeChatNames(rooms);
    agentRules = [
      for (final String rule in store.ids("agentRule"))
        if (store.get("agentRule/$rule") == true && validAgentRule(rule)) rule,
    ].lock.sort();
    joinRules = ISet({
      for (final String rule in agentRules)
        if (store.get("agentJoin/$rule") case final int added
            when added == store.stamp("agentRule/$rule"))
          rule,
    });
    joinUsers = ISet({
      for (final String user in store.ids("agentJoinUser"))
        if (store.get("agentJoinUser/$user") == true) user,
    });
    agentKept = IMap({
      for (final String room in store.ids("agentKept"))
        if (store.get("agentKept/$room") case final int at) room: at,
    });
    _indexAccounts();
    _marked = _marks(groups);
    _rememberAgents();
    agentChats = ISet({
      for (final r in rooms)
        if (_agentsOnly(r)) r.id,
    });
    for (final MapEntry<String, List<RoomSummary>> entry in groups.entries) {
      final String id = entry.key;
      final List<RoomSummary> group = entry.value;
      final List<String> ids = members[id] ?? [id];
      final String original =
          [
            store.get("name/$id"),
            for (final i in ids) store.get("phone/$i"),
            if (group case [final only]) ?bots[only.id],
            for (final source in ids)
              if (store.get("profile/$source") case final String name)
                if (!store.handles(source).any((h) => h.endsWith(":$name")))
                  name,
            store.get("profile/$id"),
            if (group.firstOrNull case final r?) chatName(r),
          ].whereType<String>().where((s) => s.isNotEmpty).firstOrNull ??
          unnamed;
      final String? alias = chatAlias(id);
      if (alias != null) _underlying[id] = original;
      final String name = alias ?? original;
      for (final r in group) {
        names[r.id] = name;
      }
      // A bridge's bot is never an agent.
      final bool bot = group.any((r) => r.isBridgeBot);
      final bool agent =
          !bot && (agentMark(id) ?? _accountsOf(id, group).any(_matchesRule));
      cards.add(
        Contact(
          id: id,
          name: name,
          agent: agent,
          kind: _kindOf(id, group, agent: agent),
          routes: [
            for (final r in [
              ...group.where((r) => !r.readOnly),
              ...group.where((r) => r.readOnly),
            ])
              Endpoint(
                roomId: r.id,
                network: networkOf(r.network),
                handle: r.dmIdentifiers.firstOrNull ?? r.id,
              ),
          ],
        ),
      );
    }
    final IMap<String, bool> moves = IMap({
      for (final id in store.ids("channel"))
        if (store.get("channel/$id") case final bool on) id: on,
    });
    if (moves != channelMoves) channelMoves = moves;
    final IMap<String, String> placed = IMap({
      for (final room in store.ids("agent_room"))
        if (store.get("agent_room/$room") case final String where) room: where,
    });
    if (placed != agentMoves) agentMoves = placed;
    agentsShown =
        agentRules.isNotEmpty ||
        store
            .ids("agentMark")
            .any((id) => store.get(_agentField(id)) == true) ||
        cards.any((p) => p.kind == Kind.agents);
    _watchAgents();
    unawaited(_quietAgents().catchError((Object _) {}));
    groupRooms =
        ISet({
          for (final r in rooms)
            if (!r.isDirect) r.id,
        }).removeAll({
          for (final p in cards)
            if (isPerson(p))
              for (final r in p.routes) r.roomId,
        });
    _indexProfiles(groups);
    // Beeper's pins come over once the first sync has delivered the Matrix
    // rooms and their tags. Contact sync may still be locked: the import
    // lands in this device's copy and merges when it unlocks.
    if (ready && rooms.any((r) => r.id.startsWith("!") && !isLocalRoom(r.id))) {
      try {
        _import();
      } on Object {
        // Best effort: pins can always be set by hand.
      }
    }
    pinIds = store.pins;
    _lastStructure = {for (final r in rooms) r.id: _RoomStructure(r)};
    _lastStoreRevision = store.revision;
    _lastReady = ready;
    _lastLegacy = legacy;
    _lastJoinsSynced = joinsSynced;
    _lastStateVersion = _stateVersion;
    _mergedRoutes = [
      for (final group in groups.values)
        if (group.length > 1) [for (final room in group) room.id],
    ];
    if (store.revision != before) {
      _changed();
    } else if (ready && !store.has("imported") && next.isNotEmpty && !_busy) {
      unawaited(sync());
    }
    if (notify) notifyListeners();
  }

  /// The user's own mark on the contact [id] (#439): an agent, not an agent,
  /// or null for none. A combined contact keeps a mark any of its parts had,
  /// unless it has its own.
  bool? agentMark(String id) {
    if (store.get(_agentField(id)) case final bool own) return own;
    final Iterable<Object?> parts = [
      for (final m in members[id] ?? const <String>[])
        store.get(_agentField(m)),
    ];
    return parts.contains(true)
        ? true
        : parts.contains(false)
        ? false
        : null;
  }

  /// The accounts of the contact [id], whose chats are [group].
  Iterable<String> _accountsOf(String id, List<RoomSummary> group) => [
    for (final r in group)
      if (r.isDirect && !r.invite) ?r.dmUser,
    for (final a in accounts[id] ?? const <LinkedAccount>[]) a.userId,
  ];

  Map<String, bool> _marks(Map<String, List<RoomSummary>> groups) {
    final marks = <String, bool>{};
    for (final MapEntry(key: id, value: group) in groups.entries) {
      if (agentMark(id) case final bool mark) {
        for (final String user in _accountsOf(id, group)) {
          marks[user] = mark;
        }
      }
    }
    // Every mark is also kept by account. That is the latest word on it, over
    // another of its chats that was marked before; and it is all there is for
    // someone marked from a group, with no chat of their own.
    for (final String id in store.ids("agentAccount")) {
      if (store.get("agentAccount/$id") case final String user) {
        if (store.get(_agentField(id)) case final bool own) {
          marks[user] = own;
        } else if (agentMark(store.root(id)) case final bool mark) {
          marks.putIfAbsent(user, () => mark);
        }
      }
    }
    return marks;
  }

  bool _matchesRule(String user) =>
      user != session.userId() &&
      agentRules.any((rule) => matchesAgentRule(rule, user));

  /// Whether the account [userId] is an agent: by the user's mark on whoever
  /// it is, and failing that by a rule. This account never is.
  bool isAgentUser(String userId) =>
      userId != session.userId() && (_marked[userId] ?? _matchesRule(userId));

  /// Interactive messages need a separate per-room opt-in. Trust is
  /// checked again on every render and action, including after a rule edit.
  bool piecesEnabled(String room) => store.get("agentPieces/$room") == true;

  bool offersPieces(String room) =>
      rooms.any((r) => r.id == room && r.encrypted && _hasAgent(r));

  Future<void> setPiecesEnabled(String room, {required bool on}) async {
    if (on && !offersPieces(room)) return;
    store.put("agentPieces/$room", on);
    await commit();
  }

  /// The rooms with nobody but agents beside this account: the only ones that
  /// archive themselves.
  ISet<String> agentChats = const ISet.empty();

  /// Whether everyone else in [r] is an agent. A person's chat must not be put
  /// away, wherever it is listed (a group with an agent in it is under Agents
  /// too), so whatever is not known here counts as a person.
  bool _agentsOnly(RoomSummary r) {
    final int? joined = r.memberCount;
    if (r.invite || joined == null) return false;
    // A direct chat marked as an agent's. A person combined with that agent
    // later has a chat that carries no mark.
    final bool marked =
        r.isDirect && store.get(_agentField(sources[r.id] ?? "")) == true;
    bool agent(String user) =>
        isAgentUser(user) &&
        (_matchesRule(user) ||
            store.get(_agentField(ContactStore.key(session.userId(), user))) ==
                true ||
            marked && user == r.dmUser);
    final List<String> there = _agentMembers(r).toList();
    if (![...there, if (r.isDirect) ?r.dmUser].every(agent)) return false;
    // A chat of two, marked, whose other side nothing names.
    if (marked && r.dmUser == null && joined == 2) return true;
    return joined - 1 <= there.length &&
        (there.isNotEmpty || r.dmUser != null || marked);
  }

  static String _membersKey(String room) => "agents:$room";

  /// Keeps what the core last said about who may be an agent where, for while
  /// it can't say: the list loads from the cache, or members are still coming.
  void _rememberAgents() {
    var changed = false;
    for (final RoomSummary r in rooms) {
      final List<String>? said = r.agentMembers;
      if (said == null) continue;
      final String key = _membersKey(r.id);
      final String? next = said.isEmpty ? null : jsonEncode(said);
      if (local[key] == next) continue;
      next == null ? local.remove(key) : local[key] = next;
      changed = true;
    }
    if (changed) unawaited(_persist());
  }

  Iterable<String> _agentMembers(RoomSummary r) =>
      r.agentMembers ??
      (jsonDecode(local[_membersKey(r.id)] ?? "[]") as List).cast<String>();

  /// Whether someone in [r] is an agent. An invitation is not joined, and a
  /// bridge bot's chat is no agent's.
  bool _hasAgent(RoomSummary r) =>
      !r.invite &&
      !r.isBridgeBot &&
      [..._agentMembers(r), if (r.isDirect) ?r.dmUser].any(isAgentUser);

  /// Where the chat of the contact [id], made of [group], is listed.
  Kind _kindOf(String id, List<RoomSummary> group, {required bool agent}) {
    final Set<Object?> moved = {
      for (final r in group) store.get("agent_room/${r.id}"),
    };
    if (moved.contains(toAgents)) return Kind.agents;
    if (moved.contains(toChats)) return Kind.chats;
    // A chat moved by hand stays where it was put (#426); every other one
    // follows its rooms. One room that is no channel keeps them all out of
    // Channels (#42), and a channel with an agent in it stays a channel.
    return switch (store.get("channel/$id")) {
      true => Kind.channels,
      false => Kind.chats,
      _ when group.isNotEmpty && group.every((r) => r.isChannel) =>
        Kind.channels,
      _ when agent || group.any(_hasAgent) => Kind.agents,
      _ => Kind.chats,
    };
  }

  /// Asks the core to name the members the rules and marks are about.
  void _watchAgents() {
    final (IList<String>, ISet<String>) next = (
      agentRules,
      ISet({
        for (final MapEntry(:key, :value) in _marked.entries)
          if (value) key,
      }),
    );
    if (next == _watched) return;
    // With no rules and no marks the core has nothing to be told, unless it
    // was asked for something before.
    if (_watched == null && next.$1.isEmpty && next.$2.isEmpty) return;
    _watched = next;
    unawaited(
      session
          .watchAgents(rules: next.$1.unlock, users: next.$2.toList()..sort())
          // Asked again with the next change.
          .catchError((Object _) {
            _watched = null;
          }),
    );
  }

  /// Marks the contact [id] as an agent, or as no agent (#439).
  Future<void> setAgent(String id, {required bool on}) async {
    final Contact? card = cards.where((p) => p.id == id).firstOrNull;
    if (card != null && !store.has("profile/$id")) {
      store.put("profile/$id", originalName(card));
    }
    for (final String member in {id, ...?members[id]}) {
      store.put(_agentField(member), on);
    }
    // By account too: a mark outlasts the chat it was made in, so that an
    // account marked as no agent is not joined once that chat is left.
    for (final String user in [if (card != null) ...accountsOfContact(card)]) {
      _markAccount(user, on: on);
    }
    await commit();
  }

  /// [setAgent] for the account [userId], who may have no chat of their own.
  Future<void> setAgentAccount(String userId, {required bool on}) async {
    final Contact? card = cardOf(userId);
    if (card != null) return await setAgent(card.id, on: on);
    _markAccount(userId, on: on);
    await commit();
  }

  void _markAccount(String userId, {required bool on}) {
    final String id = ContactStore.key(session.userId(), userId);
    store
      ..put("agentAccount/$id", userId)
      ..put(_agentField(id), on);
    // Unmarking takes back what was granted to the agent.
    if (!on && store.has("agentJoinUser/$userId")) {
      store.put("agentJoinUser/$userId", false);
    }
  }

  /// The contact whose own account [userId] is.
  Contact? cardOf(String userId) {
    final Set<String> chats = {
      for (final r in rooms)
        if (r.isDirect && !r.invite && r.dmUser == userId) r.id,
    };
    return cards
        .where(
          (c) =>
              c.routes.any((r) => chats.contains(r.roomId)) ||
              (accounts[c.id] ?? const []).any((a) => a.userId == userId),
        )
        .firstOrNull;
  }

  /// The rules whose invites are joined without a tap.
  ISet<String> joinRules = const ISet.empty();

  /// The accounts whose invites are joined without a tap, by hand.
  ISet<String> joinUsers = const ISet.empty();

  /// When the user last took an agent's chat out of the archive, by room.
  IMap<String, int> agentKept = const IMapConst({});

  bool ruleJoins(String rule) => joinRules.contains(rule);

  /// Whether the contact book has been read on this device, so that what was
  /// left on the others is known here. Nothing is joined before.
  bool get joinsSynced => _remote == null || _reads > 0;

  /// Reads the book again. False when it can't be.
  Future<bool> refresh() async {
    if (_remote == null) return true;
    final int before = _reads;
    await sync();
    return _reads > before;
  }

  /// Switches joining on or off for [rule]. It holds for the rule as it is
  /// now: one removed and added again, also by an app that knows nothing of
  /// this switch, starts with it off.
  Future<void> setRuleJoins(String rule, {required bool on}) async {
    final int? added = store.stamp("agentRule/$rule");
    if (added == null) return;
    store.put("agentJoin/$rule", on ? added : false);
    await commit();
  }

  /// Switches joining on or off for exactly these accounts.
  Future<void> setJoinsUsers(Iterable<String> users, {required bool on}) async {
    for (final user in users) {
      store.put("agentJoinUser/$user", on);
    }
    await commit();
  }

  /// Whether [room] was left or declined, on any device.
  bool blocked(String room) => store.get("no_auto_join/$room") == true;

  /// Keeps [rooms] from being joined without a tap, on every device.
  Future<void> block(Iterable<String> rooms) async {
    final List<String> news = [
      for (final String room in rooms)
        if (!isLocalRoom(room) && !blocked(room)) room,
    ];
    if (news.isEmpty) return;
    for (final room in news) {
      store.put("no_auto_join/$room", true);
    }
    await commit();
  }

  /// Who sent [r], an invite that may be joined by itself. An invite that
  /// does not say who sent it never may, nor a space, nor a chat that was left
  /// or that this device has been in before: someone removed and asked back
  /// waits for a tap, so that nobody can be joined over and over.
  String? _inviter(RoomSummary r) =>
      r.invite &&
          !r.asked &&
          !r.isSpace &&
          !isLocalRoom(r.id) &&
          !blocked(r.id) &&
          !local.containsKey(r.id)
      ? r.inviter
      : null;

  bool _notRefused(String user) =>
      user != session.userId() && _marked[user] != false;

  /// The rule that joins the invites of [user].
  String? joiningRule(String user) => _notRefused(user)
      ? agentRules
            .where(
              (rule) =>
                  joinRules.contains(rule) && matchesAgentRule(rule, user),
            )
            .firstOrNull
      : null;

  /// Whether an invite from [user] is joined without a tap.
  bool joinsFrom(String user) =>
      _notRefused(user) &&
      (joiningRule(user) != null ||
          joinUsers.contains(user) && isAgentUser(user));

  /// The invites to join now.
  Iterable<({String roomId, String inviter})> get joinable sync* {
    if (!ready || joinRules.isEmpty && joinUsers.isEmpty) return;
    for (final RoomSummary r in rooms) {
      if (_inviter(r) case final String by when joinsFrom(by)) {
        yield (roomId: r.id, inviter: by);
      }
    }
  }

  /// How many of the invites waiting now would be joined if the accounts
  /// [match] takes were let in.
  int waitingFor(bool Function(String user) match) => rooms.where((r) {
    final String? by = _inviter(r);
    return by != null && _notRefused(by) && match(by);
  }).length;

  /// [room] has just been joined for an invite from [by]: it is listed with
  /// the agents from the start, not once its members have arrived. This device
  /// has been in it from now on, also if it is removed before the room list
  /// says it was joined. Nobody has seen it yet, so however old its last
  /// message is, it has the 72 hours before it is archived.
  void joinedFrom(String room, String by) {
    local[_membersKey(room)] = jsonEncode([by]);
    local.putIfAbsent(room, () => ContactStore.key(session.userId(), room));
    _stateVersion++;
    unawaited(_persist());
    unawaited(keepAgent([room]));
  }

  /// The accounts of the contact [p].
  List<String> accountsOfContact(Contact p) {
    final Set<String> chats = {for (final e in p.routes) e.roomId};
    return {
      ..._accountsOf(p.id, [
        for (final r in rooms)
          if (chats.contains(r.id) && !r.isBridgeBot) r,
      ]),
    }.where((user) => user != session.userId()).toList()..sort();
  }

  /// Whether agents alert only for mentions and keywords (#537). Stored as
  /// `agentQuiet`; the account's push rules carry it out.
  bool get agentQuiet => store.get("agentQuiet") == true;

  /// The senders [agentQuiet] keeps quiet: each rule as it is, so that it
  /// takes in agents and chats that come later, and each account marked by
  /// hand. A rule that matches someone marked as no agent can't be told to
  /// leave them out, so it is spelled out as the agents known to match it.
  List<String> get quietSenders {
    if (!agentQuiet) return const [];
    final Set<String> known = {
      for (final r in rooms) ...[
        ..._agentMembers(r),
        if (r.isDirect && !r.invite) ?r.dmUser,
      ],
    };
    final Set<String> spelled = {
      for (final MapEntry(:key, :value) in _marked.entries)
        if (value) key,
    };
    final whole = <String>[];
    for (final String rule in agentRules) {
      final bool excepted = _marked.entries.any(
        (mark) => !mark.value && matchesAgentRule(rule, mark.key),
      );
      if (excepted) {
        spelled.addAll(known.where((user) => matchesAgentRule(rule, user)));
      } else {
        whole.add(rule);
      }
    }
    return {
      ...whole,
      for (final String user in spelled)
        if (user.startsWith("@") &&
            isAgentUser(user) &&
            !whole.any((rule) => matchesAgentRule(rule, user)))
          user,
    }.toList()..sort();
  }

  /// Brings the account's push rules in line with [quietSenders]. Without
  /// being [asked] it waits for the book, which says who the agents are, and
  /// does nothing for an account that never chose.
  Future<void> _quietAgents({bool asked = false}) {
    final LoomSession account = session;
    if (account is! AccountAlerts ||
        store.get("agentQuiet") == null ||
        !asked && !(ready && joinsSynced)) {
      return Future.value();
    }
    final List<String> next = quietSenders;
    if (_quieted case (final last, final done) when listEquals(last, next)) {
      return done;
    }
    final Future<void> done = (account as AccountAlerts).setQuietSenders(next);
    _quieted = (next, done);
    return done;
  }

  /// Switches [agentQuiet], and throws when the account did not take it.
  Future<void> setAgentQuiet({required bool on}) async {
    final bool before = agentQuiet;
    store.put("agentQuiet", on);
    _quieted = null;
    await commit();
    try {
      await _quietAgents(asked: true);
    } on Object {
      store.put("agentQuiet", before);
      _quieted = null;
      await commit();
      rethrow;
    }
  }

  /// Restarts the 72 hours before an agent's chat in [rooms] is archived.
  Future<void> keepAgent(Iterable<String> rooms) async {
    final int now = clock.now().millisecondsSinceEpoch;
    for (final room in rooms) {
      store.put("agentKept/$room", now);
    }
    await commit();
  }

  Future<void> addAgentRule(String rule) async {
    if (!validAgentRule(rule)) return;
    store.put("agentRule/$rule", true);
    await commit();
  }

  Future<void> removeAgentRule(String rule) async {
    if (store.has("agentJoin/$rule")) store.put("agentJoin/$rule", false);
    store.put("agentRule/$rule", false);
    await commit();
  }

  /// Puts [person]'s chats under Agents or in Chats by the user's own choice.
  Future<void> moveAgent(Contact person, {required bool agents}) async {
    for (final Endpoint e in person.routes) {
      store.put("agent_room/${e.roomId}", agents ? toAgents : toChats);
    }
    await commit();
  }

  /// A later choice of Channels or back takes over from one of Agents.
  void _forgetAgentMove(String id) {
    for (final Contact p in cards) {
      if (p.id != id) continue;
      for (final Endpoint e in p.routes) {
        if (store.get("agent_room/${e.roomId}") != null) {
          store.put("agent_room/${e.roomId}", null);
        }
      }
    }
  }

  List<String> handles(String id) {
    final edited = store.get("edited/$id") as String?;
    return {
      for (final source in members[id] ?? [id])
        for (final handle in store.handles(source))
          if (edited == null || mergeKey(handle) == null) handle,
      if (edited != null)
        for (final line
            in edited
                .split("\n")
                .map((s) => s.trim())
                .where((s) => s.isNotEmpty))
          if (line.contains("@")) "mailto:$line" else "tel:$line",
    }.toList();
  }

  String detach(String main, String source) {
    var removed = source;
    if (main == source) {
      final String next = ContactStore.id();
      removed = next;
      store
        ..put("profile/$next", store.get("profile/$main"))
        ..put("handles/$next", store.get("handles/$main"))
        ..put("handles/$main", "[]")
        ..put("route/$main", next)
        ..unlink(next);
    } else {
      store.unlink(source);
    }
    unawaited(commit());
    return removed;
  }

  static const _channel = MethodChannel("dev.petalnet.loom/contacts");
  Future<void> importPhone({bool automatic = false}) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    if (automatic && local["import"] != "yes") return;
    if (automatic && await _channel.invokeMethod<bool>("permitted") != true) {
      return;
    }
    final List<Object?>? rows = await _channel.invokeListMethod<Object?>(
      "read",
    );
    if (rows == null || _closed) return;
    local["import"] = "yes";
    final Set<String> missing = local.keys
        .where((k) => k.startsWith("phone:"))
        .toSet();
    for (final Object? row in rows) {
      final Map<String, Object?> data = (row! as Map).cast<String, Object?>();
      final key = "phone:${data["id"]}";
      missing.remove(key);
      final String id = local.putIfAbsent(key, ContactStore.id);
      store.phone(
        id,
        data["name"]! as String,
        (data["handles"]! as List).cast<String>(),
        photo: data["photo"] as String?,
      );
    }
    for (final key in missing) {
      final String id = local[key]!;
      if (store.get("phone/$id") != null) {
        store
          ..put("phone/$id", null)
          ..put("photo/$id", null)
          ..put("handles/$id", "[]");
        _photos.remove(id);
      }
    }
    await commit();
  }

  Future<void> commit() async {
    if (_closed) return;
    _stateVersion++;
    update(rooms, notify: false);
    _changed();
    notifyListeners();
  }

  /// A private title belongs to the merged conversation. Clearing it
  /// reveals the latest underlying contact or room name, even after sync.
  String? chatAlias(String id) => switch (store.get("chatAlias/$id")) {
    final String name when name.trim().isNotEmpty => name,
    _ => null,
  };

  Future<void> renameForMe(String id, String name) async {
    final String clean = name.trim();
    store.put("chatAlias/$id", clean.isEmpty ? null : clean);
    await commit();
  }

  Future<void> pin(String id, bool value) async {
    final Contact? card = cards.where((p) => p.id == id).firstOrNull;
    if (card != null && !store.has("profile/$id")) {
      store.put("profile/$id", originalName(card));
    }
    store.pin(id, value);
    await commit();
  }

  /// Lists [id] under Channels ([on]) or back under Chats, by the user's own
  /// choice. It is stored, so where its rooms would put it, a space say, no
  /// longer matters.
  Future<void> setChannel(String id, {required bool on}) async {
    _forgetAgentMove(id);
    store.put("channel/$id", on);
    await commit();
  }

  /// Lists every one of [ids] under Channels: all of a space's or community's
  /// chats that are still in Chats, sent over at once by hand.
  Future<void> setChannels(Iterable<String> ids) async {
    for (final id in ids) {
      _forgetAgentMove(id);
      store.put("channel/$id", true);
    }
    await commit();
  }

  Future<void> move(String id, int newIndex) async {
    store.move(id, newIndex);
    await commit();
  }

  Future<void> link(Contact main, Contact child) async {
    join(main.id, child.id);
    await commit();
  }

  /// Stages [child] as part of [main]; [commit] saves it. A contact edited by
  /// hand shows only its own numbers and emails, so its list takes in the
  /// other's. [child] keeps its own for when the two are separated.
  void join(String main, String child) {
    final String into = store.root(main);
    final String from = store.root(child);
    if (into == from) return;
    // A room that isn't marked direct has no entry of its own yet, and
    // [members] and [split] go by those.
    for (final Contact p in cards) {
      if ((p.id == into || p.id == from) && !store.has("profile/${p.id}")) {
        store.put("profile/${p.id}", originalName(p));
      }
    }
    if (store.get("edited/$into") != null ||
        store.get("edited/$from") != null) {
      final reach = <String, String>{};
      for (final String handle in [...handles(into), ...handles(from)]) {
        if (!handle.startsWith("tel:") && !handle.startsWith("mailto:")) {
          continue;
        }
        reach.putIfAbsent(
          mergeKey(handle) ?? handle.toLowerCase(),
          () => handle.substring(handle.indexOf(":") + 1),
        );
      }
      final Map<String, String> labels = {
        ...handleLabels(from),
        ...handleLabels(into),
      };
      store
        ..put("edited/$into", reach.values.join("\n"))
        ..put("labels/$into", labels.isEmpty ? null : jsonEncode(labels));
    }
    store.link(into, from);
    // [handles] reads these, for the next one staged before the commit.
    (members[into] ??= [into]).addAll(members.remove(from) ?? [from]);
  }

  /// Stages [userId], someone met only in group chats, as one of [main]'s
  /// accounts; [commit] saves it. It has no chat, so it adds no route and no
  /// inbox row. The entry carries no `profile/` field, so versions of Loom
  /// from before this one skip it.
  void linkAccount(String main, String userId, String name) {
    final String id = ContactStore.key(session.userId(), userId);
    // Linking joins whole contacts, so take it off any other one first.
    if (store.root(id) != id) store.unlink(id);
    store
      ..put("account/$id", userId)
      ..put("accountName/$id", name)
      ..link(main, id);
  }

  Future<void> split(Contact p) async {
    for (final LinkedAccount a in accounts[p.id] ?? const <LinkedAccount>[]) {
      store.unlink(a.source);
    }
    (members[p.id] ?? [p.id]).forEach(store.unlink);
    await commit();
  }
}

/// The bridge attests to the sending login. A display name, a network
/// alone or a login assigned locally in Settings cannot identify a route.
typedef _Endpoints = ({String network, String account, String peer});

_Endpoints? _endpoints(RoomSummary room) {
  final String? account = room.bridgeAccount;
  if (!room.isDirect ||
      room.invite ||
      room.isBridgeBot ||
      room.onOtherDevice ||
      room.network == "matrix" ||
      account == null) {
    return null;
  }
  try {
    if (jsonDecode(account) case [final String bridge, final String login]
        when bridge.isNotEmpty && login.isNotEmpty) {
      // A fresh registration can return a differently cased Apple ID. Only
      // the local iMessage transport uses the sending address as the login.
      // Other bridges supply opaque, case-sensitive account IDs.
      if (room.network == "imessage" &&
          bridge == "imessage" &&
          isLocalRoom(room.id)) {
        final String? sender = _appleAddress(login);
        final String? recipient = room.dmIdentifiers.singleOrNull;
        final String? peer = recipient == null ? null : _appleAddress(recipient);
        if (sender == null || peer == null) return null;
        return (network: room.network, account: sender, peer: peer);
      }
      final Set<String> handles = room.dmIdentifiers
          .map(mergeKey)
          .nonNulls
          .toSet();
      // Multiple addresses aren't evidence of which one was used.
      if (handles.length > 1) return null;
      final String? peer = handles.singleOrNull ?? room.dmUser;
      if (peer != null && peer.isNotEmpty) {
        return (network: room.network, account: account, peer: peer);
      }
    }
  } on FormatException {
    return null;
  }
  return null;
}

// Keep native phone handles exact. Fold only a local Apple email address,
// never an opaque bridge login, a Matrix ID or the room identifier.
String? _appleAddress(String value) {
  if (RegExp(r"^tel:\+?[0-9]+$").hasMatch(value)) return value;
  if (RegExp(r"^mailto:[^\s@]+@[^\s@]+$").hasMatch(value)) {
    return value.toLowerCase();
  }
  return null;
}

/// Opening a combined chat on an old login's latest message should still
/// let the user type on its current route. Never guess between accounts.
String? currentAppleRoute(
  String room,
  Iterable<Endpoint> routes,
  Map<String, RoomSummary>? rooms,
) {
  if (rooms == null || !isLocalRoom(room)) return null;
  final RoomSummary? old = rooms[room];
  if (old == null || !old.readOnly || old.network != "imessage") return null;
  final _Endpoints? pair = _endpoints(old);
  if (pair == null) return null;
  return routes
      .map((r) => rooms[r.roomId])
      .nonNulls
      .where((r) => !r.readOnly && isLocalRoom(r.id) && _endpoints(r) == pair)
      .singleOrNull
      ?.id;
}

/// The structural subset of [RoomSummary] that [AddressBook.update] depends on,
/// excluding dynamic per-message fields (`lastMessage`, `lastTs`, `unread`,
/// `lastRead`, `lastSender`, `markedUnread`, etc.).
final class _RoomStructure {
  new(RoomSummary r)
    : name = r.name,
      avatar = r.avatar,
      isDirect = r.isDirect,
      invite = r.invite,
      asked = r.asked,
      inviter = r.inviter,
      isSpace = r.isSpace,
      isChannel = r.isChannel,
      server = r.server,
      isBridgeBot = r.isBridgeBot,
      network = r.network,
      bridgeHost = r.bridgeHost,
      bridgeAccount = r.bridgeAccount,
      dmUser = r.dmUser,
      loneMember = r.loneMember,
      memberCount = r.memberCount,
      favourite = r.favourite,
      pinOrder = r.pinOrder,
      onOtherDevice = r.onOtherDevice,
      readOnly = r.readOnly,
      dmIdentifiers = List<String>.unmodifiable(r.dmIdentifiers),
      agentMembers = r.agentMembers == null
          ? null
          : List<String>.unmodifiable(r.agentMembers!);

  final String name;
  final String? avatar;
  final bool isDirect;
  final bool invite;
  final bool asked;
  final String? inviter;
  final bool isSpace;
  final bool isChannel;
  final String? server;
  final bool isBridgeBot;
  final String network;
  final String? bridgeHost;
  final String? bridgeAccount;
  final String? dmUser;
  final String? loneMember;
  final int? memberCount;
  final bool favourite;
  final double? pinOrder;
  final bool onOtherDevice;
  final bool readOnly;
  final List<String> dmIdentifiers;
  final List<String>? agentMembers;

  bool matches(RoomSummary r) =>
      name == r.name &&
      avatar == r.avatar &&
      isDirect == r.isDirect &&
      invite == r.invite &&
      asked == r.asked &&
      inviter == r.inviter &&
      isSpace == r.isSpace &&
      isChannel == r.isChannel &&
      server == r.server &&
      isBridgeBot == r.isBridgeBot &&
      network == r.network &&
      bridgeHost == r.bridgeHost &&
      bridgeAccount == r.bridgeAccount &&
      dmUser == r.dmUser &&
      loneMember == r.loneMember &&
      memberCount == r.memberCount &&
      favourite == r.favourite &&
      pinOrder == r.pinOrder &&
      onOtherDevice == r.onOtherDevice &&
      readOnly == r.readOnly &&
      listEquals(dmIdentifiers, r.dmIdentifiers) &&
      listEquals(agentMembers, r.agentMembers);
}
