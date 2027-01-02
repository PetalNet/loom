import "dart:async";
import "dart:convert";

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:hooks_riverpod/experimental/persist.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:hooks_riverpod/misc.dart" show ProviderFamily;
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../../shared/provider_utils.dart";
import "../../../shared/storage.dart";
import "../../session/application/account.dart";
import "../../session/application/sync.dart";
import "../../session/domain/session.dart";

part "room_list.g.dart";

/// Where an account's room list is saved. The version is part of the key:
/// a list an older build saved is never read by one whose core says
/// something different about a room. `v2` (#414): before it, a room's
/// bridge host could be `local` on the shape of its room ID alone.
String roomCacheKey(String userId) => "rooms.v2.$userId";

/// Whether the room list on show is the one saved on the device, with the
/// live list still to come. What a saved row says about encryption, the
/// network and who runs a bridge was true of an earlier run: a chat's lock
/// counts none of it (#414).
final ProviderFamily<bool, LoomSession> roomsFromCacheProvider = Provider
    .autoDispose
    .family<bool, LoomSession>(
      (ref, session) => ref.watch(
        roomListProvider(session).select((rooms) => rooms.isFromCache),
      ),
    );

/// The room list, cached on the device so the inbox paints before sync.
@Riverpod(retry: noRetry)
class RoomList extends _$RoomList {
  @override
  Stream<IList<RoomSummary>> build(LoomSession session) {
    ref.retainSession(session);
    if (ref.watch(cacheStorageProvider) case final storage?) {
      // The list saved before the key had a version is not read, or kept.
      unawaited(
        Future<void>.sync(() => storage.delete("rooms.${session.userId()}")),
      );
      persist(
        storage,
        key: roomCacheKey(session.userId()),
        options: offlineCache,
        encode: RoomCacheEncoder().encode,
        decode: (raw) => [
          for (final m in jsonDecode(raw) as List)
            _roomFrom(m as Map<String, Object?>),
        ].lock,
      );
    }
    // Start sync alongside the room list, and recover an errored list once
    // sync comes back. Rooms already in SQLite/IndexedDB and local on-device
    // iMessage rooms still load immediately even while offline.
    var built = false;
    ref.listen(syncStatusProvider(session), (_, status) {
      if (built &&
          (status.value == "synced" || status.value == "running") &&
          state.hasError) {
        ref.invalidateSelf();
      }
    }, fireImmediately: true);
    built = true;
    return session.rooms().map((r) => r.lock);
  }
}

/// The live stream splices changed snapshots into the list. Keep the JSON
/// of each unchanged snapshot by identity, never by room ID. Reordering
/// still changes the array, and losing the snapshot releases its entry.
/// Each subscription gets its own encoder, including after a login change.
final class RoomCacheEncoder {
  final _encoded = Expando<String>();

  String encode(Iterable<RoomSummary> rooms) {
    final out = StringBuffer("[");
    for (final room in rooms) {
      if (out.length > 1) out.write(",");
      out.write(_encoded[room] ??= jsonEncode(_room(room)));
    }
    return (out..write("]")).toString();
  }
}

Map<String, Object?> _room(RoomSummary r) => {
  "id": r.id,
  "name": r.name,
  "sender": r.lastSender,
  "body": r.lastMessage,
  "ts": r.lastTs?.toInt(),
  "ps": r.previewSettled,
  "read": r.lastRead,
  "unread": r.unread.toInt(),
  "e2ee": r.encrypted,
  "net": r.network,
  "bn": r.bridgeName,
  "bi": r.bridgeIcon,
  "account": r.bridgeAccount,
  "ln": r.loginNetwork,
  "host": r.bridgeHost,
  "ids": r.dmIdentifiers,
  "du": r.dmUser,
  "member": r.directMember,
  "lone": r.loneMember,
  "mc": r.memberCount,
  "dm": r.isDirect,
  "mu": r.markedUnread,
  "inv": r.invite,
  "ask": r.asked,
  "by": r.inviter,
  "space": r.isSpace,
  "chan": r.isChannel,
  "srv": r.server,
  "bot": r.isBridgeBot,
  "fav": r.favourite,
  "low": r.lowPriority,
  "po": r.pinOrder,
  "mute": r.muted,
  "arch": r.archived,
  "local": r.localBridge,
  "ro": r.readOnly,
  "react": r.reactions,
  "fmt": r.formatting,
  "reply": r.replies,
  "edit": r.edits,
  "del": r.deletes,
  "loc": r.locations,
  "thr": r.threads,
  "poll": r.polls,
  "pollEnd": r.pollEnds,
  "pollHide": r.hiddenPolls,
  "pollMax": r.pollMaxAnswers,
  "pollLen": r.pollAnswerLength,
  "pollRep": r.pollRepeats,
  "av": r.avatar,
  "faces": [
    for (final f in r.faces) {"u": f.userId, "n": f.name, "a": f.avatar},
  ],
};

bool _plain(Map<String, Object?> m) => (m["net"] ?? "matrix") == "matrix";

RoomSummary _roomFrom(Map<String, Object?> m) => RoomSummary(
  id: m["id"]! as String,
  name: m["name"]! as String,
  lastSender: m["sender"] as String?,
  lastMessage: m["body"] as String?,
  lastTs: switch (m["ts"]) {
    final int t => BigInt.from(t),
    _ => null,
  },
  // Caches from before #330 lack it; the live list corrects it.
  previewSettled: m["ps"] as bool? ?? true,
  lastRead: m["read"] == true,
  unread: BigInt.from(m["unread"]! as int),
  encrypted: m["e2ee"]! as bool,
  network: m["net"] as String? ?? "matrix",
  bridgeName: m["bn"] as String?,
  bridgeIcon: m["bi"] as String?,
  bridgeAccount: m["account"] as String?,
  loginNetwork: m["ln"] as String?,
  bridgeHost: m["host"] as String?,
  dmIdentifiers: [...?(m["ids"] as List?)?.cast<String>()],
  dmUser: m["du"] as String?,
  // Caches from before #434 lack it: no badge until the live list says.
  directMember: m["member"] as String?,
  loneMember: m["lone"] as String?,
  memberCount: m["mc"] as int?,
  isDirect: m["dm"] as bool? ?? false,
  markedUnread: m["mu"] as bool? ?? false,
  invite: m["inv"] as bool? ?? false,
  asked: m["ask"] as bool? ?? false,
  inviter: m["by"] as String?,
  isSpace: m["space"] as bool? ?? false,
  isChannel: m["chan"] as bool? ?? false,
  server: m["srv"] as String?,
  isBridgeBot: m["bot"] as bool? ?? false,
  favourite: m["fav"] as bool? ?? false,
  lowPriority: m["low"] as bool? ?? false,
  pinOrder: (m["po"] as num?)?.toDouble(),
  muted: m["mute"] as bool? ?? false,
  archived: m["arch"] as bool? ?? false,
  // Older caches have the bridge's network here.
  localBridge: m["local"] == true || m["local"] is String,
  readOnly: m["ro"] == true,
  reactions: m["react"] as bool? ?? true,
  // Caches from before #402 lack these; the live list corrects them.
  formatting: m["fmt"] as bool? ?? true,
  replies: m["reply"] as bool? ?? true,
  edits: m["edit"] as bool? ?? true,
  deletes: m["del"] as bool? ?? true,
  locations: m["loc"] as bool? ?? true,
  threads: m["thr"] as bool? ?? true,
  // Caches from before polls could be started lack these. Few bridges carry
  // them, so only a Matrix chat has them until the live list says.
  polls: m["poll"] as bool? ?? _plain(m),
  pollEnds: m["pollEnd"] as bool? ?? _plain(m),
  hiddenPolls: m["pollHide"] as bool? ?? _plain(m),
  pollMaxAnswers: m["pollMax"] as int? ?? 20,
  pollAnswerLength: m["pollLen"] as int? ?? 200,
  pollRepeats: m["pollRep"] as bool? ?? _plain(m),
  avatar: m["av"] as String?,
  faces: [
    for (final f
        in (m["faces"] as List?)?.cast<Map<String, Object?>>() ??
            const <Map<String, Object?>>[])
      Typer(
        userId: f["u"]! as String,
        name: f["n"]! as String,
        avatar: f["a"] as String?,
      ),
  ],
);
