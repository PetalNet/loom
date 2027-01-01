import "dart:convert";

import "../../people/application/address_book.dart";
import "../../session/domain/session.dart";
import "../domain/agent_diff.dart";

/// Account-scoped references only. Neither the title nor the plaintext is
/// copied to the address book. A new revision inherits the artifact's pin.
String galleryKey(Event e, [Deliverable? tag]) => base64Url.encode(
  utf8.encode(
    jsonEncode([
      e.roomId,
      if (tag == null) e.eventId else ...[e.sender, tag.id],
    ]),
  ),
);

typedef GalleryItem = ({
  Event event,
  String title,
  String kind,
  int rev,
  bool pinned,
});

Map<String, GalleryItem> galleryItems(
  AddressBook book,
  Iterable<Event> events,
) {
  final result = <String, GalleryItem>{};
  for (final e in events) {
    if (e.eventId == null || e.delivery == Delivery.system) continue;
    final Deliverable? tag =
        e.delivery == Delivery.received &&
            e.sender != null &&
            book.isAgentUser(e.sender!)
        ? artifact(e)
        : null;
    if (tag == null &&
        book.store.get("gallerySaved/${galleryKey(e)}") != true) {
      continue;
    }
    final String key = galleryKey(e, tag);
    if ((result[key]?.rev ?? -1) >= (tag?.rev ?? 0)) continue;
    result[key] = (
      event: e,
      title: tag?.title ?? e.body.split("\n").firstOrNull ?? "Attachment",
      kind: tag?.kind ?? (e.media == null ? "message" : "media"),
      rev: tag?.rev ?? 0,
      pinned: book.store.get("galleryPin/$key") == true,
    );
  }
  return result;
}
