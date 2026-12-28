import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DiagnosticsProperty;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../components/identity.dart";
import "../../../components/settings_rows.dart";
import "../../../shared/shown_id.dart";
import "../../networks/registry.dart"
    show NetworkRegistry, networkRegistryProvider;
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../application/control.dart";
import "../application/sender_labels.dart";
import "inherited.dart";

/// Which of one chat's networks share a timeline. Those switched on are read
/// together and the chips pick where to send; one switched off is read and
/// sent on its own, from its chip.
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
    final List<Endpoint> routes = person.routes;
    final ISet<String> combined = combinedRooms(prefs, routes);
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
    final ISet<String> every = ISet({for (final r in routes) r.roomId});
    return Scaffold(
      appBar: AppBar(title: const Text("Combine networks")),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            SettingsGroup(person.name, [
              SettingsRow(
                "All networks",
                source: from.label,
                own: from.own,
                value: combined.containsAll(every),
                onChanged: (on) => setCombinedRooms(
                  prefs,
                  routes,
                  on ? every : const ISetConst({}),
                ),
              ),
              followRow(from, () => setCombinedRooms(prefs, routes, null)),
            ]),
            SettingsGroup(null, [
              for (final r in routes)
                SettingsRow(
                  names[r.roomId]!,
                  detail:
                      "${prefs.networkLabel(r.roomId, r.network.label)} · ${shownHandle(r.handle)}",
                  leading: switch (prefs.account(r.roomId)) {
                    final String account? => AccountMark(
                      network: r.network,
                      scope: account,
                    ),
                    null => roomMark(prefs, r.roomId, r.network, 24),
                  },
                  value: combined.contains(r.roomId),
                  onChanged: (on) => setCombinedRooms(
                    prefs,
                    routes,
                    on ? combined.add(r.roomId) : combined.remove(r.roomId),
                  ),
                ),
            ]),
            const SettingsNote(
              Symbols.call_merge_rounded,
              "Networks switched on share one chat, and its chips choose where to send. A network switched off is kept apart: pick its chip to read and send there.",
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
