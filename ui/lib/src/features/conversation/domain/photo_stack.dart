// Which photos of a timeline draw together as one stack (#399, #62).
import "../../session/domain/session.dart";

/// Photos stack only when each was sent within this of the one before, so
/// two photos an hour apart stay two messages even with nothing between.
const stackWindow = Duration(seconds: 60);

/// A photo or video that can sit in a stack: nothing of its own to show
/// beside the picture, so no caption, no reply and no failed send. A sticker
/// is a cut-out drawn on its own (#238), never a photo of a stack.
bool _stackable(Event e) {
  final MediaInfo? media = e.media;
  if (media == null || e.kind == "sticker") return false;
  final String mime = media.mimetype ?? "";
  return (mime.startsWith("image/") || mime.startsWith("video/")) &&
      e.kind != "audio" &&
      e.delivery != Delivery.failed &&
      e.delivery != Delivery.system &&
      e.reply == null &&
      (media.caption?.trim().isEmpty ?? true);
}

/// Whether [b], the message right after [a], joins [a]'s stack: the same
/// person in the same room, on the same day, sent close together.
bool stacksWith(Event a, Event b) =>
    _stackable(a) &&
    _stackable(b) &&
    a.roomId == b.roomId &&
    a.sender == b.sender &&
    (a.delivery == Delivery.received) == (b.delivery == Delivery.received) &&
    a.time.year == b.time.year &&
    a.time.month == b.time.month &&
    a.time.day == b.time.day &&
    b.time.difference(a.time).abs() < stackWindow;

/// The stacks in [list] (oldest first), by the index of each stack's first
/// photo, with how many photos it holds. A photo on its own is not a stack.
Map<int, int> photoStacks(List<Event> list) {
  final stacks = <int, int>{};
  var i = 0;
  while (i < list.length) {
    int end = i + 1;
    while (end < list.length && stacksWith(list[end - 1], list[end])) {
      end++;
    }
    if (end - i > 1) stacks[i] = end - i;
    i = end;
  }
  return stacks;
}
