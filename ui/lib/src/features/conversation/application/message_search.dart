import "package:hooks_riverpod/hooks_riverpod.dart";

import "../../session/domain/session.dart";
import "../domain/sender_label.dart";

/// A message a search found (#256), wherever it was found.
///
/// `id` is the row's own ID when the message came from the loaded timeline,
/// and its Matrix event ID when the server found it: the chat takes either.
/// `eventId` is the Matrix event ID wherever the message has one, which is
/// what tells the two apart from being the same message.
typedef FoundMessage = ({
  String roomId,
  String id,
  String? eventId,
  String body,
  DateTime time,

  /// Null for this account's own messages.
  String? sender,
});

/// The kinds that are a person's words. Room changes, calls and messages
/// that could not be decrypted have a line Loom wrote, not one to search.
bool _searchable(Event e) =>
    e.delivery != Delivery.system &&
    !e.kind.startsWith("state") &&
    !e.kind.startsWith("call") &&
    e.kind != "redacted" &&
    e.kind != "utd";

/// The messages of [loaded] that contain [term], newest first, whatever the
/// case. This is all an encrypted chat can be searched by: the server holds
/// only ciphertext, so what is not loaded on this device is not looked at.
List<FoundMessage> searchLoaded(Iterable<Event> loaded, String term) {
  final String needle = term.trim().toLowerCase();
  if (needle.isEmpty) return const [];
  final List<
    ({
      String body,
      String? eventId,
      String id,
      String roomId,
      String? sender,
      DateTime time,
    })
  >
  found = [
    for (final e in loaded)
      if (_searchable(e) && e.body.toLowerCase().contains(needle))
        (
          roomId: e.roomId,
          id: e.id,
          eventId: e.eventId,
          body: e.body,
          time: e.time,
          sender: e.delivery == Delivery.received ? eventSenderLabel(e) : null,
        ),
  ]..sort((a, b) => b.time.compareTo(a.time));
  return found;
}

/// The latest time a [DateTime] holds, in milliseconds. A server can date a
/// message past it, and a date that cannot be made must not take the list
/// of hits down with it.
final _latest = BigInt.from(8640000000000000);

/// The server's hits as found messages. [name] gives the name the app shows
/// for a sender in a room; [me] is this account.
List<FoundMessage> serverFound(
  Iterable<MessageHit> hits, {
  required String me,
  required String Function(String roomId, String userId) name,
}) => [
  for (final h in hits)
    (
      roomId: h.roomId,
      id: h.eventId,
      eventId: h.eventId,
      body: h.body,
      time: DateTime.fromMillisecondsSinceEpoch(
        (h.ts > _latest ? _latest : h.ts).toInt(),
        isUtc: true,
      ),
      sender: h.sender == me ? null : name(h.roomId, h.sender),
    ),
];

/// [server] and [local] hits as one list, newest first. A message both
/// found (a room searched both ways) is listed once, as the server's hit:
/// the two name it differently, so its event ID is what is compared.
List<FoundMessage> mergeFound(
  List<FoundMessage> server,
  List<FoundMessage> local,
) {
  final seen = <(String, String)>{};
  return [
    for (final m in [...server, ...local])
      if (seen.add((m.roomId, m.eventId ?? m.id))) m,
  ]..sort((a, b) => b.time.compareTo(a.time));
}

/// How many of [loaded] a device search can read, and how many it cannot
/// because this device could not decrypt them.
({int readable, int undecrypted}) searchableCount(Iterable<Event> loaded) {
  var readable = 0;
  var undecrypted = 0;
  for (final e in loaded) {
    if (e.kind == "utd") {
      undecrypted++;
    } else if (_searchable(e)) {
      readable++;
    }
  }
  return (readable: readable, undecrypted: undecrypted);
}

/// What a search of one person's chats could not look at, in plain words,
/// or null when it looked at everything (#256).
///
/// [encrypted] and [open] count the chats of each kind that have a server;
/// [serverFailed] is the server not answering for the open ones. [unsure]
/// counts the chats that look open but were kept from the server, because
/// it could not be confirmed that they are not encrypted. [readable] and
/// [undecrypted] count the messages loaded on this device in the chats
/// searched here, [since] is the oldest of them, and [complete] is every
/// such chat being loaded back to its start.
String? searchLimits({
  required int encrypted,
  required int open,
  required bool serverFailed,
  required int readable,
  required int undecrypted,
  required bool complete,
  int unsure = 0,
  String? since,
}) {
  final int onDevice = encrypted + unsure + (serverFailed ? open : 0);
  if (onDevice == 0) return null;
  final int others = open + unsure;
  final unread = encrypted == 0
      ? "The server did not answer the search."
      : others == 0
      ? encrypted == 1
            ? "This chat is end-to-end encrypted, so the server cannot "
                  "search it."
            : "These chats are end-to-end encrypted, so the server cannot "
                  "search them."
      : serverFailed
      ? "The server did not answer the search, and it cannot search "
            "end-to-end encrypted chats at all."
      : "The server cannot search end-to-end encrypted chats.";
  final kept = encrypted + open + unsure == 1
      ? "Loom could not confirm that this chat is unencrypted, so it kept "
            "the search off the server."
      : unsure == 1
      ? "Loom could not confirm that one of these chats is unencrypted, so "
            "it kept the search for it off the server."
      : "Loom could not confirm that $unsure of these chats are "
            "unencrypted, so it kept the search for them off the server.";
  final String why = [
    if (encrypted > 0 || serverFailed) unread,
    if (unsure > 0) kept,
  ].join(" ");
  final where = encrypted + unsure > 0 && open > 0 && !serverFailed
      ? "In those, Loom searched"
      : "Loom searched";
  final count = readable == 1 ? "the 1 message" : "the $readable messages";
  final scope = complete
      ? "$where $count on this device, which is all of them."
      : "$where only $count loaded on this device"
            "${since == null ? "" : ", back to $since"}. "
            "Earlier messages are not searched until they are loaded.";
  final skipped = undecrypted == 0
      ? ""
      : undecrypted == 1
      ? " 1 message this device could not decrypt was skipped."
      : " $undecrypted messages this device could not decrypt were skipped.";
  return "$why $scope$skipped";
}

/// Search hits for the chat holding any of [rooms] to step through, newest
/// first; [at] is the one to show first.
final class ChatMatches {
  const new({required this.rooms, required this.keys, required this.at});
  final Set<String> rooms;
  final List<(String, String)> keys;
  final int at;

  /// [at], kept within [keys].
  int get first => at.clamp(0, keys.length - 1);
}

/// What a search outside the chat (the contact page's, #256) found in it.
/// The chat is only ever open once, so the search hands its hits to the
/// chat that is or will be open and the chat steps through them.
class FoundInChat extends Notifier<ChatMatches?> {
  @override
  ChatMatches? build() => null;

  void show({
    required Set<String> rooms,
    required List<(String, String)> keys,
    required int at,
  }) => state = ChatMatches(rooms: rooms, keys: keys, at: at);

  /// Puts [matches] away once the chat they were handed to is done with
  /// them. Hits handed over since stay.
  void done(ChatMatches? matches) {
    if (ref.mounted && matches != null && identical(state, matches)) {
      state = null;
    }
  }
}

/// The message a tapped notification was about, for its chat to open the
/// thread it is in, if it is in one (#236). A message of the chat itself
/// needs nothing: the chat opens at its newest.
class NoticedMessage extends Notifier<({String room, String event})?> {
  @override
  ({String room, String event})? build() => null;

  void show({required String room, required String event}) =>
      state = (room: room, event: event);

  /// The message, once, for the chat of one of [rooms].
  ({String room, String event})? take(Set<String> rooms) {
    final ({String room, String event})? noticed = state;
    if (noticed == null || !rooms.contains(noticed.room)) return null;
    state = null;
    return noticed;
  }
}

final noticedMessageProvider =
    NotifierProvider<NoticedMessage, ({String room, String event})?>(
      NoticedMessage.new,
    );

final foundInChatProvider = NotifierProvider<FoundInChat, ChatMatches?>(
  FoundInChat.new,
);
