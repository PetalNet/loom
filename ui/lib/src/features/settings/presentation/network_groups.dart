// The callbacks take a T; each user builds the cards for its own type only.
// ignore_for_file: unsafe_variance
import "dart:async";

import "package:flutter/foundation.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../components/pick_one.dart";
import "../../../components/settings_rows.dart";

/// How one network is shown in [NetworkGroupCards].
typedef GroupedNetwork = ({String title, String? detail, Widget leading});

/// The one editor network groups are built in, for one chat's networks and for
/// the app's: a card for each group, with what is in it, then the networks
/// that are in none. A group is two networks or more.
class NetworkGroupCards<T> extends StatelessWidget {
  const new({
    required this.all,
    required this.groups,
    required this.look,
    required this.heading,
    required this.onAdd,
    required this.onRemove,
    required this.onUngroup,
    this.identity,
    super.key,
  });

  /// Every network there is to group, in the order they are listed.
  final List<T> all;

  /// The groups of two or more, by id.
  final Map<int, Set<T>> groups;
  final GroupedNetwork Function(T) look;
  final String Function(int group) heading;

  /// Puts networks into a group, or with null into a new one.
  final Future<void> Function(int? group, Set<T> networks) onAdd;
  final Future<void> Function(int group, T network) onRemove;
  final Future<void> Function(int group) onUngroup;

  /// The first row of a group that has a name and icon of its own.
  final SettingsRow Function(int group)? identity;

  Future<void> _pick(BuildContext c, int? group, List<T> from) async {
    final Set<T>? picked = await pickMany<T>(
      c,
      title: group == null ? "New group" : "Add to ${heading(group)}",
      choices: from,
      row: (n) => Text(look(n).title),
      leading: (n) => ExcludeSemantics(child: look(n).leading),
      action: group == null ? "Create group" : "Add",
      least: group == null ? 2 : 1,
    );
    if (picked != null && c.mounted) await onAdd(group, picked);
  }

  Widget _network(T n, {Widget? trailing}) {
    final GroupedNetwork shown = look(n);
    // Each row is read out by itself.
    return Semantics(
      container: true,
      child: SettingsRow(
        shown.title,
        detail: shown.detail,
        leading: ExcludeSemantics(child: shown.leading),
        trailing: trailing,
      ),
    );
  }

  @override
  Widget build(BuildContext c) {
    final Duration time = MediaQuery.disableAnimationsOf(c)
        ? Duration.zero
        : const Duration(milliseconds: 200);
    final List<T> separate = [
      for (final T n in all)
        if (!groups.values.any((g) => g.contains(n))) n,
    ];
    // A slot for every group there is room for, so each opens and shuts.
    final List<int> slots = {
      for (var id = 1; id <= all.length ~/ 2; id++) id,
      ...groups.keys,
    }.toList()..sort();
    Widget slot(Object key, Widget? card) => AnimatedSwitcher(
      key: ValueKey(key),
      duration: time,
      switchInCurve: Curves.easeInOutCubicEmphasized,
      switchOutCurve: Curves.easeInOutCubicEmphasized,
      transitionBuilder: (child, t) => SizeTransition(
        sizeFactor: t,
        child: FadeTransition(opacity: t, child: child),
      ),
      child: card ?? const SizedBox(width: double.infinity),
    );
    return Column(
      children: [
        for (final int id in slots)
          slot(
            id,
            groups[id] == null
                ? null
                : SettingsGroup(heading(id), [
                    if (identity case final named?) named(id),
                    for (final T n in all)
                      SettingsReveal(
                        show: groups[id]!.contains(n),
                        child: _network(
                          n,
                          // Its 48 dp target reaches into the row's padding,
                          // so a row in a group is as tall as one outside.
                          trailing: SizedBox(
                            width: 48,
                            height: 30,
                            child: OverflowBox(
                              maxHeight: 48,
                              child: IconButton(
                                tooltip: "Remove ${look(n).title}",
                                icon: const Icon(Symbols.close_rounded),
                                onPressed: () => unawaited(onRemove(id, n)),
                              ),
                            ),
                          ),
                        ),
                      ),
                    SettingsReveal(
                      show: separate.isNotEmpty,
                      child: SettingsRow(
                        "Add network",
                        leading: const Icon(Symbols.add_rounded),
                        chevron: false,
                        onTap: () => unawaited(_pick(c, id, separate)),
                      ),
                    ),
                    SettingsRow(
                      "Ungroup",
                      leading: const Icon(Symbols.call_split_rounded),
                      chevron: false,
                      onTap: () => unawaited(onUngroup(id)),
                    ),
                  ]),
          ),
        slot(
          "separate",
          separate.isEmpty
              ? null
              : SettingsGroup("Separate", [
                  for (final T n in all)
                    SettingsReveal(
                      show: separate.contains(n),
                      child: _network(n),
                    ),
                  SettingsReveal(
                    show: separate.length > 1,
                    child: SettingsRow(
                      "New group",
                      leading: const Icon(Symbols.add_rounded),
                      chevron: false,
                      onTap: () => unawaited(_pick(c, null, separate)),
                    ),
                  ),
                ]),
        ),
      ],
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(IterableProperty<T>("all", all))
      ..add(DiagnosticsProperty<Map<int, Set<T>>>("groups", groups))
      ..add(ObjectFlagProperty<GroupedNetwork Function(T)>.has("look", look))
      ..add(ObjectFlagProperty<String Function(int)>.has("heading", heading))
      ..add(
        ObjectFlagProperty<Future<void> Function(int?, Set<T>)>.has(
          "onAdd",
          onAdd,
        ),
      )
      ..add(
        ObjectFlagProperty<Future<void> Function(int, T)>.has(
          "onRemove",
          onRemove,
        ),
      )
      ..add(
        ObjectFlagProperty<Future<void> Function(int)>.has(
          "onUngroup",
          onUngroup,
        ),
      )
      ..add(
        ObjectFlagProperty<SettingsRow Function(int)?>.has(
          "identity",
          identity,
        ),
      );
  }
}

/// What the [index]th of [count] groups is called without a name of its own.
String groupHeading(String one, int index, int count) =>
    count > 1 ? "$one ${String.fromCharCode(0x41 + index)}" : one;

/// The smallest group id not among [taken].
int freeGroup(Iterable<int> taken) {
  var id = 1;
  while (taken.contains(id)) {
    id++;
  }
  return id;
}
