import "dart:collection";
import "dart:convert";

import "package:freezed_annotation/freezed_annotation.dart";

import "../../../shared/shown_id.dart";
import "../../../shared/untrusted_text.dart";
import "../../inbox/domain/room_flags.dart";
import "../../session/domain/session.dart";

part "people_book.freezed.dart";

/// The identity a handle merges on: exact phone (`tel:`) or email
/// (`mailto:`) only, never usernames.
String? mergeKey(String handle) {
  final String h = handle.trim().toLowerCase();
  if (h.startsWith("mailto:") && h.length > 7) return h;
  if (h.startsWith("tel:")) {
    final String digits = h.substring(4).replaceAll(RegExp("[^0-9+]"), "");
    return digits.length > 4 ? "tel:$digits" : null;
  }
  return null;
}

/// Contacts combined or split by hand (#111), kept in the account data
/// `dev.petalnet.loom.people` so every device of the account agrees. Each
/// link is a set of room IDs shown as one person; an apart room never
/// merges on a shared phone number or email.
@Freezed(makeCollectionsUnmodifiable: false)
abstract class PeopleLinks with _$PeopleLinks {
  const factory({
    required List<Set<String>> links,
    required Set<String> apart,
  }) = _PeopleLinks;
}

const PeopleLinks noLinks = PeopleLinks(links: [], apart: {});

PeopleLinks parseLinks(String json) {
  final m = jsonDecode(json) as Map<String, Object?>;
  return PeopleLinks(
    links: [
      for (final l in m["links"] as List? ?? const [])
        {...(l as List).cast<String>()},
    ],
    apart: {...(m["apart"] as List? ?? const []).cast<String>()},
  );
}

/// Who an unanswered invite is listed under (#242): whoever sent it, by full
/// Matrix ID, spelled out. The name the chat gives itself is the inviter's to choose, so
/// it could be the name of somebody already here; it is only ever shown as
/// what the invite says ([invitedTo]).
///
/// A request to join nobody has answered (#242) is under the room's full ID.
String inviterName(RoomSummary invite) => switch (invite.inviter) {
  _ when invite.asked => shownId(invite.id),
  final String id => shownId(id),
  null => "Unknown sender",
};

/// What an unanswered invite says it is to, or a request to join asks for.
String invitedTo(RoomSummary invite) {
  final to = invite.isSpace ? "space" : "chat";
  final String name = quotedName(invite.name);
  final called = name.isEmpty ? "" : " called $name";
  return invite.asked
      ? "Asked to join a $to$called. Waiting for an answer."
      : "Invite to a $to$called";
}

/// Whether Loom put [room] in Channels by itself and may be wrong about it: a
/// Matrix space's room, a Telegram broadcast channel (#42), or a GroupMe group
/// with topics, which is matched to them by name. Discord and Slack say
/// outright that a room is a server's channel.
bool placedByLoom(RoomSummary? room) =>
    room != null &&
    room.isChannel &&
    switch (networkOf(room.network)) {
      Network.matrix || Network.telegram || Network.groupme => true,
      _ => false,
    };

/// Whether two names read the same: case, spacing and punctuation aside.
bool sameName(String a, String b) {
  final gaps = RegExp(r"[^\p{L}\p{N}]+", unicode: true);
  String bare(String s) => plainName(s).toLowerCase().replaceAll(gaps, "");
  return bare(a) == bare(b);
}

class PeopleBook {
  const new(this.contacts, this.pins);
  final List<Contact> contacts;
  final Set<String> pins;

  /// Everyone with a chat in [all], with only those of their chats.
  List<Contact> directory(List<RoomSummary> all) {
    final Set<String> allowed = all.map((r) => r.id).toSet();
    return [
      for (final p in contacts)
        if (p.routes.any((r) => allowed.contains(r.roomId)))
          p.copyWith(
            routes: p.routes.where((r) => allowed.contains(r.roomId)).toList(),
          ),
    ];
  }

  /// One row per person with a chat in [rooms]. [people] is the [directory]
  /// of [rooms] when the caller already has it. [asked] holds what was asked
  /// of a room that its summary doesn't show yet.
  List<ThreadRow> inbox(
    String me,
    List<RoomSummary> rooms, {
    Set<String> readRooms = const {},
    Map<String, RoomFlags> asked = const {},
    Iterable<Contact>? people,
  }) {
    bool muted(RoomSummary r) => asked[r.id]?.muted ?? r.muted;
    bool low(RoomSummary r) => asked[r.id]?.low ?? r.lowPriority;
    bool archived(RoomSummary r) => asked[r.id]?.archived ?? r.archived;
    bool marked(RoomSummary r) => asked[r.id]?.marked ?? r.markedUnread;
    final Map<String, RoomSummary> byId = {for (final r in rooms) r.id: r};
    // The core already lists rooms newest message first.
    // Preserve that order when selecting a merged person's preview and route.
    final Map<String, int> rank = {for (final (i, r) in rooms.indexed) r.id: i};
    final rows = <ThreadRow>[];
    for (final Contact p in people ?? directory(rooms)) {
      final List<RoomSummary> group =
          p.routes.map((r) => byId[r.roomId]).nonNulls.toList()
            ..sort((a, b) => rank[a.id]!.compareTo(rank[b.id]!));
      if (group.isEmpty) continue;
      final RoomSummary r = group.first;
      final Iterable<RoomSummary> pending = group.where(
        (room) => !readRooms.contains(room.id),
      );
      final int unread = pending.fold<int>(
        0,
        (n, room) => n + room.unread.toInt(),
      );
      rows.add(
        ThreadRow(
          contact: p,
          pinned: pins.contains(p.id),
          folder: group.every((r) => r.invite)
              ? Folder.invites
              : group.every((r) => r.isBridgeBot)
              ? Folder.bridges
              : group.every(archived)
              ? Folder.archive
              : group.every(low)
              ? Folder.low
              : Folder.inbox,
          muted: group.every(muted),
          // A manual flag keeps a read conversation bold without inflating
          // actual message counts across merged routes.
          unread: unread == 0 && pending.any(marked) ? 1 : unread,
          latest: Event(
            id: r.id,
            roomId: r.id,
            body: switch ((r.lastMessage, r.onOtherDevice)) {
              _ when r.invite => invitedTo(r),
              (final String text?, _) => plain(text),
              (null, true) => onAnotherDevice(r.network),
              _ => "",
            },
            time: DateTime.fromMillisecondsSinceEpoch(r.lastTs?.toInt() ?? 0),
            delivery: r.invite
                ? Delivery.system
                : r.lastSender != me
                ? Delivery.received
                : r.lastRead
                ? Delivery.read
                : Delivery.sent,
          ),
        ),
      );
    }
    return rows..sort(
      (a, b) => rank[a.latest.roomId]!.compareTo(rank[b.latest.roomId]!),
    );
  }
}
