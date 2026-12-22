import "package:hooks_riverpod/hooks_riverpod.dart";

import "control.dart";
import "style.dart";

String expiration(int value) {
  if (value == Control.forever) return "Until turned off";
  final time = DateTime.fromMillisecondsSinceEpoch(value).toLocal();
  return "Until ${time.hour.toString().padLeft(2, "0")}:${time.minute.toString().padLeft(2, "0")}";
}

Future<void> showGhost(
  BuildContext context,
  LoomSession session,
  List<String> ids, {
  String? scope,
  bool swipe = true,
}) async {
  final targets = ids.isEmpty
      ? [scope]
      : [
          for (final id in ids)
            if (swipe) "swipe:$id" else roomScope(id),
        ];
  await showDialog<void>(
    context: context,
    builder: (context) => Dialog(
      constraints: const BoxConstraints(maxWidth: 600),
      child: Consumer(
        builder: (c, ref, _) {
          final prefs = ref.watch(controlProvider(session));
          final now = DateTime.now();
          final enabled = targets.any(prefs.active);
          final affected = ids.where(prefs.protected).length;
          final heading = ids.isNotEmpty
              ? "${ids.length} chat ${ids.length == 1 ? "route" : "routes"}"
              : scope == null
              ? "This device"
              : "This chat account";
          Future<void> change(int end) async {
            await Future.wait([
              for (final key in targets) prefs.ghost(key, end),
            ]);
            if (c.mounted) Navigator.pop(c);
          }

          final theme = Theme.of(c);
          final colors = theme.colorScheme;
          final otherRules = ids.isEmpty && scope == null
              ? prefs.rules.where((s) => s != "global").toList()
              : const <String>[];
          final until = targets
              .map(prefs.until)
              .reduce((a, b) => a > b ? a : b);
          String endLabel(DateTime end) {
            final time = TimeOfDay.fromDateTime(end).format(c);
            return end.day == now.day ? "Until $time" : "Tomorrow at $time";
          }

          return SafeArea(
            top: false,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(0, 0, 0, 20),
              shrinkWrap: true,
              children: [
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 22),
                  leading: CircleAvatar(
                    radius: 22,
                    backgroundColor: colors.primaryContainer,
                    foregroundColor: colors.onPrimaryContainer,
                    child: const Icon(Symbols.visibility_off_rounded),
                  ),
                  title: Text("Ghost Mode", style: theme.textTheme.titleLarge),
                  subtitle: Text(
                    heading,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 8, 22, 0),
                  child: Text(
                    "Receive messages without sending read receipts or typing indicators. Unread badges stay in place.",
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
                if (!prefs.valid)
                  ListTile(
                    leading: Icon(Symbols.warning_rounded, color: colors.error),
                    title: const Text("Privacy settings unavailable"),
                    subtitle: const Text("Automatic activity is paused."),
                  ),
                if ((affected > 0 || scope != null && prefs.active(null)) &&
                    !enabled)
                  const ListTile(
                    leading: Icon(Symbols.shield_rounded),
                    title: Text("Protected by another rule"),
                    subtitle: Text(
                      "Turn off account, device and swipe rules separately.",
                    ),
                  ),
                if (enabled)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                    child: Material(
                      borderRadius: BorderRadius.circular(20),
                      clipBehavior: Clip.antiAlias,
                      color: colors.primaryContainer,
                      child: ListTile(
                        leading: Icon(
                          Symbols.visibility_rounded,
                          color: colors.onPrimaryContainer,
                        ),
                        title: Text(
                          "Turn off this rule",
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: colors.onPrimaryContainer,
                          ),
                        ),
                        subtitle: Text(
                          until == Control.forever
                              ? "Active until turned off"
                              : endLabel(
                                  DateTime.fromMillisecondsSinceEpoch(until),
                                ),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onPrimaryContainer,
                          ),
                        ),
                        onTap: () => change(0),
                      ),
                    ),
                  ),
                SettingsGroup(
                  enabled ? "Change duration" : "Choose a duration",
                  [
                    for (final item in <(String, IconData, DateTime?)>[
                      (
                        "15 minutes",
                        Symbols.timer_rounded,
                        now.add(const Duration(minutes: 15)),
                      ),
                      (
                        "1 hour",
                        Symbols.schedule_rounded,
                        now.add(const Duration(hours: 1)),
                      ),
                      (
                        "Until tomorrow",
                        Symbols.bedtime_rounded,
                        DateTime(now.year, now.month, now.day + 1),
                      ),
                      ("Until turned off", Symbols.all_inclusive_rounded, null),
                    ])
                      SettingsRow(
                        item.$1,
                        leading: Icon(item.$2, color: colors.primary),
                        detail: item.$3 == null ? null : endLabel(item.$3!),
                        onTap: () => change(
                          item.$3?.millisecondsSinceEpoch ?? Control.forever,
                        ),
                      ),
                  ],
                ),
                if (otherRules.isNotEmpty)
                  SettingsGroup("Other active rules", [
                    for (final rule in otherRules)
                      ListTile(
                        title: Text(prefs.ruleTitle(rule)),
                        subtitle: Text(expiration(prefs.until(rule))),
                        trailing: TextButton(
                          onPressed: () => prefs.ghost(rule, 0),
                          child: const Text("Turn off"),
                        ),
                      ),
                  ]),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: ExpansionTile(
                    shape: const Border(),
                    collapsedShape: const Border(),
                    tilePadding: const EdgeInsets.symmetric(horizontal: 8),
                    leading: Icon(
                      Symbols.info_rounded,
                      color: colors.onSurfaceVariant,
                    ),
                    title: Text(
                      "Privacy limits",
                      style: theme.textTheme.titleSmall,
                    ),
                    subtitle: Text(
                      "Loom requests offline status for your whole Matrix login.",
                      style: theme.textTheme.bodySmall,
                    ),
                    childrenPadding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                    children: [
                      Text(
                        "This applies on this device. Other clients, bridges and deliberate actions can still reveal activity. A later receipt may imply earlier messages were read. Loom keeps syncing with the server.",
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    ),
  );
}

class GhostChip extends ConsumerWidget {
  const new({
    required this.session,
    this.scope,
    this.rooms = const [],
    super.key,
  });
  final LoomSession session;
  final String? scope;
  final List<String> rooms;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The chip sits on the inbox and chat screens. Only these two answers
    // change what it draws; other preference writes leave it alone.
    final (:isActive, :swipe) = ref.watch(
      controlProvider(session).select(
        (p) => (
          isActive: rooms.isNotEmpty
              ? rooms.any(p.protected)
              : scope != null
              ? p.active(scope) || p.active(null)
              : p.anyGhost,
          swipe: rooms.any((id) => p.active("swipe:$id")),
        ),
      ),
    );
    if (!isActive) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    return ActionChip(
      backgroundColor: colors.secondaryContainer,
      side: BorderSide.none,
      avatar: Icon(
        Symbols.visibility_off_rounded,
        size: 17,
        color: colors.onSecondaryContainer,
      ),
      labelStyle: Theme.of(context).textTheme.labelLarge
          ?.copyWith(color: colors.onSecondaryContainer),
      label: const Text("Ghost Mode"),
      onPressed: () => showGhost(
        context,
        session,
        rooms,
        scope: scope,
        swipe: swipe,
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(StringProperty("scope", scope))
      ..add(IterableProperty<String>("rooms", rooms));
  }
}
