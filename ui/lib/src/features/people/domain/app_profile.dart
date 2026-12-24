import "dart:convert";

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:html/parser.dart" show parseFragment;

import "../../conversation/domain/sender_label.dart";
import "../../session/domain/session.dart";
import "people_book.dart";

/// How Loom shows an account that belongs to a contact: the contact's name
/// and photo, in place of the profile a room gives it.
///
/// `avatar` is a media source, or a photo kept in the address book (see
/// [contactPhoto]); null keeps the room's photo.
typedef AppProfile = ({String contactId, String name, String? avatar});

const _photoScheme = "contact:";

/// A photo stored in the address book under [field], as a media source that
/// `MatrixPhoto` and notifications can load. [hash] changes with the photo.
String contactPhoto(String field, String hash) => "$_photoScheme$field#$hash";

/// The address book field a [contactPhoto] source names, or null for any
/// other source.
String? contactPhotoField(String? source) =>
    source == null || !source.startsWith(_photoScheme)
    ? null
    : source.substring(_photoScheme.length).split("#").first;

/// The one place an account becomes a person: every screen that names or
/// pictures a user ID asks this.
///
/// For display only. Whatever is sent to a room (mentions above all) must
/// use the room's own profile, or a private contact name would leak.
extension type const Profiles(IMap<String, AppProfile> byUser) {
  static const Profiles none = Profiles(IMapConst({}));

  AppProfile? operator [](String? userId) => userId == null || byUser.isEmpty
      ? null
      : byUser[userId] ?? byUser[mergeKey(userId) ?? userId];

  Typer typer(Typer t) => switch (this[t.userId]) {
    null => t,
    final p => Typer(
      userId: t.userId,
      name: p.name,
      avatar: p.avatar ?? t.avatar,
    ),
  };

  ReplyQuote? _quote(ReplyQuote? q) => switch (this[q?.sender]) {
    null => q,
    final p => ReplyQuote(
      eventId: q!.eventId,
      sender: q.sender,
      senderName: p.name,
      body: q.body,
      media: q.media,
    ),
  };

  Event event(Event e) {
    final sender = this[e.sender];
    final reply = _quote(e.reply);
    // An emote's line names its sender, and was built from the room's
    // name: it must agree with the name above it (#233).
    final (was, now) = sender != null && e.kind == "emote"
        ? (
            senderLabel(e.senderName, e.sender),
            senderLabel(sender.name, e.sender),
          )
        : ("", "");
    final html = _mentions(
      e.html == null ? null : emoteHtmlAs(e.html!, was, now),
    );
    if (sender == null && identical(reply, e.reply) && html == e.html) return e;
    return (
      id: e.id,
      roomId: e.roomId,
      body: emoteLineAs(e.body, was, now),
      time: e.time,
      delivery: e.delivery,
      written: e.written,
      uploadPercent: e.uploadPercent,
      readAt: e.readAt,
      reactions: e.reactions,
      media: e.media,
      reply: reply,
      readers: e.readers,
      rejected: e.rejected,
      myReactions: e.myReactions,
      tapbacks: e.tapbacks,
      eventId: e.eventId,
      geo: e.geo,
      html: html,
      sender: e.sender,
      senderName: sender?.name ?? e.senderName,
      senderAvatar: sender?.avatar ?? e.senderAvatar,
      kind: e.kind,
      edited: e.edited,
    );
  }

  /// [html] with each mention of a contact labelled with their name. The
  /// app only ever draws an event's HTML; edits and copies use its body.
  String? _mentions(String? html) {
    if (html == null || byUser.isEmpty || !html.contains("matrix.to/#/")) {
      return html;
    }
    final doc = parseFragment(html);
    var changed = false;
    for (final a in doc.querySelectorAll("a")) {
      final p = this[_mentioned(a.attributes["href"])];
      if (p == null || a.text == p.name) continue;
      a.text = p.name;
      changed = true;
    }
    return changed ? doc.outerHtml : html;
  }
}

String? _mentioned(String? href) {
  const to = "https://matrix.to/#/";
  if (href == null || !href.startsWith(to)) return null;
  try {
    final id = Uri.decodeComponent(href.substring(to.length).split("?").first);
    return id.startsWith("@") ? id : null;
  } on Object {
    return null;
  }
}

String encodeProfiles(IMap<String, AppProfile> all) => jsonEncode({
  for (final MapEntry(:key, :value) in all.entries)
    key: {"c": value.contactId, "n": value.name, "a": value.avatar},
});

IMap<String, AppProfile> decodeProfiles(String raw) => IMap({
  for (final MapEntry(:key, :value)
      in (jsonDecode(raw) as Map<String, Object?>).entries)
    if (value case {"c": final String c, "n": final String n})
      key: (contactId: c, name: n, avatar: (value as Map)["a"] as String?),
});
