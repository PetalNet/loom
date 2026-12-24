import "dart:typed_data";

import "../../media/data/media_drafts.dart";

/// Unlike Matrix text drafts in shared preferences, keep Apple text and
/// reply references in the device's encrypted draft store. The room is an
/// opaque ID including the Apple login, sending handle and recipient.
const _user = "local:imessage:text";

Future<({String text, String? reply})> loadAppleDraft(String room) async {
  final DraftItem? item = (await MediaDrafts.load(_user, room)).firstOrNull;
  return (
    text: item?.caption ?? "",
    reply: item == null || item.name.isEmpty ? null : item.name,
  );
}

Future<void> saveAppleDraft(String room, String text, String? reply) =>
    MediaDrafts.save(_user, room, [
      if (text.isNotEmpty || reply != null)
        (
          name: reply ?? "",
          mime: "text/plain",
          bytes: Uint8List(0),
          caption: text,
          voiceMs: null,
          voiceBars: null,
        ),
    ]);
