import "dart:collection";
import "dart:convert";

import "package:collection/collection.dart";
import "package:freezed_annotation/freezed_annotation.dart";

import "../../../shared/shown_id.dart";
import "../../../shared/untrusted_text.dart";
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

String encodeLinks(PeopleLinks p) => jsonEncode({
  "links": [for (final l in p.links) l.toList()..sort()],
  "apart": p.apart.toList()..sort(),
});

/// Shows [rooms] as one person, along with any person they were already
/// combined with by hand.
PeopleLinks combineRooms(PeopleLinks p, Set<String> rooms) {
  final joined = {...rooms};
  final rest = <Set<String>>[];
  for (final Set<String> l in p.links) {
    l.any(rooms.contains) ? joined.addAll(l) : rest.add(l);
  }
  return PeopleLinks(
    links: [...rest, joined],
    apart: p.apart.difference(joined),
  );
}

/// Shows each of [rooms] on its own again, including rooms that shared a
/// phone number or email.
PeopleLinks splitRooms(PeopleLinks p, Set<String> rooms) => PeopleLinks(
  links: [
    for (final l in p.links)
      if (!l.any(rooms.contains)) l,
  ],
  apart: {...p.apart, ...rooms},
);

/// Who an unanswered invite is listed under (#242): whoever sent it, by full
/// Matrix ID, spelled out. The name the chat gives itself is the inviter's to choose, so
/// it could be the name of somebody already here; it is only ever shown as
/// what the invite says ([invitedTo]).
String inviterName(RoomSummary invite) => switch (invite.inviter) {
  final String id => shownId(id),
  null => "Unknown sender",
};

/// What an unanswered invite says it is to.
String invitedTo(RoomSummary invite) {
  final to = invite.isSpace ? "space" : "chat";
  final String name = plainName(invite.name);
  return name.isEmpty ? "Invite to a $to" : "Invite to a $to called “$name”";
}

/// Whether two names read the same: case, spacing and punctuation aside.
bool sameName(String a, String b) {
  final gaps = RegExp(r"[^\p{L}\p{N}]+", unicode: true);
  String bare(String s) => plainName(s).toLowerCase().replaceAll(gaps, "");
  return bare(a) == bare(b);
}

class PeopleBook {
  new(
    this.contacts,
    this.pins,
    this.folders, {
    this.fromRooms = false,
    this.canonical = false,
    this.links = noLinks,
  });
  final List<Contact> contacts;
  final Set<String> pins;
  final Map<String, Folder> folders;
  final bool fromRooms;
  final bool canonical;
  final PeopleLinks links;
  List<Contact> directory(List<RoomSummary> all) {
    if (canonical) {
      final Set<String> allowed = all.map((r) => r.id).toSet();
      return [
        for (final p in contacts)
          if (p.routes.any((r) => allowed.contains(r.roomId)))
            p.copyWith(
              routes: p.routes
                  .where((r) => allowed.contains(r.roomId))
                  .toList(),
            ),
      ];
    }
    if (!fromRooms) {
      final Set<String> known = {
        for (final p in contacts)
          for (final r in p.routes) r.roomId,
      };
      final List<RoomSummary> extra = all
          .where((r) => !known.contains(r.id))
          .toList();
      if (extra.isEmpty) return contacts;
      return [
        ...contacts,
        ...PeopleBook(
          [],
          pins,
          folders,
          fromRooms: true,
          links: links,
        ).directory(extra),
      ];
    }
    // Spaces are containers, not chats; an invite to one is still there to
    // answer (#242).
    final List<RoomSummary> rooms = [
      ...all.where((r) => !r.isSpace || r.invite),
    ];
    // One person per set of DMs that share an exact phone number or email
    // (decision 8). Usernames and names never merge; groups stay their own.
    final List<int> parent = [for (var i = 0; i < rooms.length; i++) i];
    int root(int i) => parent[i] == i ? i : parent[i] = root(parent[i]);
    final owner = <String, int>{};
    for (final (i, r) in rooms.indexed) {
      // An invite's handles are the inviter's word: it stays its own row
      // until it is accepted (#242).
      if (!r.isDirect || r.invite || links.apart.contains(r.id)) continue;
      for (final String key in r.dmIdentifiers.map(mergeKey).nonNulls) {
        final int j = owner.putIfAbsent(key, () => i);
        parent[root(i)] = root(j);
      }
    }
    // Then the people combined by hand.
    final Map<String, int> index = {
      for (final (i, r) in rooms.indexed)
        if (!r.invite) r.id: i,
    };
    for (final Set<String> l in links.links) {
      final List<int> present = l.map((id) => index[id]).nonNulls.toList();
      for (final int i in present.skip(1)) {
        parent[root(i)] = root(present.first);
      }
    }
    final groups = <int, List<RoomSummary>>{};
    for (final (i, r) in rooms.indexed) {
      (groups[root(i)] ??= []).add(r);
    }
    // Two bridges to one network: their management chats say who runs each.
    final Set<Network> twice = sharedNetworks(rooms, bots: true);
    return [
      for (final g in groups.values)
        if (g case [final newest, ...])
          Contact(
            // Stable while rooms reorder: keyed by the smallest room ID.
            id: g.length == 1
                ? newest.id
                : "person:${(g.map((r) => r.id).toList()..sort()).first}",
            name: newest.invite
                ? inviterName(newest)
                : g.length == 1 && newest.isBridgeBot
                ? bridgeChatName(
                    newest,
                    hosted: twice.contains(networkOf(newest.network)),
                  )
                : g
                          .where(
                            (r) =>
                                !r.dmIdentifiers.any(
                                  (s) => s.endsWith(":${r.name}"),
                                ) &&
                                r.name.isNotEmpty,
                          )
                          .firstOrNull
                          ?.name ??
                      (newest.name.isEmpty ? newest.id : newest.name),
            // Discord guild channels belong in Channels; DMs and group
            // DMs stay in Chats.
            kind: g.any((r) => r.isChannel) ? Kind.channels : Kind.chats,
            routes: [
              for (final r in g)
                Endpoint(
                  roomId: r.id,
                  network: networkOf(r.network),
                  handle: r.dmIdentifiers.firstOrNull ?? r.id,
                ),
            ],
          ),
    ];
  }

  /// One row per person with a chat in [rooms]. [people] is the [directory]
  /// of [rooms] when the caller already has it.
  List<ThreadRow> inbox(
    String me,
    List<RoomSummary> rooms, {
    Set<String> readRooms = const {},
    Iterable<Contact>? people,
  }) {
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
          // Live rows take pins and Low from the rooms' Matrix tags.
          pinned:
              pins.contains(p.id) ||
              (!canonical && group.any((r) => r.favourite)),
          folder: group.every((r) => r.invite)
              ? Folder.invites
              : folders[p.id] ??
                    (group.every((r) => r.isBridgeBot)
                        ? Folder.bridges
                        : group.every((r) => r.archived)
                        ? Folder.archive
                        : group.every((r) => r.lowPriority)
                        ? Folder.low
                        : Folder.inbox),
          muted: group.every((r) => r.muted),
          // A manual flag keeps a read conversation bold without inflating
          // actual message counts across merged routes.
          unread: unread == 0 && pending.any((room) => room.markedUnread)
              ? 1
              : unread,
          latest: Event(
            id: r.id,
            roomId: r.id,
            body: switch ((r.lastMessage, r.localBridge)) {
              _ when r.invite => invitedTo(r),
              (final String text?, _) => plain(text),
              (null, final String local?) => onAnotherDevice(local),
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
