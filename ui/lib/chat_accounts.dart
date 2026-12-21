import "dart:async";
import "dart:convert";

import "package:flutter/services.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";

import "chat_preferences.dart";
import "control.dart";
import "ghost.dart";
import "identity.dart";
import "notification_settings.dart";
import "providers.dart";
import "src/features/conversation/application/outgoing_typing.dart";
import "src/features/openbubbles/application/network.dart";
import "src/features/openbubbles/presentation/local_page.dart";
import "style.dart";

String originalAccount(String scope, Network n) {
  if (scope == localApple) return "OpenBubbles · On this phone";
  if (n == Network.matrix) return "Matrix · Main login";
  final raw = scope.substring("account:${n.name}:".length);
  if (raw.startsWith("manual-")) return "${n.label} · Manually assigned";
  try {
    final pair = jsonDecode(raw) as List;
    return "${n.label} · ${pair.last}";
  } on Object {
    return n.label;
  }
}

class ChatAccounts extends ConsumerWidget {
  const new({required this.session, super.key});
  final LoomSession session;
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final p = ref.watch(controlProvider(session));
    final rooms =
        ref.watch(roomListProvider(session)).value?.unlockView ??
        const <RoomSummary>[];
    final accounts = <String, Network>{
      "account:matrix:home": Network.matrix,
      if (localAndroid && !ref.watch(offlinePreviewProvider))
        localApple: Network.imessage,
      for (final scope in p.savedAccounts)
        scope: Network.values.byName(scope.split(":")[1]),
      for (final room in rooms)
        if (p.account(room.id) case final String key)
          key: networkOf(room.network),
    };
    final unresolved = <Network, List<RoomSummary>>{};
    for (final room in rooms) {
      if (p.account(room.id) == null) {
        (unresolved[networkOf(room.network)] ??= []).add(room);
      }
    }
    return Scaffold(
      appBar: AppBar(title: const Text("Chat accounts")),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            SettingsGroup("On this device", [
              for (final entry in accounts.entries)
                SettingsRow(
                  p.value("name", entry.value.label, scope: entry.key),
                  detail: originalAccount(entry.key, entry.value),
                  leading: AccountMark(
                    session: session,
                    network: entry.value,
                    scope: entry.key,
                    size: 32,
                  ),
                  onTap: () => c.openPage<void>(
                    _AccountPage(session, entry.value, entry.key),
                  ),
                ),
            ]),
            if (unresolved.isNotEmpty)
              SettingsGroup("Unassigned chats", [
                for (final group in unresolved.entries)
                  SettingsRow(
                    group.key.label,
                    leading: Mark(group.key, size: 30),
                    detail: "${group.value.length} chats · Review account",
                    onTap: () => c.openPage<void>(_Assign(session, group.key)),
                  ),
              ]),
            const Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                "Assignments affect Loom preferences on this device. They never change where a message is sent.",
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<LoomSession>("session", session));
  }
}

class _Assign extends HookConsumerWidget {
  const new(this.session, this.network);
  final LoomSession session;
  final Network network;
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final p = ref.watch(controlProvider(session));
    final rooms =
        ref
            .watch(roomListProvider(session))
            .value
            ?.where(
              (r) =>
                  networkOf(r.network) == network &&
                  (p.detected(r.id) == null || p.assigned(r.id) != null),
            )
            .toList() ??
        [];
    final destinations = {
      for (final key in p.savedAccounts)
        if (key.startsWith("account:${network.name}:")) key,
      for (final room
          in ref.watch(roomListProvider(session)).value ?? <RoomSummary>[])
        if (networkOf(room.network) == network && p.detected(room.id) != null)
          p.detected(room.id)!,
    };
    final selected = useState(<String>{});
    final destination = useState<String?>(null);
    final text = useTextEditingController();
    final query = useState("");
    final shown = rooms
        .where((r) => r.name.toLowerCase().contains(query.value))
        .toList();
    Future<void> commit() async {
      final target = destination.value;
      if (target == null || selected.value.isEmpty) return;
      final fresh = target == "create";
      final clear = target == "clear";
      if (fresh && text.text.trim().isEmpty) {
        ScaffoldMessenger.of(c).showSnackBar(
          const SnackBar(content: Text("Enter an account name first.")),
        );
        return;
      }
      final label = fresh
          ? text.text.trim()
          : clear
          ? "Use detected account or leave unassigned"
          : p.value("name", originalAccount(target, network), scope: target);
      final chosen = rooms.where((r) => selected.value.contains(r.id)).toList();
      if (chosen.isEmpty) return;
      final ok = await showDialog<bool>(
        context: c,
        builder: (ctx) => AlertDialog(
          title: Text(label),
          content: SingleChildScrollView(
            child: Text(
              [
                "${chosen.length} chats on this device only",
                for (final r in chosen) r.name,
              ].join("\n"),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text("Cancel"),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text("Confirm"),
            ),
          ],
        ),
      );
      if (ok != true || !c.mounted) return;
      final id = fresh
          ? "account:${network.name}:manual-${DateTime.now().microsecondsSinceEpoch}"
          : target;
      if (fresh) await p.set("name", label, scope: id);
      for (final r in chosen) {
        if (!clear && p.detected(r.id) != null) continue;
        await p.set("assignment", clear ? null : id, scope: roomScope(r.id));
      }
      if (c.mounted) Navigator.pop(c);
    }

    return Scaffold(
      appBar: AppBar(title: Text("${network.label} chats")),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.all(16),
                itemCount: shown.length + 1,
                itemBuilder: (_, i) {
                  if (i == 0) {
                    return Column(
                      children: [
                        DropdownButtonFormField<String>(
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: "Assign to",
                          ),
                          items: [
                            for (final id in destinations)
                              DropdownMenuItem(
                                value: id,
                                child: Text(
                                  "${p.value("name", network.label, scope: id)} · ${originalAccount(id, network)}",
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            const DropdownMenuItem(
                              value: "create",
                              child: Text("New local account label"),
                            ),
                            const DropdownMenuItem(
                              value: "clear",
                              child: Text("Clear manual assignment"),
                            ),
                          ],
                          onChanged: (v) => destination.value = v,
                        ),
                        if (destination.value == "create")
                          TextField(
                            controller: text,
                            decoration: const InputDecoration(
                              labelText: "Account name",
                            ),
                            maxLength: 40,
                          ),
                        TextField(
                          onChanged: (v) =>
                              query.value = v.trim().toLowerCase(),
                          decoration: const InputDecoration(
                            hintText: "Find a chat",
                            prefixIcon: Icon(Symbols.search),
                          ),
                        ),
                        Wrap(
                          children: [
                            TextButton(
                              onPressed: () => selected.value = {
                                for (final r in shown)
                                  if (p.detected(r.id) == null ||
                                      destination.value == "clear")
                                    r.id,
                              },
                              child: const Text("Select visible"),
                            ),
                            TextButton(
                              onPressed: () => selected.value = {},
                              child: const Text("Clear selection"),
                            ),
                          ],
                        ),
                      ],
                    );
                  }
                  final r = shown[i - 1];
                  final conflict = p.detected(r.id) != null;
                  return CheckboxListTile(
                    title: Text(r.name),
                    subtitle: Text(
                      conflict
                          ? "Account evidence changed. Clear the manual assignment to use the detected login."
                          : p.account(r.id) != null
                          ? p.label(r.id, network.label)
                          : p.protected(r.id)
                          ? "Unassigned · Ghost Mode protection"
                          : "Unassigned",
                    ),
                    value: selected.value.contains(r.id),
                    onChanged: conflict && destination.value != "clear"
                        ? null
                        : (v) => selected.value = v == true
                              ? {...selected.value, r.id}
                              : ({...selected.value}..remove(r.id)),
                  );
                },
              ),
            ),
            FilledButton(
              onPressed: selected.value.isNotEmpty && destination.value != null
                  ? commit
                  : null,
              child: Text("Review ${selected.value.length} chats"),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(EnumProperty<Network>("network", network));
  }
}

class _AccountPage extends HookConsumerWidget {
  const new(this.session, this.network, this.scope);
  final LoomSession session;
  final Network network;
  final String scope;
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final p = ref.watch(controlProvider(session));
    final apple = scope == localApple;
    final local = useListenable(ref.watch(openBubblesProvider));
    final engine = useFuture(
      useMemoized(
        () => apple
            ? const MethodChannel("dev.petalnet.loom/engine_file")
                  .invokeMethod<String>("status")
            : Future<String?>.value(),
        [apple],
      ),
    );
    final rooms =
        ref
            .watch(roomListProvider(session))
            .value
            ?.where((r) => p.account(r.id) == scope)
            .toList() ??
        [];
    final last = rooms
        .map((r) => r.lastTs?.toInt() ?? 0)
        .fold<int>(0, (a, b) => a > b ? a : b);
    final options = ref.watch(networkOptionsProvider(network));
    final typing = ref.watch(typingPreferenceProvider);
    final sync = ref.watch(syncStatusProvider(session)).value;
    Widget option(String key, String title, bool fallback) {
      final overridden = p.local(key, scope) != null;
      return SwitchListTile(
        title: Text(title),
        subtitle: Text(overridden ? "This account" : "Inherited"),
        value: p.value(key, fallback, scope: scope),
        onChanged: (v) => p.set(key, v, scope: scope),
        secondary: overridden
            ? IconButton(
                tooltip: "Reset $title",
                onPressed: () => p.set(key, null, scope: scope),
                icon: const Icon(Symbols.restart_alt),
              )
            : null,
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(p.value("name", network.label, scope: scope))),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            SettingsGroup("Identity", [
              SettingsRow(
                p.value("name", network.label, scope: scope),
                detail: originalAccount(scope, network),
                leading: AccountMark(
                  session: session,
                  network: network,
                  scope: scope,
                  size: 44,
                ),
                onTap: () => editIdentity(c, p, scope, network),
              ),
              SettingsRow(
                "Edit name and icon",
                detail: "On this device",
                onTap: () => editIdentity(c, p, scope, network),
              ),
            ]),
            if (apple)
              SettingsGroup("Local bridge", [
                SettingsRow(
                  "Engine · ARM64 1.15.0",
                  detail: engine.hasError
                      ? "Unavailable"
                      : engine.data ?? "Checking…",
                ),
                SettingsRow(
                  local.connected ? "Connected" : "Setup · ${local.stage}",
                  detail:
                      local.error ??
                      (local.handles.isEmpty
                          ? "No addresses available"
                          : local.handles.join(" · ")),
                ),
                SettingsRow(
                  "Saved history",
                  detail: local.historyFailed
                      ? "Couldn’t open history"
                      : "${local.chats.length} conversations · ${local.backup == null ? "No backup open" : "Backup available"}",
                ),
                SettingsRow(
                  "Open OpenBubbles settings",
                  detail: "Engine import, setup, reconnect and backup reader",
                  onTap: () => c.openPage<void>(const LocalIMessagePage()),
                ),
              ])
            else
              SettingsGroup("Connection", [
                SettingsRow(
                  network == Network.matrix
                      ? "Matrix login"
                      : "${network.label} via Matrix",
                  detail: network == Network.matrix
                      ? session.userId()
                      : rooms.any((r) => r.localBridge != null)
                      ? "Local bridge on another device"
                      : "Bridge status unknown · Manage in your bridge app",
                ),
                SettingsRow(
                  "Matrix sync",
                  detail: sync == "synced"
                      ? "Synced"
                      : sync == "running"
                      ? "Connecting"
                      : "Unavailable",
                ),
                SettingsRow(
                  "Last message activity",
                  detail: last == 0
                      ? "No timestamp available"
                      : DateTime.fromMillisecondsSinceEpoch(last)
                            .toLocal()
                            .toString()
                            .split(".")
                            .first,
                ),
                if (network != Network.matrix)
                  SettingsRow(
                    "Review chat assignments",
                    detail: "${rooms.length} chats assigned",
                    onTap: () => c.openPage<void>(_Assign(session, network)),
                  ),
              ]),
            SettingsGroup("Capabilities", [
              SettingsRow(
                "Reactions",
                detail: apple
                    ? "Six classic Tapbacks on eligible live messages"
                    : rooms.isEmpty
                    ? "Unknown"
                    : "Available in ${rooms.where((r) => r.reactions).length} of ${rooms.length} chats",
              ),
              SettingsRow(
                "Messaging",
                detail: apple
                    ? "Direct text, replies, edits and unsend on eligible messages"
                    : network == Network.matrix
                    ? "Text, files, voice, edits, typing and receipts"
                    : "Sending, editing, voice and receipts depend on the bridge. Support unknown.",
              ),
            ]),
            SettingsGroup("On this device", [
              SettingsRow(
                "Ghost Mode",
                detail: p.active(scope)
                    ? expiration(p.until(scope))
                    : p.active(null)
                    ? "Protected by device rule"
                    : "Off for this account",
                onTap: () => showGhost(c, session, [], scope: scope),
              ),
              SettingsRow(
                "Reactions",
                onTap: () => c.openPage<void>(
                  ReactionSettings(session: session, scope: scope),
                ),
              ),
              if (!apple) ...[
                SettingsRow(
                  "Notifications",
                  onTap: () => c.openPage<void>(
                    NotificationSettings(session: session, scope: scope),
                  ),
                ),
                option("typing", "Share typing activity", typing),
                option(
                  "privateReceipts",
                  "Private Matrix receipts",
                  p.value("privateReceipts", false),
                ),
                for (final key in [
                  NetworkOption.inAll,
                  NetworkOption.icon,
                  NetworkOption.colour,
                  if (network == Network.discord || network == Network.slack)
                    NetworkOption.servers,
                ])
                  option(
                    key.name,
                    const {
                      "inAll": "Show in All Chats",
                      "icon": "Show network icon",
                      "colour": "Colour network icon",
                      "servers": "Show servers",
                    }[key.name]!,
                    options.contains(key),
                  ),
              ],
            ]),
          ],
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(EnumProperty<Network>("network", network))
      ..add(StringProperty("scope", scope));
  }
}
