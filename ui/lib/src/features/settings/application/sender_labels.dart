// What a chat with several routes says about them, apart from the settings
// page that lists them, which the web app downloads later (#73).
import "package:fast_immutable_collections/fast_immutable_collections.dart";

import "../../session/domain/session.dart";
import "control.dart";
import "network_merges.dart";

/// Settings > Chats > Combine networks, and which of one chat's networks are
/// combined, saved on each of its rooms.
const String combinedKey = "combined";

/// Whether the app combines a person's networks into one timeline.
bool combinedChat(Control prefs) => prefs.value(combinedKey, true);

/// Which group each of a person's [routes] is in, by room. Those with the same
/// number share a timeline; 0 is on its own. A network with no choice of its
/// own, such as one linked later, follows the app: all in the first group, or
/// while split, each on its own but for those merged across the app. A chat
/// with a choice of its own takes no notice of merges.
///
/// A room holds false for on its own, true for the first group, or the number
/// of another.
IMap<String, int> networkGroups(Control prefs, Iterable<Endpoint> routes) {
  final bool app = combinedChat(prefs);
  // The merges that bring two of these chats together, numbered in turn. One
  // that only one network is in yet merges nothing.
  final shared = <int, int>{};
  if (!app && ownCombinedRoom(prefs, routes) == null) {
    final IMap<int, ISet<Network>> merges = networkMerges(prefs);
    final count = <int, int>{};
    for (final r in routes) {
      if (mergeOf(prefs, r.network) case final int id) {
        count[id] = (count[id] ?? 0) + 1;
        if (count[id] == 2 && merges[id]!.length > 1) {
          shared[id] = shared.length + 1;
        }
      }
    }
  }
  return IMap({
    for (final r in routes)
      r.roomId: switch (prefs.local(combinedKey, roomScope(r.roomId))) {
        final int group => group,
        final bool combined => combined ? 1 : 0,
        _ => app ? 1 : shared[mergeOf(prefs, r.network)] ?? 0,
      },
  });
}

/// The rooms of [routes] that share a timeline with [room], itself among them:
/// the one place that says what is combined with what.
ISet<String> combinedWith(
  Control prefs,
  Iterable<Endpoint> routes,
  String room,
) {
  final IMap<String, int> groups = networkGroups(prefs, routes);
  final int group = groups[room] ?? 0;
  return ISet({
    room,
    if (group != 0)
      for (final r in routes)
        if (groups[r.roomId] == group) r.roomId,
  });
}

/// The first of [routes] with a choice of its own, or null when the whole
/// chat follows the app.
String? ownCombinedRoom(Control prefs, Iterable<Endpoint> routes) => routes
    .map((r) => r.roomId)
    .where((id) => prefs.local(combinedKey, roomScope(id)) != null)
    .firstOrNull;

/// Saves [groups], as [networkGroups] gives them, as the chat's own choice for
/// each of its [routes], or with null goes back to the app's.
Future<void> setNetworkGroups(
  Control prefs,
  Iterable<Endpoint> routes,
  IMap<String, int>? groups,
) => Future.wait([
  for (final r in routes)
    prefs.set(combinedKey, switch (groups?[r.roomId]) {
      null => null,
      0 => false,
      1 => true,
      final int other => other,
    }, scope: roomScope(r.roomId)),
]);

/// The chips of a chat, each as the networks it stands for, in the order of
/// [routes]. A group the chat was given is one chip. A chat that only follows
/// the app has one for each merge and one for each other network, which pick
/// where to send; split, only what is read together shares a chip.
List<List<Endpoint>> chipGroups(Control prefs, List<Endpoint> routes) {
  final own = ownCombinedRoom(prefs, routes) != null;
  final IMap<String, int> groups = networkGroups(prefs, routes);
  final chips = <Object, List<Endpoint>>{};
  for (final r in routes) {
    final int group = groups[r.roomId]!;
    // Bridges Loom doesn't know may be different networks, and split chats
    // are read apart, so each of those is its own chip.
    final Object chip = group == 0
        ? r.roomId
        : own
        ? group
        : switch (mergeOf(prefs, r.network)) {
            final int id => mergeScope(id),
            null when r.network == Network.bridge => r.roomId,
            null => r.network,
          };
    (chips[chip] ??= []).add(r);
  }
  return chips.values.toList();
}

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
