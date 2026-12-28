import "dart:math" as math;

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DiagnosticsProperty;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../components/identity.dart";
import "../../../components/pick_one.dart";
import "../../../components/settings_rows.dart";
import "../../../shared/shown_id.dart";
import "../../networks/registry.dart"
    show NetworkRegistry, networkRegistryProvider;
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../application/control.dart";
import "../application/sender_labels.dart";
import "inherited.dart";

/// Which of one chat's networks share a timeline, in one group or several.
/// Those of a group are read together under one chip; one on its own is read
/// and sent from its own.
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
    // Four networks make room for a second group, six for a third.
    final int most = math.max(
      routes.length ~/ 2,
      groups.values.fold(0, math.max),
    );
    String groupName(String group) => group == "0"
        ? "On its own"
        : most > 1
        ? "Combined ${String.fromCharCode(0x40 + int.parse(group))}"
        : "Combined";
    Future<void> save(String room, int group) =>
        setNetworkGroups(prefs, routes, groups.add(room, group));
    IMap<String, int> every(int group) =>
        IMap({for (final r in routes) r.roomId: group});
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
                value:
                    groups.values.toSet().length == 1 &&
                    groups.values.first != 0,
                onChanged: (on) =>
                    setNetworkGroups(prefs, routes, every(on ? 1 : 0)),
              ),
              followRow(from, () => setNetworkGroups(prefs, routes, null)),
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
                  // One group is on or off; with more, which one is asked.
                  value: most > 1 ? null : groups[r.roomId] != 0,
                  onChanged: most > 1
                      ? null
                      : (on) => save(r.roomId, on ? 1 : 0),
                  trailing: most > 1
                      ? Text(groupName("${groups[r.roomId]}"))
                      : null,
                  onTap: most > 1
                      ? () async {
                          final String? group = await pickOne(
                            c,
                            title: names[r.roomId]!,
                            current: "${groups[r.roomId]}",
                            choices: [
                              for (var g = 1; g <= most; g++) "$g",
                              "0",
                            ],
                            label: groupName,
                            detail: (_) => null,
                          );
                          if (group != null && c.mounted) {
                            await save(r.roomId, int.parse(group));
                          }
                        }
                      : null,
                ),
            ]),
            const SettingsNote(
              Symbols.call_merge_rounded,
              "Networks combined here share one chat and one chip, and the line above the message field picks where to send. A network on its own is read and sent from its own chip.",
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
