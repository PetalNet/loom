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
  final id = archiveRoomId(chat);
  final last = chat.messages.last;
  final scope = roomScope(id);
  return RoomSummary(
    id: id,
    name: chat.title,
    network: "imessage",
    isDirect: false,
    dmIdentifiers: const [],
    lastSender: last.mine ? me : last.sender,
    lastMessage: last.text.isEmpty && last.hasAttachments
        ? "Attachment unavailable"
        : last.text,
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
  );
}

List<Event> archiveEvents(OpenBubblesNetwork network, String me, String id) {
  final chat = network.backup?.chats
      .where((c) => archiveRoomId(c) == id)
      .firstOrNull;
  if (chat == null) return const [];
  return [
    for (final m in chat.messages)
      (
        id: m.id,
        eventId: null,
        roomId: id,
        time: m.time,
        body: m.text.isEmpty && m.hasAttachments
            ? "Attachment unavailable"
            : m.text,
        delivery: m.mine ? Delivery.sent : Delivery.received,
        sender: m.mine ? me : m.sender,
        senderName: m.mine ? null : m.sender,
        senderAvatar: null,
        reactions: const <String, List<String>>{},
        myReactions: const <String, String>{},
        tapbacks: const <String, Tapback>{},
        readers: const <ReadReceipt>[],
        media: null,
        reply: null,
        readAt: null,
        rejected: null,
        written: null,
        uploadPercent: null,
        kind: "text",
        html: null,
        geo: null,
        edited: false,
      ),
  ];
}

List<RoomSummary> localSummaries(
  OpenBubblesNetwork network,
  String me,
  Control prefs,
) {
  final ids = indexedRoomIds(network);
  final results = <RoomSummary>[];
  for (final entry in network.chats.entries) {
    final d = entry.key;
    final id = ids[d]!;
    final scope = roomScope(id);
    final read = prefs.local("readThrough", scope) as int? ?? 0;
    var unread = 0;
    Wire? last;
    for (final item in entry.value.entries) {
      if (prefs.local("hidden.${item.key}", scope) == true) continue;
      final row = item.value;
      final t = row["time"]! as int;
      if (last == null || t >= (last["time"]! as int)) last = row;
      if (row["mine"] == false &&
          row["status"] != "historical" &&
          row["unsent"] != true &&
          t > read) {
        unread++;
      }
    }
    // An explicitly chosen recipient can have an empty history.
    final time = last?["time"] as int? ?? 0;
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
      ),
    );
  }
  return results;
}
