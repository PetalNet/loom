import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../components/identity.dart";
import "../../../components/merge_mark.dart";
import "../../../components/network_mark.dart";
import "../../../components/settings_rows.dart";
import "../../networks/registry.dart" show unifiedRoomsProvider;
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../application/control.dart";
import "../application/network_merges.dart";
import "network_groups.dart";

/// The groups of networks across the app: what is in each, and what it is
/// called and shown as. The one place they are made.
class NetworkMergesPage extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final Control prefs = ref.watch(controlProvider(session));
    // A group is two networks or more.
    final Map<int, Set<Network>> groups = {
      for (final MapEntry(:key, :value) in networkMerges(prefs).entries)
        if (value.length > 1) key: value.unlockView,
    };
    String? named(int id) => prefs.local("name", mergeScope(id)) as String?;
    // Those without a name of their own, lettered apart when there are two.
    final List<int> unnamed = [
      for (final int id in groups.keys)
        if (named(id) == null) id,
    ]..sort();
    // What the account's chats are on. Unknown bridges can't be grouped.
    final Set<Network> present = {
      for (final r
          in ref.watch(unifiedRoomsProvider(session)).value ?? <RoomSummary>[])
        networkOf(r.network),
      for (final g in groups.values) ...g,
    }..remove(Network.bridge);
    return Scaffold(
      appBar: AppBar(title: const Text("Network groups")),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            NetworkGroupCards<Network>(
              all: [
                for (final n in Network.values)
                  if (present.contains(n)) n,
              ],
              groups: groups,
              heading: (id) =>
                  named(id) ??
                  groupHeading("Group", unnamed.indexOf(id), unnamed.length),
              look: (n) =>
                  (title: n.label, detail: null, leading: Mark(n, size: 24)),
              identity: (id) => SettingsRow(
                "Name and icon",
                leading: ExcludeSemantics(
                  child: MergeMark(
                    networks: groups[id]!,
                    icon: mergeIcon(prefs, id),
                  ),
                ),
                onTap: () => editIdentity(
                  c,
                  prefs,
                  mergeScope(id),
                  groups[id]!.first,
                  title: "Network group",
                  unnamedAs: unnamedMerge(prefs, id),
                  // However many there are, they take one icon's height and
                  // leave the name room.
                  original: (size) => SizedBox(
                    width: size * 1.5,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: MergeMark(networks: groups[id]!, size: size),
                    ),
                  ),
                ),
              ),
              onAdd: (group, networks) async {
                final int id = group ?? freeGroup(groups.keys);
                // A group of one can have left its name and icon here.
                if (group == null) await unmerge(prefs, id);
                await Future.wait([
                  for (final n in networks) setMerge(prefs, n, id),
                ]);
              },
              onRemove: (id, n) => groups[id]!.length > 2
                  ? setMerge(prefs, n, null)
                  : unmerge(prefs, id),
              onUngroup: (id) => unmerge(prefs, id),
            ),
            const SettingsNote(
              Symbols.call_merge_rounded,
              "A group shows as one chip in chats and in Search, with one timeline. You still pick which network to send on. A chat's own Combine networks choice comes first.",
            ),
          ],
        ),
      ),
    );
  }
}
