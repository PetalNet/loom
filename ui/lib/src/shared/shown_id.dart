/// A Matrix ID where the app shows it to someone. The raw ID stays what is
/// compared, copied and sent.
library;

/// [id] with whatever is not visible ASCII spelled out as `\u{202e}`, and so
/// is the backslash, so two IDs that differ never look the same. An old ID
/// may hold almost any character. The core's `shown_id` does the same.
String shownId(String id) {
  final out = StringBuffer();
  for (final int c in id.runes) {
    if (c > 0x20 && c < 0x7f && c != 0x5c) {
      out.writeCharCode(c);
    } else {
      out.write("\\u{${c.toRadixString(16)}}");
    }
  }
  return out.toString();
}

/// The part of the Matrix user ID [id] before its server, as [shownId]
/// shows it. The core's `shown_localpart` does the same.
String shownLocalpart(String id) =>
    shownId((id.startsWith("@") ? id.substring(1) : id).split(":").first);

/// [handle] as [shownId] shows it when it is a user's or a room's Matrix ID.
/// A phone number, an email or another network's handle is left alone.
String shownHandle(String handle) =>
    handle.startsWith("@") || handle.startsWith("!") ? shownId(handle) : handle;
