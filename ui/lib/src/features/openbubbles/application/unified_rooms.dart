import "dart:convert";

import "package:crypto/crypto.dart";

import "../../session/domain/session.dart";
import "../../settings/application/control.dart";
import "../data/backup.dart";
import "contacts.dart";
import "network.dart";

bool isArchive(String id) => id.startsWith("$localApple:archive:");
String archiveRoomId(BackupChat chat) =>
    "$localApple:archive:${sha256.convert(utf8.encode(chat.id))}";

List<RoomSummary> archiveSummaries(
  OpenBubblesNetwork network,
  String me,
  Control prefs,
) => [
  for (final chat in network.backup?.chats ?? const <BackupChat>[])
    if (chat.messages.isNotEmpty) _archiveSummary(chat, me, prefs),
];

RoomSummary _archiveSummary(BackupChat chat, String me, Control prefs) {
  final String id = archiveRoomId(chat);
  final BackupMessage last = chat.messages.last;
  final String scope = roomScope(id);
  return RoomSummary(
    id: id,
    name: chat.title,
    network: "imessage",
    isDirect: false,
    dmIdentifiers: const [],
    lastSender: last.mine ? me : last.sender,
    lastMessage: _archiveBody(last),
    lastTs: BigInt.from(last.time.millisecondsSinceEpoch),
    previewSettled: true,
    lastRead: false,
    unread: BigInt.zero,
    markedUnread: prefs.local("markedUnread", scope) == true,
    favourite: prefs.local("favourite", scope) == true,
    archived: prefs.local("archived", scope) == true,
    muted: prefs.local("muted", scope) == true,
    lowPriority: prefs.local("lowPriority", scope) == true,
    encrypted: true,
    invite: false,
    isSpace: false,
    isChannel: false,
    isBridgeBot: false,
    faces: const [],
    reactions: false,
    threads: false,
    polls: false,
  );
}

String _archiveBody(BackupMessage m) =>
    m.text.isEmpty && m.hasAttachments ? "Attachment unavailable" : m.text;

List<Event> archiveEvents(OpenBubblesNetwork network, String me, String id) {
  final BackupChat? chat = network.backup?.chats
      .where((c) => archiveRoomId(c) == id)
      .firstOrNull;
  if (chat == null) return const [];
  final Map<String, BackupMessage> byId = {
    for (final m in chat.messages) m.id.toLowerCase(): m,
  };
  ReplyQuote? quote(String? answered) {
    if (answered == null) return null;
    final BackupMessage? m = byId[answered.toLowerCase()];
    return ReplyQuote(
      eventId: m?.id ?? answered,
      sender: m == null
          ? null
          : m.mine
          ? me
          : m.sender,
      senderName: m == null || m.mine ? null : m.sender,
      body: m == null ? null : _archiveBody(m),
    );
  }

  return [
    for (final m in chat.messages)
      Event(
        id: m.id,
        roomId: id,
        time: m.time,
        body: _archiveBody(m),
        reply: quote(m.replyTo),
        delivery: m.mine ? Delivery.sent : Delivery.received,
        sender: m.mine ? me : m.sender,
        senderName: m.mine ? null : m.sender,
      ),
  ];
}

List<RoomSummary> localSummaries(
  OpenBubblesNetwork network,
  String me,
  Control prefs,
) {
  final Map<Direct, String> ids = indexedRoomIds(network);
  final results = <RoomSummary>[];
  for (final MapEntry<Direct, Map<String, Wire>> entry
      in network.chats.entries) {
    final Direct d = entry.key;
    final String id = ids[d]!;
    final String scope = roomScope(id);
    final int read = prefs.local("readThrough", scope) as int? ?? 0;
    var unread = 0;
    Wire? last;
    for (final MapEntry<String, Wire> item in entry.value.entries) {
      if (prefs.local("hidden.${item.key}", scope) == true) continue;
      final Wire row = item.value;
      final t = row["time"]! as int;
      if (last == null || t >= (last["time"]! as int)) last = row;
      if (row["mine"] == false &&
          row["status"] != "historical" &&
          row["unsent"] != true &&
          t > read) {
        unread++;
      }
    }
    // An explicitly chosen recipient can have an empty history. One with an
    // unsent draft is as recent as that.
    final int time = last?["time"] as int? ?? network.waitingSince(d) ?? 0;
    results.add(
      RoomSummary(
        id: id,
        name: appleHandleLabel(d.peer),
        network: "imessage",
        isDirect: true,
        dmIdentifiers: [d.peer],
        lastSender: last == null
            ? null
            : last["mine"] == true
            ? me
            : d.peer,
        lastMessage: last == null ? "" : localBody(last),
        lastTs: BigInt.from(time),
        previewSettled: true,
        lastRead: last?["receipt"] == "read",
        unread: BigInt.from(unread),
        markedUnread: prefs.local("markedUnread", scope) == true,
        favourite: prefs.local("favourite", scope) == true,
        archived:
            prefs.local("archived", scope) == true &&
            time <= (prefs.local("archiveThrough", scope) as int? ?? 0),
        muted: prefs.local("muted", scope) == true,
        lowPriority: prefs.local("lowPriority", scope) == true,
        encrypted: true,
        invite: false,
        isSpace: false,
        isChannel: false,
        isBridgeBot: false,
        faces: const [],
        reactions: true,
        threads: false,
        polls: false,
      ),
    );
  }
  return results;
}
