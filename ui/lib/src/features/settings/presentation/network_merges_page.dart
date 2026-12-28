import "dart:async";

import "package:fast_immutable_collections/fast_immutable_collections.dart";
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

/// The networks merged across the app: which are in each merge, and what it
/// is called and shown as. The one place merges are made.
class NetworkMergesPage extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<NetworkMergesPage> createState() => _NetworkMergesPageState();
}

class _NetworkMergesPageState extends ConsumerState<NetworkMergesPage> {
  /// A merge just started, which no network is in yet.
  int? _draft;

  @override
  Widget build(BuildContext c) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final Control prefs = ref.watch(controlProvider(session));
    final IMap<int, ISet<Network>> merges = networkMerges(prefs);
    // What the account's chats are on. Unknown bridges can't be merged.
    final Set<Network> present = {
      for (final r
          in ref.watch(unifiedRoomsProvider(session)).value ?? <RoomSummary>[])
        networkOf(r.network),
    }..remove(Network.bridge);
    final List<Network> free = [
      for (final n in Network.values)
        if (present.contains(n) && mergeOf(prefs, n) == null) n,
    ];
    final List<int> ids = {...merges.keys, ?_draft}.toList()..sort();
    return Scaffold(
      appBar: AppBar(title: const Text("Merged networks")),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            for (final id in ids) _merge(c, prefs, id, merges[id], free),
            if (free.length > 1 && ids.every(merges.containsKey))
              SettingsGroup(null, [
                SettingsRow(
                  "New merged network",
                  leading: const Icon(Symbols.add_rounded),
                  onTap: () {
                    final int id = ids.isEmpty ? 1 : ids.last + 1;
                    // One emptied by its switches can have left these.
                    unawaited(prefs.clear(mergeScope(id)));
                    setState(() => _draft = id);
                  },
                ),
              ]),
            const SettingsNote(
              Symbols.call_merge_rounded,
              "Merged networks show as one at the top of chats and in Search, and share a timeline. The line above the message field still picks which one a message goes to. A chat's own Combine networks choice comes first.",
            ),
          ],
        ),
      ),
    );
  }

  Widget _merge(
    BuildContext c,
    Control prefs,
    int id,
    ISet<Network>? merged,
    List<Network> free,
  ) {
    final ISet<Network> members = merged ?? const ISetConst({});
    return SettingsGroup(
      members.length > 1 ? mergeName(prefs, id) : "New merged network",
      [
        for (final n in Network.values)
          if (members.contains(n) || free.contains(n))
            SettingsRow(
              n.label,
              leading: Mark(n, size: 24),
              value: members.contains(n),
              onChanged: (on) => setMerge(prefs, n, on ? id : null),
            ),
        if (members.length > 1)
          SettingsRow(
            "Name and icon",
            leading: switch (mergeIcon(prefs, id)) {
              "" => const Icon(Symbols.edit_rounded),
              final String icon => customMark(icon, members.first, 24),
            },
            onTap: () => editIdentity(
              c,
              prefs,
              mergeScope(id),
              members.first,
              title: "Merged network",
              unnamedAs: unnamedMerge(prefs, id),
              original: (size) => MergeMark(networks: members, size: size),
            ),
          ),
        if (members.isNotEmpty)
          SettingsRow(
            "Unmerge",
            leading: const Icon(Symbols.call_split_rounded),
            onTap: () async {
              if (_draft == id) setState(() => _draft = null);
              await unmerge(prefs, id);
            },
          ),
      ],
    );
  }
}
