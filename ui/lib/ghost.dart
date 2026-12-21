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
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (c) => Consumer(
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
          await Future.wait([for (final key in targets) prefs.ghost(key, end)]);
          if (c.mounted) Navigator.pop(c);
        }

        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              ListTile(
                leading: const Icon(Symbols.visibility_off_rounded),
                title: Text(
                  "Ghost Mode",
                  style: Theme.of(c).textTheme.titleLarge,
                ),
                subtitle: Text(heading),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                child: Text(
                  "Keep receiving messages without marking them read or sending typing or read receipts. Loom requests offline status for your whole Matrix login. Other devices, bridges and deliberate actions can still show activity. Later receipts can imply earlier messages were read.",
                ),
              ),
              if (!prefs.valid)
                const ListTile(
                  title: Text(
                    "Privacy settings unavailable. Automatic activity is paused.",
                  ),
                ),
              if (affected > 0 && !enabled)
                const ListTile(
                  title: Text("Protected by another rule"),
                  subtitle: Text(
                    "Account, device and swipe protection must be turned off separately.",
                  ),
                ),
              for (final item in <(String, int)>[
                (
                  "15 minutes",
                  now.add(const Duration(minutes: 15)).millisecondsSinceEpoch,
                ),
                (
                  "1 hour",
                  now.add(const Duration(hours: 1)).millisecondsSinceEpoch,
                ),
                (
                  "Until tomorrow",
                  DateTime(
                    now.year,
                    now.month,
                    now.day + 1,
                  ).millisecondsSinceEpoch,
                ),
                ("Until turned off", Control.forever),
              ])
                ListTile(
                  title: Text(item.$1),
                  trailing: const Icon(Symbols.chevron_right),
                  onTap: () => change(item.$2),
                ),
              if (enabled)
                ListTile(
                  leading: const Icon(Symbols.visibility_rounded),
                  title: const Text("Turn off this rule"),
                  subtitle: Text(
                    expiration(
                      targets.map(prefs.until).reduce((a, b) => a > b ? a : b),
                    ),
                  ),
                  onTap: () => change(0),
                ),
              if (ids.isEmpty && scope == null)
                for (final rule in prefs.rules.where((s) => s != "global"))
                  ListTile(
                    title: Text(prefs.ruleTitle(rule)),
                    subtitle: Text(expiration(prefs.until(rule))),
                    trailing: TextButton(
                      onPressed: () => prefs.ghost(rule, 0),
                      child: const Text("Turn off"),
                    ),
                  ),
            ],
          ),
        );
      },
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
    final p = ref.watch(controlProvider(session));
    final isActive = rooms.isNotEmpty
        ? rooms.any(p.protected)
        : scope != null
        ? p.active(scope) || p.active(null)
        : p.anyGhost;
    if (!isActive) return const SizedBox.shrink();
    return ActionChip(
      avatar: const Icon(Symbols.visibility_off_rounded, size: 17),
      label: const Text("Ghost Mode"),
      onPressed: () =>
          showGhost(context, session, rooms, scope: scope, swipe: false),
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
