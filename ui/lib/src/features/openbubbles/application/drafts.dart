import "dart:typed_data";

import "../../media/data/media_drafts.dart";

/// Unlike Matrix text drafts in shared preferences, keep Apple text and
/// reply references in the device's encrypted draft store. The room is an
/// opaque ID including the Apple login, sending handle and recipient.
const appleTextDrafts = "local:imessage:text";

typedef AppleDraft = ({String text, String? reply});

AppleDraft readAppleDraft(List<DraftItem> saved) {
  final DraftItem? item = saved.firstOrNull;
  return (
    text: item?.caption ?? "",
    reply: item == null || item.name.isEmpty ? null : item.name,
  );
}

List<DraftItem> writeAppleDraft(String text, String? reply) => [
  if (text.isNotEmpty || reply != null)
    (
      name: reply ?? "",
      mime: "text/plain",
      bytes: Uint8List(0),
      caption: text,
      voiceMs: null,
      voiceBars: null,
    ),
];

Future<AppleDraft> loadAppleDraft(String room, {bool orAside = false}) async =>
    readAppleDraft(
      await MediaDrafts.load(appleTextDrafts, room, orAside: orAside),
    );

Future<void> saveAppleDraft(String room, String text, String? reply) =>
    MediaDrafts.save(appleTextDrafts, room, writeAppleDraft(text, reply));
