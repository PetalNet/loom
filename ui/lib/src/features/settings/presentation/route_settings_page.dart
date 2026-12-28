import "dart:async";
import "dart:convert";

import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DiagnosticsProperty, StringProperty;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/identity.dart";
import "../../../components/settings_rows.dart";
import "../../../shared/shown_id.dart";
import "../../conversation/application/outgoing_typing.dart";
import "../../ghost/ghost_ui.dart";
import "../../inbox/application/room_reads.dart";
import "../../networks/network_limits.dart";
import "../../networks/registry.dart"
    show
        NetworkAdapter,
        NetworkRegistry,
        ReceiptPreference,
        networkRegistryProvider,
        roomMapProvider;
import "../../people/application/address_book.dart";
import "../../push/application/push.dart";
import "../../push/presentation/notification_settings.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../application/control.dart";
import "../application/sender_labels.dart";
import "chat_preferences.dart";
import "inherited.dart";

export "combine_networks_page.dart" show CombineNetworksPage;

const _keys = [
  "typing",
  "reaction.favorite",
  "reaction.quick",
  "notifications",
  "notificationPreview",
];

/// Freeze the selected set before confirmation. A later link must never
/// acquire an override from an action that didn't list that conversation.
Future<Set<String>> applyRouteSettings(
  Control prefs,
  Iterable<String> rooms,
  Map<String, Object?> changes,
) async {
  final failed = <String>{};
  final Set<String> targets = rooms.toSet();
  for (final id in targets) {
    for (final String key in _keys.where(changes.containsKey)) {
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
  const new({required this.person, required this.selected, super.key});
  final Contact person;
  final String selected;

  @override
  ConsumerState<RouteSettingsPage> createState() => _RouteSettingsState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<Contact>("person", person))
      ..add(StringProperty("selected", selected));
  }
}

class _RouteSettingsState extends ConsumerState<RouteSettingsPage> {
  late String _selected = widget.selected;
  bool _busy = false;
  String? _result;

  /// The alert level each room of this page has of its own, as the account
  /// holds it (#253): null for none. A room is absent until that is read.
  final _mentionsOnly = <String, bool?>{};

  @override
  void initState() {
    super.initState();
    unawaited(_readMentionsOnly(_selected));
  }

  Future<void> _readMentionsOnly(String room, {bool again = false}) async {
    final Object account = ref.read(currentSessionProvider);
    if (account is! AccountAlerts) return;
    if (_mentionsOnly.containsKey(room) && !again) return;
    try {
      final bool? on = await account.mentionsOnly(roomId: room);
      if (mounted) setState(() => _mentionsOnly[room] = on);
    } on Object {
      // Without an answer the row stays out.
      if (mounted) setState(() => _mentionsOnly.remove(room));
    }
  }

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
    final LoomSession session = ref.watch(currentSessionProvider);
    final Control prefs = ref.watch(controlProvider(session));
    final Map<String, Endpoint> routes = {
      for (final r in widget.person.routes) r.roomId: r,
    };
    final String id = _selected;
    final String scope = roomScope(id);
    final NetworkRegistry registry = ref.watch(
      networkRegistryProvider(session),
    );
    final NetworkAdapter adapter = registry.forRoom(id);
    final bool local = adapter.deviceOnly;
    final ReceiptPreference receipt = adapter.receiptPreference;
    final RoomSummary? room = ref.watch(roomMapProvider(session)).value?[id];
    final bool readOnly = room?.readOnly ?? false;
    final bool protected = ref.watch(
      ghostProvider(session).select((g) => g.isRoomProtected(id)),
    );
    final bool typingDefault = ref.watch(typingPreferenceProvider);
    final ({String favorite, List<String> quick}) reactions = reactionsFor(
      prefs,
      scope,
    );
    final values = <String, Object>{
      "typing": prefs.value("typing", typingDefault, scope: scope),
      "reaction.favorite": reactions.favorite,
      "reaction.quick": jsonEncode(reactions.quick),
      "notifications": prefs.value("notifications", true, scope: scope),
      "notificationPreview": prefs.value(
        "notificationPreview",
        "full",
        scope: scope,
      ),
    };
    SettingsPart part(String detail, String key) {
      final Inherited from = inherited(prefs, key, scope);
      return (detail: detail, source: from.label, own: from.own);
    }

    final Map<String, String> names = senderLabels(
      prefs,
      widget.person.routes,
      senderLabel: (room) => registry.forRoom(room).senderLabel(room),
    );
    String label(Endpoint r) => names[r.roomId]!;
    Widget toggle(String title, String key, String hint) => SettingsRow(
      title,
      detail: hint,
      source: inherited(prefs, key, scope).label,
      own: inherited(prefs, key, scope).own,
      value: values[key]! as bool,
      onChanged: _busy
          ? null
          : (value) => _run(() async {
              await prefs.set(key, value, scope: scope);
              return null;
            }),
    );
    Future<void> applyAll() async {
      final Map<String, Endpoint> targets = Map.of(routes);
      final bool? ok = await showDialog<bool>(
        context: context,
        // It holds the routes to read.
        // ignore: loom_lints/shared_confirm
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
                    subtitle: Text(
                      "${prefs.networkLabel(r.roomId, r.network.label)} · ${shownHandle(r.handle)}",
                    ),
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
        final Set<String> failed = await applyRouteSettings(
          prefs,
          targets.keys,
          values,
        );
        return failed.isEmpty
            ? "Updated ${targets.length} routes on this device"
            : "Couldn’t save every setting for ${failed.map((key) => "${label(targets[key]!)} · ${targets[key]!.handle}").join(", ")}";
      });
    }

    final bool? muted = room?.muted;
    // A chat of agents alone, while agents are kept to mentions (#537): that
    // is what it does until it has a level of its own.
    final bool quietAgents = ref.watch(
      addressBookProvider(session)
          .select((b) => b.agentQuiet && b.agentChats.contains(id)),
    );
    final bool? own = _mentionsOnly[id];
    final NoticePreview preview = NoticePreview.parse(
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
                SettingsRow(
                  label(r),
                  detail:
                      "${prefs.networkLabel(r.roomId, r.network.label)} · ${shownHandle(r.handle)}",
                  selected: r.roomId == id,
                  chevron: false,
                  leading: switch (prefs.account(r.roomId)) {
                    final String account? => AccountMark(
                      network: r.network,
                      scope: account,
                    ),
                    null => roomMark(prefs, r.roomId, r.network, 24),
                  },
                  trailing: r.roomId == id
                      ? const Icon(Symbols.check_rounded)
                      : null,
                  onTap: _busy
                      ? null
                      : () => setState(() {
                          _selected = r.roomId;
                          unawaited(_readMentionsOnly(r.roomId));
                          _result = null;
                        }),
                ),
            ]),
            SettingsGroup("On this device", [
              if (readOnly)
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
                  source: inherited(prefs, receipt.key, scope).label,
                  own: inherited(prefs, receipt.key, scope).own,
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
              if (!readOnly && (room?.reactions ?? true))
                SettingsRow(
                  "Tapbacks",
                  parts: [
                    part(
                      "Favorite  ${reactions.favorite.isEmpty ? "Off" : reactions.favorite}",
                      "reaction.favorite",
                    ),
                    part("Quick reactions", quickKey),
                  ],
                  onTap: () =>
                      context.openPage<void>(ReactionSettings(scope: scope)),
                )
              else
                const SettingsRow(
                  "Tapbacks",
                  detail: "Unavailable for this chat",
                ),
              if (room != null && !readOnly)
                if (limitsNotice(
                      switch (routes[id]) {
                        final Endpoint r => prefs.networkLabel(
                          r.roomId,
                          r.network.label,
                        ),
                        null => room.name,
                      },
                      [room],
                    )
                    case final limits?)
                  SettingsRow("Message support", detail: limits),
              SettingsRow(
                "Notifications",
                parts: [
                  part(
                    values["notifications"] == true ? "On" : "Off",
                    "notifications",
                  ),
                  part(preview.label, "notificationPreview"),
                ],
                onTap: () =>
                    context.openPage<void>(NotificationSettings(scope: scope)),
              ),
              if (prefs.local(receipt.key, scope) != null ||
                  _keys.any((key) => prefs.local(key, scope) != null))
                SettingsRow(
                  "Reset chat overrides",
                  detail: "Typing, receipts, reactions and alerts follow the chat account or the app again",
                  leading: const Icon(Symbols.restore_rounded),
                  onTap: _busy
                      ? null
                      : () => _run(() async {
                          await prefs.set(receipt.key, null, scope: scope);
                          final Set<String> failed = await applyRouteSettings(
                            prefs,
                            [id],
                            {for (final key in _keys) key: null},
                          );
                          return failed.isEmpty
                              ? "This chat follows its account and the app again"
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
            if (!readOnly) followNote(scope),
            SettingsGroup(local ? "On this device" : "Across devices", [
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
                        try {
                          await adapter.setMuted(id, on);
                        } finally {
                          // Muting replaces the chat's own rule and
                          // unmuting leaves it with none: the row below
                          // is read again, not shown as it was.
                          await _readMentionsOnly(id, again: true);
                        }
                        if (on) await dismissRoom(id);
                        return null;
                      }),
              ),
              // The account's rule for this chat, between its default
              // and Mute. A muted chat has nothing left to narrow.
              // It opens once the account has answered for this chat.
              if (session case final AccountAlerts account when !local)
                SettingsReveal(
                  show: muted == false && _mentionsOnly.containsKey(id),
                  child: SettingsRow(
                    "Mentions and keywords only",
                    detail: quietAgents && own == null
                        ? "On for all agents. Switch off to hear every message here."
                        : "Other messages in this chat stay quiet on every client",
                    value: own ?? quietAgents,
                    onChanged: _busy
                        ? null
                        : (on) => _run(() async {
                            // Where agents are quiet anyway, on is no level
                            // of its own and off has to be one.
                            final bool? next = quietAgents
                                ? (on ? null : false)
                                : (on ? true : null);
                            await account.setMentionsOnly(roomId: id, on: next);
                            _mentionsOnly[id] = next;
                            return null;
                          }),
                  ),
                ),
            ]),
            SettingsGroup(null, [
              SettingsRow(
                "Read status",
                detail: _unread(room),
                onTap: () => context.openPage<void>(_ReadStatus(id)),
              ),
            ]),
          ],
        ),
      ),
    );
  }
}

/// What the "Read status" row says before it is opened.
String _unread(RoomSummary? room) => switch (room) {
  null => "Unknown",
  final r when r.unread > BigInt.zero => "${r.unread} unread",
  final r when r.markedUnread => "Marked unread",
  _ => "Nothing unread",
};

/// What the "Read status" row of a chat's settings opens (#418): each part
/// of it, and a way to send the read again.
class _ReadStatus extends ConsumerStatefulWidget {
  const new(this.id);
  final String id;

  @override
  ConsumerState<_ReadStatus> createState() => _ReadStatusState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(StringProperty("id", id));
  }
}

class _ReadStatusState extends ConsumerState<_ReadStatus> {
  bool _busy = false;
  String? _failure;

  Future<void> _retry(LoomSession session) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      await markRoomRead(ref, session, widget.id);
    } on Object {
      _failure = "Couldn’t complete the change. Try again.";
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final String id = widget.id;
    final LoomSession session = ref.watch(currentSessionProvider);
    final Control prefs = ref.watch(controlProvider(session));
    final RoomSummary? room = ref.watch(roomMapProvider(session)).value?[id];
    final bool local = ref
        .watch(networkRegistryProvider(session))
        .forRoom(id)
        .deviceOnly;
    final bool protected = ref.watch(
      ghostProvider(session).select((g) => g.isRoomProtected(id)),
    );
    final ({DateTime at, String result})? attempt = prefs.attempts[id];
    final bool accepted = attempt?.result.startsWith("Accepted") ?? false;
    final bool confirmed =
        accepted &&
        room != null &&
        room.unread == BigInt.zero &&
        !room.markedUnread;
    final String result = confirmed
        ? "Confirmed"
        : attempt?.result ?? "No attempt this session";
    String stamp(DateTime? time) =>
        time?.toLocal().toString().split(".").first ?? "Unknown";
    return Scaffold(
      appBar: AppBar(title: const Text("Read status")),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            SettingsGroup("On this device", [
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
              SettingsReveal(
                show: !protected,
                child: SettingsRow(
                  "Retry mark as read",
                  detail: _failure,
                  failed: _failure != null,
                  onTap: _busy ? null : () => _retry(session),
                ),
              ),
            ]),
            if (protected)
              const SettingsNote(
                Symbols.visibility_off_rounded,
                "Ghost Mode protects this chat, so Loom doesn’t mark it as read.",
              ),
          ],
        ),
      ),
    );
  }
}
