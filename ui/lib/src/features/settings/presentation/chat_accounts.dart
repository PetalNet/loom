import "dart:async";
import "dart:convert";

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        EnumProperty,
        StringProperty;
import "package:flutter/services.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:intl/intl.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/identity.dart";
import "../../../components/network_mark.dart";
import "../../../components/settings_rows.dart";
import "../../conversation/application/outgoing_typing.dart";
import "../../networks/network_limits.dart";
import "../../networks/registry.dart" show roomMapProvider;
import "../../openbubbles/application/network.dart";
import "../../openbubbles/presentation/local_page.dart";
import "../../push/application/push.dart" show pushSupported;
import "../../push/presentation/notification_settings.dart";
import "../../session/application/sync.dart";
import "../../session/data/live_session.dart";
import "../../session/domain/session.dart";
import "../application/control.dart";
import "../application/preferences.dart";
import "chat_preferences.dart";
import "inherited.dart";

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

/// Chats Loom cannot place under one login: their bridge did not report
/// which login they came through, or it now reports a different one from
/// the account picked by hand. They are not a network of their own.
const noAccountTitle = "Chats with no account";
const noAccountNote =
    "Loom can’t tell which login these chats came through, so no account’s "
    "settings reach them. They still send and receive as usual. Choose an "
    "account to give them its settings.";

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
    final rooms = ref.watch(roomMapProvider(session)).values;
    final accounts = <String, Network>{
      "account:matrix:home": Network.matrix,
      if (ref.watch(localIMessageProvider)) localApple: Network.imessage,
      for (final scope in p.savedAccounts) scope: ?p.scopeNetwork(scope),
      for (final room in rooms)
        // A bridge bot's chat sits in the Matrix account whatever it bridges.
        if (p.account(room.id) case final String key)
          key: p.scopeNetwork(key) ?? networkOf(room.network),
    };
    final unresolved = <Network, List<RoomSummary>>{};
    for (final room in rooms) {
      if (p.account(room.id) == null) {
        (unresolved[networkOf(room.network)] ??= []).add(room);
      }
    }
    final counts = <String, int>{};
    for (final room in rooms) {
      if (p.account(room.id) case final id?) {
        counts.update(id, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    // One tile for every entry on this page: the shared settings row.
    Widget accountRow(String id, Network n) {
      final original = [
        originalAccount(id, n),
        ?p.scopeHost(id, n),
      ].join(" · ");
      final custom = p.local("name", id) as String?;
      final apple = id == localApple;
      final detail = apple
          ? "OpenBubbles · On this phone"
          : n == Network.matrix
          ? session.userId()
          : _count(counts[id] ?? 0);
      return SettingsRow(
        custom ?? (apple ? n.label : original),
        detail: custom != null && !apple ? "$original · $detail" : detail,
        leading: AccountMark(session: session, network: n, scope: id, size: 36),
        onTap: () => c.openPage<void>(_AccountPage(session, n, id)),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text("Chat accounts")),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            SettingsGroup(null, [
              for (final entry in accounts.entries)
                accountRow(entry.key, entry.value),
            ]),
            if (unresolved.isNotEmpty) ...[
              SettingsGroup(noAccountTitle, [
                for (final group in unresolved.entries)
                  SettingsRow(
                    group.key.label,
                    leading: Mark(group.key, size: 36),
                    detail: "${_count(group.value.length)} · Choose an account",
                    onTap: () =>
                        c.openPage<void>(AssignChats(session, group.key)),
                  ),
              ]),
              const SettingsNote(Symbols.help_rounded, noAccountNote),
            ],
            const SettingsNote(
              Symbols.info_rounded,
              "Assignments change preferences on this device only. Messages keep their original destination.",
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

/// Moves a network's chats to one of its accounts, a new local label, or
/// back to what Loom detected.
class AssignChats extends HookConsumerWidget {
  const new(this.session, this.network, {super.key});
  final LoomSession session;
  final Network network;
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final p = ref.watch(controlProvider(session));
    final all = ref.watch(roomMapProvider(session)).values;
    final rooms = all
        .where(
          (r) =>
              p.account(r.id) != localApple &&
              networkOf(r.network) == network &&
              (p.detected(r.id) == null || p.assigned(r.id) != null),
        )
        .toList();
    final destinations = {
      for (final key in p.savedAccounts)
        if (key.startsWith("account:${network.name}:")) key,
      for (final room in all)
        if (networkOf(room.network) == network &&
            p.account(room.id) != localApple)
          // Not a bridge bot's chat: that is in the Matrix account.
          if (p.detected(room.id) case final String key
              when key.startsWith("account:${network.name}:"))
            key,
    };
    final selected = useState(<String>{});
    final destination = useState<String?>(null);
    final text = useTextEditingController();
    final query = useState("");
    final nameError = useState<String?>(null);
    final nameFocus = useFocusNode();
    final shown = rooms
        .where((r) => r.name.toLowerCase().contains(query.value))
        .toList();
    Future<void> commit() async {
      final target = destination.value;
      if (target == null || selected.value.isEmpty) return;
      final fresh = target == "create";
      final clear = target == "clear";
      if (fresh && text.text.trim().isEmpty) {
        // Said on the field itself (no snackbars or toasts, #56). The field
        // stays above the list, so this shows however far the chats have
        // scrolled, and the cursor goes to it.
        nameError.value = "Enter an account name first.";
        nameFocus.requestFocus();
        return;
      }
      final label = fresh
          ? text.text.trim()
          : clear
          ? "Use detected account or leave with no account"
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
            // Where the chats go stays put above the list: the button
            // below acts on it, and its error has to be in view.
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: Column(
                children: [
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: "Assign to"),
                    items: [
                      for (final id in destinations)
                        DropdownMenuItem(
                          value: id,
                          child: Text(
                            "${p.scopeName(id, network)} · ${originalAccount(id, network)}",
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
                      focusNode: nameFocus,
                      onChanged: (_) => nameError.value = null,
                      decoration: InputDecoration(
                        labelText: "Account name",
                        errorText: nameError.value,
                      ),
                      maxLength: 40,
                    ),
                ],
              ),
            ),
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                itemCount: shown.length + 1,
                itemBuilder: (_, i) {
                  if (i == 0) {
                    return Column(
                      children: [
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
                          : "No account yet",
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
    final rooms = ref
        .watch(roomMapProvider(session))
        .values
        .where((r) => p.account(r.id) == scope)
        .toList();
    final last = rooms
        .map((r) => r.lastTs?.toInt() ?? 0)
        .fold<int>(0, (a, b) => a > b ? a : b);
    final typing = ref.watch(typingPreferenceProvider);
    final sync = ref.watch(syncStatusProvider(session)).value;
    // A setting that only exists per account: nothing to follow.
    Widget option(String key, String title, bool fallback) => SettingsRow(
      title,
      value: p.value(key, fallback, scope: scope),
      onChanged: (v) => p.set(key, v, scope: scope),
    );
    // A setting the app also has: say where the value comes from, and offer
    // the way back once this account has its own.
    List<Widget> followed(String key, String title, bool fallback) {
      final from = inherited(p, key, scope);
      return [
        SettingsRow(
          title,
          source: from.label,
          own: from.own,
          value: p.value(key, fallback, scope: scope),
          onChanged: (v) => p.set(key, v, scope: scope),
        ),
        followRow(from, () => p.set(key, null, scope: scope)),
      ];
    }

    final colors = Theme.of(c).colorScheme;
    final title = p.scopeName(scope, network);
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
        : limitsNotice(network.label, rooms) ??
              "Text, files, replies, edits and reactions.";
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
                  onTap: () => c.openPage<void>(AssignChats(session, network)),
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
              ...followed("typing", "Share typing activity", typing),
              if (apple)
                option(
                  "shareAppleReads",
                  "Share read receipts",
                  p.value("shareAppleReads", false),
                )
              else
                ...followed(
                  "privateReceipts",
                  "Private Matrix receipts",
                  p.value("privateReceipts", false),
                ),
            ]),
            followNote(scope),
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
                  key != NetworkOption.servers,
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
