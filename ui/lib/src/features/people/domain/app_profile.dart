import "dart:convert";

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:html/dom.dart";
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

  /// Matrix room IDs and user IDs have distinct sigils. Never normalize
  /// a room ID as a phone number, email address or sender.
  String? chatTitle(String roomId) => byUser[roomId]?.name;

  Typer typer(Typer t) => switch (this[t.userId]) {
    null => t,
    final AppProfile p => Typer(
      userId: t.userId,
      name: p.name,
      avatar: p.avatar ?? t.avatar,
    ),
  };

  ReplyQuote? _quote(ReplyQuote? q) => switch (this[q?.sender]) {
    null => q,
    final AppProfile p => ReplyQuote(
      eventId: q!.eventId,
      sender: q.sender,
      senderName: p.name,
      body: q.body,
      media: q.media,
    ),
  };

  /// The summary of a thread, with its people as the contacts know them.
  ThreadSummary? _thread(ThreadSummary? t) {
    if (t == null) return null;
    final ThreadReply? latest = t.latest;
    final AppProfile? last = this[latest?.sender];
    if (last == null && t.people.every((p) => this[p.userId] == null)) return t;
    return ThreadSummary(
      count: t.count,
      people: t.people.map(typer).toList(),
      latest: last == null
          ? latest
          : ThreadReply(
              eventId: latest!.eventId,
              sender: latest.sender,
              senderName: last.name,
              body: latest.body,
              ts: latest.ts,
            ),
    );
  }

  Event event(Event e) {
    final AppProfile? sender = this[e.sender];
    final ReplyQuote? reply = _quote(e.reply);
    // An emote's line names its sender, and was built from the room's
    // name: it must agree with the name above it (#233).
    final (String was, String now) = sender != null && e.kind == "emote"
        ? (
            senderLabel(e.senderName, e.sender),
            senderLabel(sender.name, e.sender),
          )
        : ("", "");
    final String? html = _mentions(
      e.html == null ? null : emoteHtmlAs(e.html!, was, now),
    );
    final ThreadSummary? thread = _thread(e.thread);
    if (sender == null &&
        identical(reply, e.reply) &&
        identical(thread, e.thread) &&
        html == e.html) {
      return e;
    }
    return e.copyWith(
      thread: thread,
      body: emoteLineAs(e.body, was, now),
      reply: reply,
      html: html,
      senderName: sender?.name ?? e.senderName,
      senderAvatar: sender?.avatar ?? e.senderAvatar,
    );
  }

  /// [html] with each mention of a contact labelled with their name. The
  /// app only ever draws an event's HTML; edits and copies use its body.
  String? _mentions(String? html) {
    if (html == null || byUser.isEmpty || !html.contains("matrix.to/#/")) {
      return html;
    }
    final DocumentFragment doc = parseFragment(html);
    var changed = false;
    for (final Element a in doc.querySelectorAll("a")) {
      final AppProfile? p = this[mentionedUser(a.attributes["href"])];
      if (p == null || a.text == p.name) continue;
      a.text = p.name;
      changed = true;
    }
    return changed ? doc.outerHtml : html;
  }
}

/// The person a matrix.to [href] names, or null when it names a room, an
/// event or nothing.
String? mentionedUser(String? href) {
  const to = "https://matrix.to/#/";
  if (href == null || !href.startsWith(to)) return null;
  try {
    final String id = Uri.decodeComponent(
      href.substring(to.length).split("?").first,
    );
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
