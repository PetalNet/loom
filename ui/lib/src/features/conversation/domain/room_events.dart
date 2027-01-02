import "package:collection/collection.dart";

import "../../session/domain/session.dart";
import "sender_label.dart";

/// One person's rooms as one timeline, oldest first: a stable sort by time
/// of the rooms' events, earlier rooms first on a tie. Each room's timeline
/// almost always arrives in time order already, so this checks and merges in
/// linear time instead of sorting the whole history on every snapshot,
/// which made paging back slower the further back it went (#100).
///
/// A message still waiting to be sent keeps its place at the end of its room
/// (#460). It is dated when it was written, which can be before messages the
/// server already has, but it will come after them.
List<Event> byTime(List<List<Event>> rooms) {
  List<(DateTime, Event)> ordered(List<Event> room) {
    final dated = <(DateTime, Event)>[];
    var sorted = true;
    for (final e in room) {
      final DateTime? last = dated.lastOrNull?.$1;
      final bool early = last != null && e.time.isBefore(last);
      final bool unsent =
          e.eventId == null &&
          (e.delivery == Delivery.queued || e.delivery == Delivery.failed);
      dated.add((early && unsent ? last : e.time, e));
      if (early && !unsent) sorted = false;
    }
    if (sorted) return dated;
    final List<(int, (DateTime, Event))> at = [...dated.indexed]
      ..sort((a, b) {
        final int c = a.$2.$1.compareTo(b.$2.$1);
        return c != 0 ? c : a.$1 - b.$1;
      });
    return [for (final (_, e) in at) e];
  }

  final List<List<(DateTime, Event)>> runs = [
    for (final r in rooms)
      if (r.isNotEmpty) ordered(r),
  ];
  final List<int> at = List.filled(runs.length, 0);
  return [
    for (var n = runs.fold(0, (n, r) => n + r.length); n > 0; n--)
      () {
        var pick = -1;
        for (final (i, r) in runs.indexed) {
          if (at[i] < r.length &&
              (pick < 0 || r[at[i]].$1.isBefore(runs[pick][at[pick]].$1))) {
            pick = i;
          }
        }
        return runs[pick][at[pick]++].$2;
      }(),
  ];
}

/// Who has read each message, keyed by `(room, message ID)`.
///
/// In DMs, a reader's receipt sits under the last of your messages at or before
/// the event they read. In group rooms ([groupRooms]), each reader's receipt
/// sits directly under the newest message (incoming or outgoing) they read,
/// excluding their own sent messages and [self].
Map<(String, String), List<ReadReceipt>> seenAt(
  List<Event> list, {
  Set<String> groupRooms = const {},
  String? self,
}) {
  final at = <(String, String), Map<String, ReadReceipt>>{};
  final lastOwnIn = <String, Event>{};
  final groupLatest =
      <String, Map<String, ({(String, String) key, ReadReceipt receipt})>>{};
  for (final e in list) {
    if (groupRooms.contains(e.roomId)) {
      if (e.delivery == Delivery.system || e.readers.isEmpty) continue;
      final Map<String, ({(String, String) key, ReadReceipt receipt})>
      roomReaders = groupLatest[e.roomId] ??= {};
      final (String, String) key = (e.roomId, e.id);
      for (final ReadReceipt r in e.readers) {
        if (r.userId == self || r.userId == e.sender) continue;
        final ({(String, String) key, ReadReceipt receipt})? was =
            roomReaders[r.userId];
        if (was == null ||
            (r.ts ?? BigInt.zero) >= (was.receipt.ts ?? BigInt.zero)) {
          roomReaders[r.userId] = (key: key, receipt: r);
        }
      }
      continue;
    }
    if (e.delivery != Delivery.received && e.delivery != Delivery.system) {
      lastOwnIn[e.roomId] = e;
    }
    final Event? own = lastOwnIn[e.roomId];
    if (own == null || e.readers.isEmpty) continue;
    final Map<String, ReadReceipt> readers = at[(own.roomId, own.id)] ??= {};
    for (final ReadReceipt r in e.readers) {
      final ReadReceipt? was = readers[r.userId];
      if (was == null || (r.ts ?? BigInt.zero) > (was.ts ?? BigInt.zero)) {
        readers[r.userId] = r;
      }
    }
  }
  for (final Map<String, ({(String, String) key, ReadReceipt receipt})>
      roomReaders
      in groupLatest.values) {
    for (final ({(String, String) key, ReadReceipt receipt}) entry
        in roomReaders.values) {
      final Map<String, ReadReceipt> readers = at[entry.key] ??= {};
      readers[entry.receipt.userId] = entry.receipt;
    }
  }
  return {
    for (final MapEntry(:key, :value) in at.entries) key: [...value.values],
  };
}

const _messageKinds = {
  "text",
  "notice",
  "emote",
  "image",
  "video",
  "audio",
  "file",
  "sticker",
  "location",
  "poll",
};

const _deep = DeepCollectionEquality();

/// Collections from two snapshots: equal by content. Most are empty, which
/// skips the generic comparison.
bool _sameIn(Object a, Object b) => switch ((a, b)) {
  (final Map<Object?, Object?> x, final Map<Object?, Object?> y)
      when x.isEmpty && y.isEmpty =>
    true,
  (final List<Object?> x, final List<Object?> y) when x.isEmpty && y.isEmpty =>
    true,
  _ => _deep.equals(a, b),
};

/// Two snapshots of a poll say the same thing. The wire types compare their
/// lists by identity, and every snapshot brings new ones.
bool _samePoll(Poll? a, Poll? b) =>
    identical(a, b) ||
    a != null &&
        b != null &&
        a.question == b.question &&
        a.maxSelections == b.maxSelections &&
        a.revealed == b.revealed &&
        a.ended == b.ended &&
        a.answers.length == b.answers.length &&
        a.answers.indexed.every(((int, PollAnswer) at) {
          final (i, x) = at;
          final PollAnswer y = b.answers[i];
          return x.id == y.id &&
              x.text == y.text &&
              x.mine == y.mine &&
              _deep.equals(x.voters, y.voters);
        });

/// The wire type compares its people by the list's identity.
bool _sameThread(ThreadSummary? a, ThreadSummary? b) =>
    identical(a, b) ||
    a != null &&
        b != null &&
        a.count == b.count &&
        a.latest == b.latest &&
        _deep.equals(a.people, b.people);

/// Two snapshots of one timeline entry say the same thing.
bool _sameEntry(TimelineEntry a, TimelineEntry b) =>
    a.id == b.id &&
    a.body == b.body &&
    a.ts == b.ts &&
    a.written == b.written &&
    a.kind == b.kind &&
    a.isOwn == b.isOwn &&
    a.sender == b.sender &&
    a.senderName == b.senderName &&
    a.senderAvatar == b.senderAvatar &&
    a.sendState == b.sendState &&
    a.delivery == b.delivery &&
    a.eventId == b.eventId &&
    a.replyTo == b.replyTo &&
    a.edited == b.edited &&
    a.mentionsMe == b.mentionsMe &&
    a.threadRoot == b.threadRoot &&
    a.geoUri == b.geoUri &&
    a.html == b.html &&
    a.bridgeStatus == b.bridgeStatus &&
    a.editStatus == b.editStatus &&
    a.redactionStatus == b.redactionStatus &&
    a.media == b.media &&
    a.share == b.share &&
    a.reply == b.reply &&
    a.agentJson == b.agentJson &&
    a.agentParts == b.agentParts &&
    _samePoll(a.poll, b.poll) &&
    _sameThread(a.thread, b.thread) &&
    _sameIn(a.reactions, b.reactions) &&
    _sameIn(a.myReactions, b.myReactions) &&
    _sameIn(a.reactionStates, b.reactionStates) &&
    _sameIn(a.reactionBridge, b.reactionBridge) &&
    _sameIn(a.tapbacks, b.tapbacks) &&
    _sameIn(a.readBy, b.readBy) &&
    _sameIn(a.readReceipts, b.readReceipts);

DateTime? _writtenAt(TimelineEntry e) => switch (e.written) {
  final BigInt ts? => DateTime.fromMillisecondsSinceEpoch(ts.toInt()),
  null => null,
};

// The live SDK uses "sending:N" for upload progress. Old clients and the
// disk cache only know "sending", which remains a valid indeterminate state.
int? _uploadPercent(TimelineEntry entry) {
  const prefix = "sending:";
  final String? state = entry.sendState;
  if (!entry.isOwn || state == null || !state.startsWith(prefix)) return null;
  if (entry.delivery != null && entry.delivery != "sending") return null;
  final int? value = int.tryParse(state.substring(prefix.length), radix: 10);
  return value != null && value >= 0 && value <= 100 ? value : null;
}

/// The preference that shows room changes in a chat (#241), off unless the
/// user turns it on.
const roomChangesKey = "roomChanges";
const matrixOnlyKey = "roomChangesMatrixOnly";

/// Whether [kind] is a room change: someone joined, left or changed their
/// name, or the chat's own name, topic, photo or rules changed.
bool isRoomChange(String kind) => kind.startsWith("state");

/// A room's events from its timeline snapshots. Each snapshot is mostly the
/// last one again, so an entry that didn't change keeps its old event
/// without being mapped again, and its row is reused rather than rebuilt
/// (#100).
class RoomEvents {
  new(this.me, this.roomId, {this.roomChanges = false});
  final String me;
  final String roomId;

  /// Whether joins, renames and other room changes become system lines
  /// (#241). Off, they are left out as if they never happened.
  final bool roomChanges;
  var _last = <String, (TimelineEntry, Event)>{};

  List<Event> call(List<TimelineEntry> entries) {
    final Map<String, (TimelineEntry, Event)> last = _last;
    final next = <String, (TimelineEntry, Event)>{};
    final events = <Event>[];
    for (final e in entries) {
      // A room change with nothing to say has no body, and never a line.
      if (isRoomChange(e.kind) && (!roomChanges || e.body.trim().isEmpty)) {
        continue;
      }
      final (TimelineEntry, Event)? was = last[e.id];
      final Event event =
          was != null && (identical(was.$1, e) || _sameEntry(was.$1, e))
          ? was.$2
          : _event(e, was?.$2);
      next[e.id] = (e, event);
      events.add(event);
    }
    _last = next;
    return events;
  }

  Event _event(TimelineEntry e, Event? was) {
    // An emote reads as one line with its sender, wherever it is shown or
    // copied (#233).
    final String? emote = e.kind == "emote"
        ? senderLabel(e.senderName, e.sender)
        : null;
    final now = Event(
      id: e.id,
      roomId: roomId,
      body: e.kind == "utd"
          ? "Unable to decrypt this message"
          : e.kind == "redacted"
          ? "Message removed"
          : emote != null
          ? emoteLine(emote, plain(e.body))
          : plain(e.body),
      time: DateTime.fromMillisecondsSinceEpoch(e.ts.toInt()),
      delivery: !_messageKinds.contains(e.kind)
          ? Delivery.system
          : !e.isOwn
          ? Delivery.received
          : switch (e.delivery ?? e.sendState) {
              "failed" || "failed_permanent" => Delivery.failed,
              final String s when s == "sending" || s.startsWith("sending:") =>
                Delivery.queued,
              _ when e.readBy.any((id) => id != me) => Delivery.read,
              "delivered" => Delivery.delivered,
              _ => Delivery.sent,
            },
      written: _writtenAt(e),
      uploadPercent: _uploadPercent(e),
      reactions: e.reactions,
      media: e.media,
      reply: e.reply,
      readers: [
        for (final r in e.readReceipts)
          if (r.userId != me) r,
      ],
      rejected: e.delivery == "failed_permanent"
          ? (e.bridgeStatus?.message ??
                e.bridgeStatus?.reason ??
                "Not delivered")
          : null,
      myReactions: e.reactionStates,
      tapbacks: e.tapbacks,
      eventId: e.eventId,
      geo: e.geoUri,
      html: emote != null && e.html != null
          ? emoteHtml(emote, e.html!)
          : e.html,
      sender: e.sender,
      senderName: e.senderName,
      senderAvatar: e.senderAvatar,
      kind: e.kind,
      edited: e.edited,
      mentionsMe: e.mentionsMe,
      agentJson: e.agentJson,
      agentParts: e.agentParts,
      poll: _samePoll(was?.poll, e.poll) ? was?.poll : e.poll,
      threadRoot: e.threadRoot,
      thread: _sameThread(was?.thread, e.thread) ? was?.thread : e.thread,
      share: e.share,
    );
    return now == was ? was! : now;
  }
}
