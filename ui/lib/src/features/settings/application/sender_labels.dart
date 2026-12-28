// What a chat with several routes says about them, apart from the settings
// page that lists them, which the web app downloads later (#73).
import "package:fast_immutable_collections/fast_immutable_collections.dart";

import "../../session/domain/session.dart";
import "control.dart";

/// Settings > Chats > Combine networks, and which of one chat's networks are
/// combined, saved on each of its rooms.
const String combinedKey = "combined";

/// Whether the app combines a person's networks into one timeline.
bool combinedChat(Control prefs) => prefs.value(combinedKey, true);

/// The rooms of a person's [routes] that share one timeline. A network with no
/// choice of its own, such as one linked later, follows the app.
ISet<String> combinedRooms(Control prefs, Iterable<Endpoint> routes) => ISet({
  for (final r in routes)
    if (prefs.value(combinedKey, true, scope: roomScope(r.roomId))) r.roomId,
});

/// The first of [routes] with a choice of its own, or null when the whole
/// chat follows the app.
String? ownCombinedRoom(Control prefs, Iterable<Endpoint> routes) => routes
    .map((r) => r.roomId)
    .where((id) => prefs.local(combinedKey, roomScope(id)) != null)
    .firstOrNull;

/// Saves the [rooms] that share a timeline as the chat's own choice for each
/// of its [routes], or with null goes back to the app's.
Future<void> setCombinedRooms(
  Control prefs,
  Iterable<Endpoint> routes,
  ISet<String>? rooms,
) => Future.wait([
  for (final r in routes)
    prefs.set(
      combinedKey,
      rooms?.contains(r.roomId),
      scope: roomScope(r.roomId),
    ),
]);

/// These labels are only for presentation. Two chats on one network are told
/// apart by what is known about each, never by a number in front (#427):
/// the name chosen for the account or who runs its bridge ([Control.label]),
/// then the login that sends, then the number or address the chat goes to.
/// A recipient handle alone never identifies the account that will send, so
/// it is worded "to …". Only chats nothing tells apart are counted, after
/// the name, in an order that stays put as messages reorder the chip row.
Map<String, String> senderLabels(
  Control prefs,
  List<Endpoint> routes, {
  required String? Function(String room) senderLabel,
}) {
  final Map<String, String> result = {
    for (final r in routes) r.roomId: prefs.label(r.roomId, r.network.label),
  };
  // Adds what [detail] knows to every label another chat shares.
  void tell(String? Function(Endpoint route) detail) {
    final Map<String, String> before = Map.of(result);
    for (final r in routes) {
      final String name = before[r.roomId]!;
      final Iterable<Endpoint> same = routes.where(
        (a) => before[a.roomId] == name,
      );
      if (same.length < 2) continue;
      // A detail every one of them shares tells nothing.
      if (same.map(detail).toSet().length < 2) continue;
      if (detail(r) case final more?) result[r.roomId] = "$name · $more";
    }
  }

  String? clean(String? text) => switch (text?.trim()) {
    final String t? when t.isNotEmpty => t,
    _ => null,
  };
  tell((r) => clean(senderLabel(r.roomId)));
  tell((r) {
    final String h = r.handle;
    if (!h.startsWith("tel:") && !h.startsWith("mailto:")) return null;
    final String? to = clean(h.substring(h.indexOf(":") + 1));
    return to == null ? null : "to $to";
  });
  final Map<String, String> settled = Map.of(result);
  for (final r in routes) {
    final String name = settled[r.roomId]!;
    final List<Endpoint> same =
        routes.where((a) => settled[a.roomId] == name).toList()
          ..sort((a, b) => a.roomId.compareTo(b.roomId));
    final int place = same.indexWhere((a) => a.roomId == r.roomId);
    if (place > 0) result[r.roomId] = "$name (${place + 1})";
  }
  return result;
}
