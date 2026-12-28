import "dart:ui";

/// Android has no tab icon.
const void Function({
  required bool unread,
  required Color light,
  required Color dark,
})?
showTabUnread = null;
