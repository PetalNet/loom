import "dart:async";
import "dart:convert";

import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DiagnosticsProperty, StringProperty;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/identity.dart";
import "../../../components/network_mark.dart";
import "../../../components/settings_rows.dart";
import "../../conversation/application/outgoing_typing.dart";
import "../../ghost/ghost_ui.dart";
import "../../inbox/application/room_reads.dart";
import "../../networks/registry.dart"
    show networkRegistryProvider, roomMapProvider;
import "../../push/application/push.dart";
import "../../push/presentation/notification_settings.dart";
import "../../session/domain/session.dart";
import "../application/control.dart";
import "../application/preferences.dart";
import "chat_preferences.dart";

bool combinedChat(Control prefs) => prefs.value("combined", true);

/// These labels are only for presentation. A recipient handle alone never
/// identifies the account that will send. Unresolved duplicates get a stable
/// number instead of changing as messages reorder the chip row.
Map<String, String> senderLabels(
  Control prefs,
  List<Endpoint> routes, {
  required String? Function(String room) senderLabel,
}) {
  final names = {
    for (final r in routes) r.roomId: prefs.label(r.roomId, r.network.label),
  };
  final detailed = Map.of(names);
  for (final r in routes) {
    final id = r.roomId;
    final name = names[id]!;
    if (!routes.any((a) => a.roomId != id && names[a.roomId] == name)) continue;
    final sender = senderLabel(id)?.trim();
    if (sender != null && sender.isNotEmpty) detailed[id] = "$name · $sender";
  }
  final result = Map.of(detailed);
  for (final r in routes) {
    final name = detailed[r.roomId]!;
    final same = routes.where((a) => detailed[a.roomId] == name).toList()
      ..sort((a, b) => a.roomId.compareTo(b.roomId));
    if (same.length < 2) continue;
    final number = same.indexWhere((a) => a.roomId == r.roomId) + 1;
    result[r.roomId] = "$number · $name";
  }
  return result;
}

const _keys = [
  "typing",
  "reaction.favorite",
  "reaction.quick",
  "notifications",
  "notificationPreview",
];

String routeSource(Control prefs, String id, String key) {
  if (prefs.local(key, roomScope(id)) != null) return "This chat";
  final owner = prefs.account(id);
  if (owner != null && prefs.local(key, owner) != null) return "Chat account";
  return "App default";
}

/// Freeze the selected set before confirmation. A later link must never
/// acquire an override from an action that didn't list that conversation.
Future<Set<String>> applyRouteSettings(
  Control prefs,
  Iterable<String> rooms,
  Map<String, Object?> changes,
) async {
  final failed = <String>{};
  final targets = rooms.toSet();
  for (final id in targets) {
    for (final key in _keys.where(changes.containsKey)) {
      try {
        await prefs.set(key, changes[key], scope: roomScope(id));
      } on Object {
        failed.add(id);
      }
    }
  }
  return failed;
}

class RouteSettingsPage extends ConsumerStatefulWidget {
  const new({
    required this.session,
    required this.person,
    required this.selected,
    super.key,
  });
  final LoomSession session;
  final Contact person;
  final String selected;

  @override
  ConsumerState<RouteSettingsPage> createState() => _RouteSettingsState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(DiagnosticsProperty<Contact>("person", person))
      ..add(StringProperty("selected", selected));
  }
}

class _RouteSettingsState extends ConsumerState<RouteSettingsPage> {
  late String _selected = widget.selected;
  bool _busy = false;
  String? _result;

  Future<void> _run(Future<String?> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _result = null;
    });
    String? result;
    try {
      result = await action();
    } on Object {
      result = "Couldn’t complete the change. Try again.";
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _result = result;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final prefs = ref.watch(controlProvider(session));
    final routes = {for (final r in widget.person.routes) r.roomId: r};
    final id = _selected;
    final scope = roomScope(id);
    final registry = ref.watch(networkRegistryProvider(session));
    final adapter = registry.forRoom(id);
    final local = adapter.deviceOnly;
    final receipt = adapter.receiptPreference;
    final room = ref.watch(roomMapProvider(session))[id];
    final person = widget.person;
    final (:protected, :chatGhost, :globalGhost) = ref.watch(
      ghostProvider(session).select(
        (g) => (
          protected: g.isRoomProtected(id),
          chatGhost: contactGhosted(g, person),
          globalGhost: g.isGlobalActive,
        ),
      ),
    );
    final attempt = prefs.attempts[id];
    final typingDefault = ref.watch(typingPreferenceProvider);
    final reactions = reactionsFor(ref, session, scope);
    final values = <String, Object>{
      "typing": prefs.value("typing", typingDefault, scope: scope),
      "reaction.favorite": reactions.favorite,
      "reaction.quick": jsonEncode(reactions.quick),
      "notifications": prefs.value("notifications", true, scope: scope),
      "notificationPreview": prefs.value(
        "notificationPreview",
        local ? "private" : "full",
        scope: scope,
      ),
    };
    String source(String key) => routeSource(prefs, id, key);
    final names = senderLabels(
      prefs,
      widget.person.routes,
      senderLabel: (room) => registry.forRoom(room).senderLabel(room),
    );
    String label(Endpoint r) => names[r.roomId]!;
    String stamp(DateTime? time) =>
        time?.toLocal().toString().split(".").first ?? "Unknown";
    Widget toggle(String title, String key, String hint) => SettingsRow(
      title,
      detail: "${source(key)} · $hint",
      value: values[key]! as bool,
      onChanged: _busy
          ? null
          : (value) => _run(() async {
              await prefs.set(key, value, scope: scope);
              return null;
            }),
    );
    Future<void> applyAll() async {
      final targets = Map.of(routes);
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text("All current routes"),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  "Copy typing, reactions and alerts to these chats on this device. Read receipts, Ghost Mode, mute and future links stay unchanged.",
                ),
                for (final r in targets.values)
                  ListTile(
                    title: Text(label(r)),
                    subtitle: Text("${r.network.label} · ${r.handle}"),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text("Cancel"),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text("Apply"),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
      await _run(() async {
        final failed = await applyRouteSettings(
          prefs,
          targets.keys,
          values,
        );
        return failed.isEmpty
            ? "Updated ${targets.length} routes on this device"
            : "Couldn’t save every setting for ${failed.map((key) => "${label(targets[key]!)} · ${targets[key]!.handle}").join(", ")}";
      });
    }

    final accepted = attempt?.result.startsWith("Accepted") ?? false;
    final confirmed =
        accepted &&
        room != null &&
        room.unread == BigInt.zero &&
        !room.markedUnread;
    final result = confirmed
        ? "Confirmed"
        : attempt?.result ?? "No attempt this session";
    final muted = local
        ? prefs.value("muted", false, scope: scope)
        : room?.muted;
    final preview = NoticePreview.parse(
      values["notificationPreview"]! as String,
    );
    return Scaffold(
      appBar: AppBar(title: const Text("Chat settings")),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            SettingsGroup(widget.person.name, [
              for (final r in routes.values)
                ListTile(
                  selected: r.roomId == id,
                  leading: switch (prefs.account(r.roomId)) {
                    final account? => AccountMark(
                      session: session,
                      network: r.network,
                      scope: account,
                    ),
                    null => Mark(r.network, size: 24),
                  },
                  title: Text(label(r)),
                  subtitle: Text("${r.network.label} · ${r.handle}"),
                  trailing: r.roomId == id
                      ? const Icon(Symbols.check_rounded)
                      : null,
                  onTap: _busy
                      ? null
                      : () => setState(() {
                          _selected = r.roomId;
                          _result = null;
                        }),
                ),
            ]),
            SettingsGroup("On this device", [
              // The same flag as the inbox swipe, chat menu and header.
              SettingsRow(
                "Ghost Mode for this chat",
                detail: chatGhost
                    ? "Protected · Read and typing signals are paused"
                    : globalGhost
                    ? "Protected · Ghost Mode is on everywhere"
                    : "Off",
                value: chatGhost,
                onChanged: (on) {
                  ref.read(preferencesProvider.notifier).tick();
                  unawaited(
                    ref
                        .read(ghostProvider(session))
                        .setChat(
                          person.id,
                          on ? ghostForever : null,
                          rooms: [for (final r in person.routes) r.roomId],
                        )
                        .catchError((Object _) {}),
                  );
                },
              ),
              if (adapter.readOnly)
                const SettingsRow(
                  "Read-only history",
                  detail: "This source only contains imported messages.",
                )
              else ...[
                toggle(
                  "Share typing activity",
                  "typing",
                  protected ? "Paused by Ghost Mode" : "New messages only",
                ),
                SettingsRow(
                  receipt.label,
                  detail: protected
                      ? "Paused by Ghost Mode"
                      : local
                      ? "Let this person see when you read their messages."
                      : "Clear your unread count privately. Bridges may behave differently.",
                  value: prefs.value(
                    receipt.key,
                    receipt.fallback,
                    scope: scope,
                  ),
                  onChanged: _busy
                      ? null
                      : (on) => _run(() async {
                          await prefs.set(receipt.key, on, scope: scope);
                          return null;
                        }),
                ),
              ],
              if (!adapter.readOnly && (room?.reactions ?? true))
                SettingsRow(
                  "Tapbacks",
                  detail:
                      "Favorite · ${source("reaction.favorite")}  ${reactions.favorite.isEmpty ? "Off" : reactions.favorite}\nQuick reactions · ${source("reaction.quick")}",
                  onTap: () => context.openPage<void>(
                    ReactionSettings(session: session, scope: scope),
                  ),
                )
              else
                const SettingsRow(
                  "Tapbacks",
                  detail: "Unavailable for this chat",
                ),
              SettingsRow(
                "Notifications",
                detail:
                    "${values["notifications"] == true ? "On" : "Off"} · ${source("notifications")}\n${preview.label} · ${source("notificationPreview")}",
                onTap: () => context.openPage<void>(
                  NotificationSettings(session: session, scope: scope),
                ),
              ),
              if (prefs.local(receipt.key, scope) != null ||
                  _keys.any((key) => prefs.local(key, scope) != null))
                SettingsRow(
                  "Reset chat overrides",
                  detail:
                      "Inherit typing, receipts, reactions and alerts again",
                  onTap: _busy
                      ? null
                      : () => _run(() async {
                          await prefs.set(receipt.key, null, scope: scope);
                          final failed = await applyRouteSettings(
                            prefs,
                            [id],
                            {for (final key in _keys) key: null},
                          );
                          return failed.isEmpty
                              ? "Inherited settings restored"
                              : "Couldn’t reset all overrides";
                        }),
                ),
              if (routes.length > 1)
                SettingsRow(
                  "All current routes",
                  detail:
                      "Review ${routes.length} chats before copying settings",
                  onTap: _busy ? null : applyAll,
                ),
              if (_result case final result?) SettingsRow(result),
            ]),
            SettingsGroup(
              local ? "On this device" : "Across devices",
              [
                SettingsRow(
                  "Mute chat",
                  detail: local
                      ? "Silence this conversation on this device"
                      : muted == null
                      ? "Status unknown"
                      : "Changes alerts across your connected clients",
                  value: muted,
                  onChanged: _busy || muted == null
                      ? null
                      : (on) => _run(() async {
                          await adapter.setMuted(id, on);
                          if (on) await dismissRoom(id);
                          return null;
                        }),
                ),
              ],
            ),
            SettingsGroup("Read status on this device", [
              SettingsRow(
                "Unread messages",
                detail: room?.unread.toString() ?? "Unknown",
              ),
              SettingsRow(
                "Marked unread manually",
                detail: room == null
                    ? "Unknown"
                    : room.markedUnread
                    ? "Yes"
                    : "No",
              ),
              SettingsRow(
                "Last read attempt",
                detail: attempt == null
                    ? result
                    : "$result · ${stamp(attempt.at)}",
              ),
              if (!local)
                SettingsRow("Last sync", detail: stamp(prefs.lastSync)),
              ListTile(
                title: const Text("Retry mark as read"),
                subtitle: protected
                    ? const Text("Disabled by Ghost Mode")
                    : null,
                enabled: !protected && !_busy,
                onTap: protected || _busy
                    ? null
                    : () => _run(() async {
                        await markRoomRead(ref, session, id);
                        return null;
                      }),
              ),
            ]),
          ],
        ),
      ),
    );
  }
}
