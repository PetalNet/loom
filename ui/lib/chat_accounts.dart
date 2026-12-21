import "dart:async";
import "dart:convert";

import "package:flutter/services.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:intl/intl.dart";

import "chat_preferences.dart";
import "control.dart";
import "ghost.dart";
import "identity.dart";
import "live.dart";
import "notification_settings.dart";
import "providers.dart";
import "push.dart" show pushSupported;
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

String _count(int n) => n == 1 ? "1 chat" : "$n chats";

Widget _badge(
  ColorScheme colors,
  IconData icon,
  String text, {
  bool active = false,
}) {
  final ink = active ? colors.onSecondaryContainer : colors.onSurfaceVariant;
  return DecoratedBox(
    decoration: BoxDecoration(
      color: active
          ? colors.secondaryContainer
          : colors.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(16),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          Icon(icon, size: 16, color: ink),
          Flexible(child: Text(text, style: type(13, FontWeight.w500, ink))),
        ],
      ),
    ),
  );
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
    final colors = Theme.of(c).colorScheme;
    final counts = <String, int>{};
    for (final room in rooms) {
      if (p.account(room.id) case final id?) {
        counts.update(id, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    Widget accountCard(String id, Network n) {
      final original = originalAccount(id, n);
      final custom = p.local("name", id) as String?;
      final apple = id == localApple;
      final detail = apple
          ? "OpenBubbles · On this phone"
          : n == Network.matrix
          ? session.userId()
          : _count(counts[id] ?? 0);
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
        child: Material(
          color: colors.surfaceContainer,
          borderRadius: BorderRadius.circular(22),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => c.openPage<void>(_AccountPage(session, n, id)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
              child: Row(
                spacing: 14,
                children: [
                  AccountMark(
                    session: session,
                    network: n,
                    scope: id,
                    size: 42,
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 3,
                      children: [
                        Text(
                          custom ?? (apple ? n.label : original),
                          style: type(16, FontWeight.w600, colors.onSurface),
                        ),
                        Text(
                          custom != null && !apple
                              ? "$original · $detail"
                              : detail,
                          style: type(
                            14,
                            FontWeight.w400,
                            colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (p.active(id) || p.active(null))
                    Icon(
                      Symbols.visibility_off_rounded,
                      color: colors.primary,
                      size: 19,
                      semanticLabel: "Ghost Mode",
                    ),
                  Icon(
                    Symbols.chevron_right_rounded,
                    color: colors.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text("Chat accounts")),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 14),
              child: Text(
                "On this device",
                style: type(14, FontWeight.w600, colors.primary),
              ),
            ),
            for (final entry in accounts.entries)
              accountCard(entry.key, entry.value),
            if (unresolved.isNotEmpty)
              SettingsGroup("Unassigned chats", [
                for (final group in unresolved.entries)
                  SettingsRow(
                    group.key.label,
                    leading: Mark(group.key, size: 36),
                    detail: "${_count(group.value.length)} · Review account",
                    onTap: () => c.openPage<void>(_Assign(session, group.key)),
                  ),
              ]),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 18, 24, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 10,
                children: [
                  Icon(
                    Symbols.info_rounded,
                    color: colors.onSurfaceVariant,
                    size: 19,
                  ),
                  Expanded(
                    child: Text(
                      "Assignments change preferences on this device only. Messages keep their original destination.",
                      style: type(14, FontWeight.w400, colors.onSurfaceVariant),
                    ),
                  ),
                ],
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
                "${_count(chosen.length)} on this device only",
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
                            prefixIcon: Icon(Symbols.search_rounded),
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
              child: Text("Review ${_count(selected.value.length)}"),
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
    final last =
        (apple
                ? local.chats.values
                      .expand((chat) => chat.values)
                      .map((row) => row["time"])
                      .whereType<int>()
                : rooms.map((r) => r.lastTs?.toInt() ?? 0))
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
                icon: const Icon(Symbols.restart_alt_rounded),
              )
            : null,
      );
    }

    final colors = Theme.of(c).colorScheme;
    final title = p.value("name", network.label, scope: scope);
    final original = originalAccount(scope, network);
    final matrix = network == Network.matrix;
    final bridged = !apple && !matrix;
    final remote = rooms.any((r) => r.localBridge != null);
    final activity = last > 0
        ? DateFormat.yMMMd().add_jm().format(
            DateTime.fromMillisecondsSinceEpoch(last),
          )
        : null;
    final count = apple ? local.chats.length : rooms.length;
    final reacting = rooms.where((r) => r.reactions).length;
    final status = apple
        ? (local.connected ? "Connected" : "Setup · ${local.stage}")
        : switch (sync) {
            "synced" => "Matrix synced",
            "running" => "Matrix connecting",
            _ => "Sync unknown",
          };
    final capabilities = apple
        ? "Direct text, replies, edits and unsend on eligible messages."
        : matrix
        ? "Text, files, voice, edits, typing and receipts."
        : "Sending, edits, voice and receipts depend on the bridge.";
    return Scaffold(
      appBar: AppBar(title: const Text("Chat account")),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            Container(
              margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              decoration: BoxDecoration(
                color: colors.surfaceContainer,
                borderRadius: BorderRadius.circular(26),
              ),
              padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 14,
                children: [
                  Row(
                    spacing: 14,
                    children: [
                      AccountMark(
                        session: session,
                        network: network,
                        scope: scope,
                        size: 56,
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 3,
                          children: [
                            Text(
                              title,
                              style: type(
                                23,
                                FontWeight.w600,
                                colors.onSurface,
                              ),
                            ),
                            Text(
                              matrix
                                  ? "$original · ${session.userId()}"
                                  : original,
                              style: type(
                                14,
                                FontWeight.w400,
                                colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _badge(
                        colors,
                        apple
                            ? Symbols.smartphone_rounded
                            : Symbols.sync_rounded,
                        status,
                        active: apple ? local.connected : sync == "synced",
                      ),
                      _badge(colors, Symbols.forum_rounded, _count(count)),
                    ],
                  ),
                  Row(
                    spacing: 8,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Symbols.schedule_rounded,
                        size: 18,
                        color: colors.onSurfaceVariant,
                      ),
                      Expanded(
                        child: Text(
                          activity == null
                              ? "Last message time unknown"
                              : "Last message · $activity",
                          style: type(
                            14,
                            FontWeight.w400,
                            colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (bridged)
                    Text(
                      remote
                          ? "Local bridge on another device"
                          : "Bridge status unknown. Check your bridge app.",
                      style: type(14, FontWeight.w400, colors.onSurfaceVariant),
                    ),
                  FilledButton.tonalIcon(
                    onPressed: () => editIdentity(c, p, scope, network),
                    icon: const Icon(Symbols.edit_rounded, size: 18),
                    label: Text(
                      "Edit name and icon",
                      style: type(
                        14,
                        FontWeight.w600,
                        colors.onSecondaryContainer,
                      ).copyWith(fontFamily: textFamily),
                    ),
                  ),
                ],
              ),
            ),
            if (apple)
              SettingsGroup("Local bridge", [
                SettingsRow(
                  "OpenBubbles settings",
                  detail: "Import the engine, connect or read a backup",
                  leading: const Icon(Symbols.smartphone_rounded),
                  onTap: () => c.openPage<void>(const LocalIMessagePage()),
                ),
                SettingsRow(
                  "Engine · ARM64 1.15.0",
                  detail: engine.hasError
                      ? "Unavailable"
                      : engine.data ?? "Checking…",
                ),
                SettingsRow(
                  "Addresses",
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
                      : "${_count(local.chats.length)} · ${local.backup == null ? "No backup open" : "Backup available"}",
                ),
              ]),
            if (pushSupported && apple) IMessageDelivery(session: session),
            if (pushSupported && matrix && session is LiveSession)
              MatrixDeliveryControls(session: session as LiveSession),
            SettingsGroup("Messaging", [
              if (bridged)
                SettingsRow(
                  "Review chat assignments",
                  detail: "${_count(count)} assigned",
                  leading: const Icon(Symbols.account_tree_rounded),
                  onTap: () => c.openPage<void>(_Assign(session, network)),
                ),
              SettingsRow(
                "Reactions",
                detail: apple
                    ? "Six classic Tapbacks"
                    : count == 0
                    ? "Support unknown"
                    : reacting == count
                    ? "Available in ${_count(count)}"
                    : "Available in $reacting of ${_count(count)}",
                leading: const Icon(Symbols.add_reaction_rounded),
                onTap: () => c.openPage<void>(
                  ReactionSettings(session: session, scope: scope),
                ),
              ),
              if (!apple || !pushSupported)
                SettingsRow(
                  "Notifications",
                  leading: const Icon(Symbols.notifications_rounded),
                  onTap: () => c.openPage<void>(
                    NotificationSettings(session: session, scope: scope),
                  ),
                ),
              SettingsRow(
                "Message support",
                detail: capabilities,
                leading: const Icon(Symbols.chat_bubble_outline_rounded),
              ),
            ]),
            SettingsGroup("Privacy on this device", [
              SettingsRow(
                "Ghost Mode",
                leading: const Icon(Symbols.visibility_off_rounded),
                detail: p.active(scope)
                    ? expiration(p.until(scope))
                    : p.active(null)
                    ? "Protected by device rule"
                    : "Off for this account",
                onTap: () => showGhost(c, session, [], scope: scope),
              ),
              if (!apple) ...[
                option("typing", "Share typing activity", typing),
                option(
                  "privateReceipts",
                  "Private Matrix receipts",
                  p.value("privateReceipts", false),
                ),
              ],
            ]),
            if (!apple)
              SettingsGroup("Inbox appearance", [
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
