// What a chat's share viewer goes through (docs/shared-posts.md).
import "package:fast_immutable_collections/fast_immutable_collections.dart";

import "../../session/domain/session.dart";

/// The viewer's pages, newest first, and whether older history may still
/// bring more.
typedef ShareFeed = ({IList<Event> items, bool atStart, bool paging});

/// Whether [e] is one of the feed's: a reel or a post with something to show.
/// A story opens by itself.
bool inFeed(Event e) =>
    e.media != null &&
    (e.share?.kind == ShareKind.reel || e.share?.kind == ShareKind.post);

/// Which message a page is: item IDs are only unique within a room.
String shareKey(Event e) => "${e.roomId} ${e.id}";

/// Every reel and post in [events] (oldest first), newest first. [events] are
/// the chat's, so the feed covers the networks it has combined.
IList<Event> feedOf(Iterable<Event> events) =>
    [for (final e in events) if (inFeed(e)) e].reversed.toIList();
