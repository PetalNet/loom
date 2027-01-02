import "dart:convert";

import "../../people/application/address_book.dart";
import "../../session/domain/session.dart";
import "../domain/agent_diff.dart";
import "../domain/piece_history.dart";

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
  PieceHistory? piece,
  List<AgentDiff> diffs,
});

Map<String, GalleryItem> galleryItems(
  AddressBook book,
  Iterable<Event> events,
) {
  final result = <String, GalleryItem>{};
  final Set<String> enabled = {
    for (final room in book.rooms)
      if (room.encrypted && book.piecesEnabled(room.id)) room.id,
  };
  final List<Event> loaded = events
      .where((e) => e.eventId != null && e.delivery != Delivery.system)
      .toList();
  final index = PieceIndex(
    loaded,
    enabled: enabled.contains,
    trusted: book.isAgentUser,
  );
  final changes = <PieceLocation, List<AgentDiff>>{};
  for (final ({PieceLocation home, AgentDiff file}) change in index.changes) {
    (changes[change.home] ??= []).add(change.file);
  }
  // A tagged widget keeps the original artifact identity across UI patches.
  final tags = <PieceKey, Deliverable>{};
  for (final ({PieceLocation home, Deliverable tag}) entry
      in index.artifacts.values) {
    final PieceHistory? history = index.links[entry.home];
    if (history != null) tags[history.key] = entry.tag;
  }
  for (final e in loaded) {
    final PieceLocation source = (room: e.roomId, event: e.eventId!);
    final PieceHistory? history = index.links[source];
    final List<AgentDiff> diffs = changes[source] ?? const [];
    final Deliverable? tag =
        e.delivery == Delivery.received &&
            e.sender != null &&
            book.isAgentUser(e.sender!)
        ? artifact(e)
        : null;
    final saved = book.store.get("gallerySaved/${galleryKey(e)}") == true;
    final bool current =
        history != null && history.current.source == source.event;
    final Deliverable? identity = current ? tags[history.key] ?? tag : tag;
    if (!current && diffs.isEmpty && tag == null && !saved) continue;
    if (history != null && !current && diffs.isEmpty && !saved) continue;
    final String key = current && identity == null
        ? base64Url.encode(
            utf8.encode(jsonEncode([e.roomId, e.sender, "ui", history.key.id])),
          )
        : galleryKey(e, identity);
    final int rev = identity?.rev ?? (current ? history.current.rev : 0);
    if ((result[key]?.rev ?? -1) >= rev) continue;
    final String first = e.body.split("\n").first.trim();
    result[key] = (
      event: e,
      piece: current ? history : null,
      diffs: diffs,
      title:
          identity?.title ??
          (current
              ? history.current.title
              : diffs.isNotEmpty
              ? diffs.first.file
              : first.isEmpty
              ? "Attachment"
              : first),
      kind: current
          ? history.kind
          : diffs.isNotEmpty
          ? "diff"
          : identity?.kind ?? (e.media == null ? "message" : "media"),
      rev: rev,
      pinned: book.store.get("galleryPin/$key") == true,
    );
  }
  return result;
}
