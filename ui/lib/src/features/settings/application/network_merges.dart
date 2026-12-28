import "package:fast_immutable_collections/fast_immutable_collections.dart";

import "../../session/domain/session.dart";
import "control.dart";

// Networks merged across the whole app: each shows as one wherever networks
// are picked at the top, and its chats share a timeline, while the message
// field still says which network a message goes to. None until the user makes
// one. A chat's own choice on its Combine networks page comes first.

/// Where a merge's name and icon are kept, as an account's are.
String mergeScope(int id) => "merge:$id";

String _network(Network n) => "network:${n.name}";

/// The merge [n] is in. A bridge Loom doesn't know may be any network, so it
/// is in none.
int? mergeOf(Control prefs, Network n) =>
    n == Network.bridge ? null : prefs.local("merge", _network(n)) as int?;

/// Every merge's networks, by its id.
IMap<int, ISet<Network>> networkMerges(Control prefs) {
  final merges = <int, Set<Network>>{};
  for (final Network n in Network.values) {
    if (mergeOf(prefs, n) case final int id) (merges[id] ??= {}).add(n);
  }
  return IMap({
    for (final MapEntry(:key, :value) in merges.entries) key: value.lock,
  });
}

/// What a merge is called until it is given a name.
String unnamedMerge(Control prefs, int id) =>
    [for (final n in networkMerges(prefs)[id] ?? const <Network>{}) n.label]
        .join(" + ");

String mergeName(Control prefs, int id) =>
    prefs.local("name", mergeScope(id)) as String? ?? unnamedMerge(prefs, id);

/// The icon chosen for a merge, for `customMark`, or nothing.
String mergeIcon(Control prefs, int id) =>
    prefs.local("iconData", mergeScope(id)) as String? ?? "";

/// Puts [n] in the merge [id], or with null takes it out.
Future<void> setMerge(Control prefs, Network n, int? id) =>
    prefs.set("merge", id, scope: _network(n));

/// Takes the merge [id] apart and forgets its name and icon.
Future<void> unmerge(Control prefs, int id) => Future.wait([
  for (final n in networkMerges(prefs)[id] ?? const <Network>{})
    setMerge(prefs, n, null),
  prefs.set("name", null, scope: mergeScope(id)),
  prefs.set("iconData", null, scope: mergeScope(id)),
]);

/// What stands for a chip of [routes] that are all in one merge, across more
/// than one of its networks. Null for any other chip.
({String name, String icon})? mergeShown(Control prefs, List<Endpoint> routes) {
  final int? id = mergeOf(prefs, routes.first.network);
  return id == null ||
          routes.map((r) => r.network).toSet().length < 2 ||
          routes.any((r) => mergeOf(prefs, r.network) != id)
      ? null
      : (name: mergeName(prefs, id), icon: mergeIcon(prefs, id));
}

/// The merge a Search filter narrows to, when it is one and not a login.
int? filteredMerge(String account) =>
    account.startsWith("merge:") ? int.tryParse(account.substring(6)) : null;
