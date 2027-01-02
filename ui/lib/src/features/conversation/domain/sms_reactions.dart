import "../../networks/reaction_catalog.dart";
import "../../session/domain/session.dart";
import "emoji.dart";

const _verbs = {
  "Loved": "heart",
  "Liked": "like",
  "Disliked": "dislike",
  "Laughed at": "laugh",
  "Emphasized": "emphasize",
  "Questioned": "question",
  "Removed a heart from": "heart",
  "Removed a like from": "like",
  "Removed a dislike from": "dislike",
  "Removed a laugh from": "laugh",
  "Removed an emphasis from": "emphasize",
  "Removed a question mark from": "question",
};

// Google Messages wraps the emoji in zero-width spaces and surrounds
// parts of the SMS with hair spaces. Never strip those inside the quote.
final _quoted = RegExp(
  r'^\u200a?([^\n]{1,80}?) (?:“(.*)”|"(.*)")\u200a?$',
  dotAll: true,
);
final _symbol = RegExp(r"^\u200b?(.+?)\u200b? to$");

typedef _Reaction = ({String key, String quote, bool remove});

_Reaction? _parse(String body) {
  final RegExpMatch? match = _quoted.firstMatch(body);
  if (match == null) return null;
  final String verb = match[1]!;
  final String? key = tapbacks[_verbs[verb]] ?? _symbol.firstMatch(verb)?[1];
  if (key == null || !singleEmoji.hasMatch(key)) return null;
  String quote = match[2] ?? match[3]!;
  if (quote.startsWith("\u200a")) quote = quote.substring(1);
  if (quote.endsWith("\u200a")) quote = quote.substring(0, quote.length - 1);
  return (key: key, quote: quote, remove: verb.startsWith("Removed "));
}

/// Project incoming Google Voice SMS onto earlier events before merging
/// rooms. Keep the source timeline intact for sync, receipts and pagination.
List<Event> hydrateSmsReactions(Network network, List<Event> events) {
  if (network != Network.voice) return events;
  final byId = <String, int>{};
  final byText = <String, int?>{};
  final hidden = <int>{};
  final additions = <int, Map<String, String>>{};
  for (final (index, event) in events.indexed) {
    if (event.threadRoot != null || event.kind == "redacted") continue;
    final String? sender = event.sender;
    final bool text =
        event.kind == "text" &&
        event.media == null &&
        event.poll == null &&
        event.geo == null &&
        event.share == null;
    if (text &&
        event.delivery == Delivery.received &&
        sender != null &&
        sender.isNotEmpty &&
        event.html == null &&
        !event.edited &&
        !event.mentionsMe &&
        event.thread == null &&
        event.reactions.isEmpty &&
        event.agentJson == null &&
        event.agentParts == null) {
      final _Reaction? reaction = _parse(event.body);
      if (reaction != null) {
        final ReplyQuote? reply = event.reply;
        final int? target = reply == null
            ? byText[reaction.quote]
            : byId[reply.eventId];
        if (target == null) continue;
        final Event prior = events[target];
        if (prior.roomId != event.roomId ||
            prior.time.isAfter(event.time) ||
            (reaction.quote.trim().isNotEmpty &&
                reaction.quote != prior.body)) {
          continue;
        }
        final Map<String, String> pending = additions.putIfAbsent(
          target,
          () => {},
        );
        if (reaction.remove) {
          if (pending[sender] != reaction.key) continue;
          pending.remove(sender);
        } else {
          pending[sender] = reaction.key;
        }
        hidden.add(index);
        continue;
      }
    }
    if (event.eventId case final id?) byId[id] = index;
    if (text && event.body.trim().isNotEmpty) {
      byText.update(event.body, (_) => null, ifAbsent: () => index);
    }
  }
  if (hidden.isEmpty) return events;
  return [
    for (final (index, event) in events.indexed)
      if (!hidden.contains(index)) _merge(event, additions[index]),
  ];
}

Event _merge(Event event, Map<String, String>? pending) {
  if (pending == null || pending.isEmpty) return event;
  final Map<String, List<String>> reactions = {...event.reactions};
  for (final MapEntry(key: sender, value: key) in pending.entries) {
    final List<String> existing = reactions[key] ?? const <String>[];
    if (!existing.contains(sender)) reactions[key] = [...existing, sender];
  }
  return event.copyWith(reactions: reactions);
}
