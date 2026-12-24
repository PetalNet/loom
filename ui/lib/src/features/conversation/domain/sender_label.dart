import "dart:convert";

import "../../../shared/shown_id.dart";
import "../../session/domain/session.dart";

final _handleScheme = RegExp("^(?:tel:|mailto:)", caseSensitive: false);

/// Strips `tel:` / `mailto:` URI schemes from a display string if present,
/// leaving real display names (including `@handles`) untouched.
String _stripHandleScheme(String? raw) {
  final String trimmed = raw?.trim() ?? "";
  if (trimmed.isEmpty) return "";
  return trimmed.replaceFirst(_handleScheme, "").trim();
}

/// Readable fallback for a raw sender identifier: strips `tel:` / `mailto:`
/// schemes, or gives the localpart of a Matrix user ID (`@user:server`) with
/// nothing in it hidden.
/// Never collapses `tel:+1...` or `mailto:...` down to `"tel"` or `"mailto"`.
String formatSenderId(String? id) {
  final String trimmed = id?.trim() ?? "";
  if (trimmed.isEmpty) return "";
  if (_handleScheme.hasMatch(trimmed)) {
    return trimmed.replaceFirst(_handleScheme, "").trim();
  }
  if (trimmed.startsWith("@")) {
    return shownLocalpart(trimmed);
  }
  return trimmed;
}

/// Display label for an [Event]'s sender in group chats, lightboxes, etc.
String eventSenderLabel(Event e) => senderLabel(e.senderName, e.sender);

/// A sender's display [name], or a readable form of their [id].
String senderLabel(String? name, String? id) {
  final String named = _stripHandleScheme(name);
  if (named.isNotEmpty) return named;
  final String fromId = formatSenderId(id);
  return fromId.isNotEmpty ? fromId : "?";
}

/// An emote (`/me waves`) as its line, "* Name waves" (#233).
String emoteLine(String name, String body) => "* $name $body";

/// An emote's HTML with the same "* Name " lead, inside its first paragraph
/// so the two stay on one line.
String emoteHtml(String name, String html) {
  final lead = "* ${const HtmlEscape(HtmlEscapeMode.element).convert(name)} ";
  final Match? p = _leadingParagraph.matchAsPrefix(html);
  return p == null
      ? "$lead$html"
      : "${html.substring(0, p.end)}$lead${html.substring(p.end)}";
}

/// An [emoteLine] that names [was], naming [now] instead: a contact's name
/// replaces the room's after the line is built (#233).
String emoteLineAs(String line, String was, String now) {
  final String lead = emoteLine(was, "");
  return was == now || !line.startsWith(lead)
      ? line
      : emoteLine(now, line.substring(lead.length));
}

/// [emoteLineAs] for an [emoteHtml].
String emoteHtmlAs(String html, String was, String now) {
  String lead(String name) =>
      "* ${const HtmlEscape(HtmlEscapeMode.element).convert(name)} ";
  final int at = _leadingParagraph.matchAsPrefix(html)?.end ?? 0;
  final String old = lead(was);
  return was == now || !html.startsWith(old, at)
      ? html
      : "${html.substring(0, at)}${lead(now)}"
            "${html.substring(at + old.length)}";
}

final _leadingParagraph = RegExp(r"\s*<p(?:\s[^>]*)?>", caseSensitive: false);

/// Resolves the sender header for a [ReplyQuote] pill above a reply bubble.
///
/// Returns `null` when the quoted message is from the current user ([me]) or
/// when no sender can be determined.
/// - In a 1:1 DM ([groupRoom] is `false`), prefers [peerName] (the contact's
///   resolved display name from the address book / merged chat), falling back
///   to the quote's or original event's sender name or cleaned handle.
/// - In a group ([groupRoom] is `true`), uses the quote's or original event's
///   sender name, falling back to [formatSenderId] (never [peerName], which is
///   the group's title, and never `"tel"` / `"mailto"`).
String? replyQuoteSenderName(
  ReplyQuote quote, {
  required String me,
  required bool groupRoom,
  Event? original,
  String? peerName,
}) {
  final String? sender = quote.sender ?? original?.sender;
  final bool mine =
      (quote.sender != null && quote.sender == me) ||
      (quote.sender == null && original?.sender == me);
  if (mine) return null;

  final bool hasKnownSender =
      quote.sender != null ||
      _stripHandleScheme(quote.senderName).isNotEmpty ||
      (original != null && original.delivery == Delivery.received);
  if (!hasKnownSender) return null;

  if (!groupRoom) {
    final String contact = _stripHandleScheme(peerName);
    if (contact.isNotEmpty) return contact;
  }

  for (final String candidate in [
    _stripHandleScheme(quote.senderName),
    _stripHandleScheme(original?.senderName),
    formatSenderId(sender),
  ]) {
    if (candidate.isNotEmpty) return candidate;
  }
  return null;
}

/// Resolves the sender label in the composer's reply bar above the text field.
///
/// Own messages show `"You"`. Incoming messages show their sender name (using
/// [peerName] in a 1:1 DM when the message only carries a raw `tel:`/`mailto:`
/// handle), or `null` when the event carries no sender name at all so the bar
/// shows only the message preview.
String? replyBarSenderName(
  Event target, {
  required bool groupRoom,
  String? peerName,
}) {
  if (target.delivery != Delivery.received) return "You";
  final String named = _stripHandleScheme(target.senderName);
  if (named.isEmpty) return null;
  if (!groupRoom &&
      target.sender != null &&
      _handleScheme.hasMatch(target.sender!.trim()) &&
      named == formatSenderId(target.sender)) {
    final String contact = _stripHandleScheme(peerName);
    if (contact.isNotEmpty) return contact;
  }
  return named;
}
