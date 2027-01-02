import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DiagnosticsProperty;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../components/identity.dart";
import "../../../components/settings_rows.dart";
import "../../../shared/shown_id.dart";
import "../../conversation/application/derived.dart"
    show previousLoginsProvider;
import "../../networks/registry.dart"
    show NetworkRegistry, networkRegistryProvider;
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../application/control.dart";
import "../application/sender_labels.dart";
import "inherited.dart";
import "network_groups.dart";

/// Which of one chat's networks share a timeline, in one group or several.
/// Those of a group are read together; one on its own is read by itself.
class CombineNetworksPage extends ConsumerWidget {
  const new({required this.person, super.key});
  final Contact person;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final Control prefs = ref.watch(controlProvider(session));
    final NetworkRegistry registry = ref.watch(
      networkRegistryProvider(session),
    );
    final IMap<String, String> history = ref.watch(
      previousLoginsProvider(session, person.id),
    );
    final List<Endpoint> routes = [
      for (final r in person.routes)
        if (!history.containsKey(r.roomId) ||
            !person.routes.any((other) => other.roomId == history[r.roomId]))
          r,
    ];
    final IMap<String, int> groups = networkGroups(prefs, routes);
    final Map<String, String> names = senderLabels(
      prefs,
      routes,
      senderLabel: (room) => registry.forRoom(room).senderLabel(room),
    );
    final Inherited from = inherited(
      prefs,
      combinedKey,
      roomScope(ownCombinedRoom(prefs, routes) ?? routes.first.roomId),
    );
    final Map<String, Endpoint> byRoom = {for (final r in routes) r.roomId: r};
    // One left alone in a group is a network on its own.
    final Map<int, Set<String>> combined = {
      for (final int id in groups.values.toSet().toList()..sort())
        if (id != 0 && groups.values.where((g) => g == id).length > 1)
          id: {
            for (final r in routes)
              if (groups[r.roomId] == id) r.roomId,
          },
    };
    final List<int> order = combined.keys.toList();
    // Saves the groups as they stand, with [rooms] moved to [to].
    Future<void> move(Iterable<String> rooms, int to) {
      final Map<String, int> next = {
        for (final r in routes)
          r.roomId: combined.keys.firstWhere(
            (id) => combined[id]!.contains(r.roomId),
            orElse: () => 0,
          ),
        for (final String room in rooms) room: to,
      };
      final List<int> members = [...next.values];
      return setNetworkGroups(
        prefs,
        routes,
        IMap({
          for (final MapEntry(:key, :value) in next.entries)
            key: members.where((g) => g == value).length > 1 ? value : 0,
        }),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text("Combine networks")),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            SettingsGroup(null, [
              SettingsRow(person.name, source: from.label, own: from.own),
              followRow(from, () => setNetworkGroups(prefs, routes, null)),
            ]),
            NetworkGroupCards<String>(
              all: [for (final r in routes) r.roomId],
              groups: combined,
              heading: (id) =>
                  groupHeading("Combined", order.indexOf(id), order.length),
              look: (room) {
                final Endpoint r = byRoom[room]!;
                final String network = prefs.networkLabel(
                  room,
                  r.network.label,
                );
                return (
                  title: names[room]!,
                  detail: [
                    if (!names[room]!.startsWith(network)) network,
                    shownHandle(r.handle),
                  ].join(" · "),
                  leading: switch (prefs.account(room)) {
                    final String account? => AccountMark(
                      network: r.network,
                      scope: account,
                    ),
                    null => roomMark(prefs, room, r.network, 24),
                  },
                );
              },
              onAdd: (id, rooms) => move(rooms, id ?? freeGroup(combined.keys)),
              onRemove: (_, room) => move([room], 0),
              onUngroup: (id) => move(combined[id]!, 0),
            ),
            const SettingsNote(
              Symbols.call_merge_rounded,
              "Combined networks share one timeline. You still pick which one to send on.",
            ),
          ],
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<Contact>("person", person));
  }
}
