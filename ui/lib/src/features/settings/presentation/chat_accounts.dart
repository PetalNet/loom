import "dart:async";
import "dart:convert";
import "dart:math" as math;

import "package:clock/clock.dart";
import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        EnumProperty,
        FlagProperty,
        IntProperty,
        IterableProperty,
        ObjectFlagProperty,
        StringProperty;
import "package:flutter/services.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:intl/intl.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/avatar.dart";
import "../../../components/chats_pending.dart";
import "../../../components/empty_state.dart";
import "../../../components/identity.dart";
import "../../../components/network_mark.dart";
import "../../../components/settings_rows.dart";
import "../../conversation/application/outgoing_typing.dart";
import "../../conversation/presentation/open_chat.dart";
import "../../networks/network_limits.dart";
import "../../networks/registry.dart" show roomMapProvider;
import "../../openbubbles/application/network.dart";
import "../../openbubbles/presentation/local_page.dart";
import "../../people/application/people.dart";
import "../../push/application/push.dart" show pushSupported;
import "../../push/presentation/notification_settings.dart";
import "../../session/application/account.dart";
import "../../session/application/sync.dart";
import "../../session/data/live_session.dart";
import "../../session/domain/session.dart";
import "../application/control.dart";
import "../application/preferences.dart";
import "chat_preferences.dart";
import "inherited.dart";

/// An account as its network and login, whatever name was chosen for it.
String originalAccount(Control p, String scope, Network n) {
  if (scope == localApple) return "OpenBubbles · On this phone";
  if (n == Network.matrix) return "Matrix · Main login";
  final String label = p.scopeNetworkLabel(scope, n);
  final String raw = scope.substring("account:${n.name}:".length);
  if (raw.startsWith("manual-")) return "$label · Manually assigned";
  try {
    final pair = jsonDecode(raw) as List;
    return "$label · ${pair.last}";
  } on Object {
    return label;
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

/// [_count] of [n] of the [chats], once there are any to count.
String _countOf(AsyncValue<void> chats, int n) => chats.hasValue
    ? _count(n)
    : chats.hasError
    ? "Can't load your chats"
    : "Loading chats…";

Widget _badge(
  ColorScheme colors,
  IconData icon,
  String text, {
  bool active = false,
}) {
  final Color ink = active
      ? colors.onSecondaryContainer
      : colors.onSurfaceVariant;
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
  const new({super.key});
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final Control p = ref.watch(controlProvider(session));
    final AsyncValue<Map<String, RoomSummary>> chats = ref.watch(
      roomMapProvider(session),
    );
    final Iterable<RoomSummary> rooms = chats.value?.values ?? const [];
    final accounts = <String, Network>{
      "account:matrix:home": Network.matrix,
      if (ref.watch(localIMessageProvider)) localApple: Network.imessage,
      for (final scope in p.savedAccounts) scope: ?p.scopeNetwork(scope),
      for (final room in rooms)
        // A bridge bot's chat sits in the Matrix account whatever it bridges.
        if (p.account(room.id) case final String key)
          key: p.scopeNetwork(key) ?? networkOf(room.network),
    };
    final history = <RoomSummary>[];
    final unresolved = <Network, List<RoomSummary>>{};
    for (final room in rooms) {
      if (p.account(room.id) == null) {
        if (room.onOtherDevice && !room.invite && !room.isSpace) {
          history.add(room);
          continue;
        }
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
      final String original = [
        originalAccount(p, id, n),
        ?p.scopeHost(id, n),
      ].join(" · ");
      final custom = p.local("name", id) as String?;
      final apple = id == localApple;
      final String detail = apple
          ? "OpenBubbles · On this phone"
          : n == Network.matrix
          ? session.userId()
          : _countOf(chats, counts[id] ?? 0);
      return SettingsRow(
        custom ?? (apple ? n.label : original),
        detail: custom != null && !apple ? "$original · $detail" : detail,
        leading: AccountMark(network: n, scope: id, size: 36),
        onTap: () => c.openPage<void>(_AccountPage(n, id)),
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
            if (history.isNotEmpty)
              SettingsGroup(null, [
                SettingsRow(
                  "Local bridge history",
                  detail: "${_count(history.length)} · On other devices",
                  leading: const Icon(Symbols.history_rounded),
                  onTap: () => c.openPage<void>(const _LocalHistory()),
                ),
              ]),
            if (unresolved.isNotEmpty) ...[
              SettingsGroup(noAccountTitle, [
                for (final group in unresolved.entries)
                  SettingsRow(
                    p.bridgesLabel(group.key, group.value.map((r) => r.id)),
                    leading: Mark(group.key, size: 36),
                    detail: "${_count(group.value.length)} · Choose an account",
                    onTap: () => c.openPage<void>(AssignChats(group.key)),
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
}

class _LocalHistory extends ConsumerWidget {
  const new();

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final Control p = ref.watch(controlProvider(session));
    final Map<String, Contact> contacts = {
      for (final chat
          in ref.watch(contactsProvider(session)).value ?? const <Contact>[])
        for (final route in chat.routes) route.roomId: chat,
    };
    final List<RoomSummary> rooms = [
      for (final room
          in ref.watch(roomMapProvider(session)).value?.values ??
              const <RoomSummary>[])
        if (room.onOtherDevice &&
            !room.invite &&
            !room.isSpace &&
            p.account(room.id) == null)
          room,
    ];
    return Scaffold(
      appBar: AppBar(title: const Text("Local bridge history")),
      body: SafeArea(
        child: ListView.builder(
          itemCount: rooms.length + 1,
          itemBuilder: (context, index) {
            if (index == 0) {
              return const SettingsNote(Symbols.info_rounded, localBridgeLine);
            }
            final RoomSummary room = rooms[index - 1];
            final Contact? chat = contacts[room.id];
            final Network network = networkOf(room.network);
            return SettingsRow(
              chatName(room),
              leading: Mark(network, size: 36),
              detail: network.label,
              onTap: chat == null
                  ? null
                  : () => openChat(c, chat, room: room.id),
            );
          },
        ),
      ),
    );
  }
}

/// Moves a network's chats to one of its accounts, a new local label, or
/// back to no account: check the chats, then say where they go.
class AssignChats extends HookConsumerWidget {
  const new(this.network, {super.key});
  final Network network;
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final Control p = ref.watch(controlProvider(session));
    final AsyncValue<Map<String, RoomSummary>> rooms = ref.watch(
      roomMapProvider(session),
    );
    final List<RoomSummary> all = (rooms.value ?? const <String, RoomSummary>{})
        .values
        .where(
          (r) =>
              networkOf(r.network) == network &&
              // Not a chat until it is accepted (#242).
              !r.invite &&
              p.account(r.id) != localApple,
        )
        .toList();
    final TextEditingController search = useTextEditingController();
    final ValueNotifier<String> query = useState("");
    final ValueNotifier<Set<String>> selected = useState(const <String>{});
    final String needle = query.value.trim().toLowerCase();
    // A chat with a login of its own can't be moved to another. One that was
    // assigned by hand before its bridge reported a different login can only
    // drop that assignment.
    final changed = <RoomSummary>[];
    final loose = <RoomSummary>[];
    final assigned = <RoomSummary>[];
    for (final r in all) {
      if (p.detected(r.id) != null) {
        if (p.account(r.id) == null) changed.add(r);
      } else {
        (p.account(r.id) == null ? loose : assigned).add(r);
      }
    }
    final List<RoomSummary> chosen = [
      ...loose,
      ...assigned,
    ].where((r) => selected.value.contains(r.id)).toList();
    List<RoomSummary> found(List<RoomSummary> rooms) => [
      for (final r in rooms)
        if (chatName(r).toLowerCase().contains(needle)) r,
    ];
    final List<(String, List<RoomSummary>)> groups = [
      ("No account", found(loose)),
      ("Assigned by you", found(assigned)),
    ];
    final List<RoomSummary> moved = found(changed);
    // The account's own name, else the login it is.
    String name(String scope) =>
        p.local("name", scope) as String? ?? originalAccount(p, scope, network);

    Future<void> assign() async {
      final ({String? account, String? name})? picked =
          await showDialog<({String? account, String? name})>(
            context: c,
            builder: (_) => _AssignDialog(
              network: network,
              count: chosen.length,
              accounts: {
                for (final key in p.savedAccounts)
                  if (key.startsWith("account:${network.name}:")) key,
                for (final r in all)
                  // Not a bridge bot's chat: that is in the Matrix account.
                  if (p.detected(r.id) case final String key
                      when key.startsWith("account:${network.name}:"))
                    key,
              },
              removable: chosen.any((r) => p.assigned(r.id) != null),
            ),
          );
      if (picked == null) return;
      String? account = picked.account;
      if (picked.name case final name?) {
        account =
            "account:${network.name}:manual-${clock.now().microsecondsSinceEpoch}";
        await p.set("name", name, scope: account);
      }
      for (final r in chosen) {
        // Its bridge may have reported a login while the dialog was open.
        if (account != null && p.detected(r.id) != null) continue;
        await p.set("assignment", account, scope: roomScope(r.id));
      }
      if (c.mounted) selected.value = const {};
    }

    Future<void> useDetected() async {
      for (final r in moved) {
        await p.set("assignment", null, scope: roomScope(r.id));
      }
    }

    void toggle(Iterable<RoomSummary> rooms, {required bool on}) {
      final Set<String> ids = rooms.map((r) => r.id).toSet();
      selected.value = on
          ? selected.value.union(ids)
          : selected.value.difference(ids);
    }

    final ColorScheme colors = Theme.of(c).colorScheme;
    final listed = [...loose, ...assigned, ...changed];
    final String label = p.bridgesLabel(
      network,
      (listed.isEmpty ? all : listed).map((r) => r.id),
    );
    return Scaffold(
      appBar: AppBar(title: Text("$label chats")),
      bottomNavigationBar: loose.isEmpty && assigned.isEmpty
          ? null
          : _AssignBar(
              count: chosen.length,
              onAssign: chosen.isEmpty ? null : assign,
            ),
      body: !rooms.hasValue
          ? Center(child: ChatsPending(rooms))
          : listed.isEmpty
          ? Center(
              child: SingleChildScrollView(
                child: EmptyState(
                  Symbols.forum_rounded,
                  "Nothing to assign",
                  "Every $label chat already has an account.",
                  mark: Mark(network, size: 40),
                ),
              ),
            )
          : LayoutBuilder(
              builder: (_, size) {
                final num side = 16 + math.max(0, (size.maxWidth - 720) / 2);
                final inset = EdgeInsets.symmetric(horizontal: side.toDouble());
                return Column(
                  children: [
                    Padding(
                      padding: inset.copyWith(top: 8, bottom: 8),
                      child: SearchBar(
                        controller: search,
                        hintText: "Search chats",
                        elevation: const WidgetStatePropertyAll(0),
                        backgroundColor: WidgetStatePropertyAll(
                          colors.surfaceContainerHigh,
                        ),
                        padding: const WidgetStatePropertyAll(
                          EdgeInsets.symmetric(horizontal: 16),
                        ),
                        leading: const Icon(Symbols.search_rounded),
                        trailing: query.value.isEmpty
                            ? null
                            : [
                                IconButton(
                                  tooltip: "Clear search",
                                  onPressed: () {
                                    search.clear();
                                    query.value = "";
                                  },
                                  icon: const Icon(Symbols.close_rounded),
                                ),
                              ],
                        onChanged: (v) => query.value = v,
                      ),
                    ),
                    Expanded(
                      child: CustomScrollView(
                        slivers: [
                          if (moved.isNotEmpty) ...[
                            SliverPadding(
                              padding: inset,
                              sliver: SliverToBoxAdapter(
                                child: _GroupHeading(
                                  "Login changed",
                                  trailing: TextButton(
                                    onPressed: useDetected,
                                    child: const Text("Use new login"),
                                  ),
                                ),
                              ),
                            ),
                            SliverPadding(
                              padding: inset,
                              sliver: SliverList.builder(
                                itemCount: moved.length,
                                itemBuilder: (_, i) => _ChatTile(
                                  moved[i],
                                  detail:
                                      "You chose ${name(p.assigned(moved[i].id)!)}. "
                                      "It now comes through ${name(p.detected(moved[i].id)!)}.",
                                  first: i == 0,
                                  last: i == moved.length - 1,
                                ),
                              ),
                            ),
                          ],
                          for (final (title, rooms) in groups)
                            if (rooms.isNotEmpty) ...[
                              SliverPadding(
                                padding: inset,
                                sliver: SliverToBoxAdapter(
                                  child: _GroupHeading(
                                    title,
                                    checked: switch (rooms
                                        .where(
                                          (r) => selected.value.contains(r.id),
                                        )
                                        .length) {
                                      0 => false,
                                      final int n when n == rooms.length =>
                                        true,
                                      _ => null,
                                    },
                                    onChecked: (on) => toggle(rooms, on: on),
                                  ),
                                ),
                              ),
                              SliverPadding(
                                padding: inset,
                                sliver: SliverList.builder(
                                  itemCount: rooms.length,
                                  itemBuilder: (_, i) => _ChatTile(
                                    rooms[i],
                                    detail: switch (p.account(rooms[i].id)) {
                                      final String id? => name(id),
                                      null => null,
                                    },
                                    first: i == 0,
                                    last: i == rooms.length - 1,
                                    selected: selected.value.contains(
                                      rooms[i].id,
                                    ),
                                    onChanged: (on) =>
                                        toggle([rooms[i]], on: on),
                                  ),
                                ),
                              ),
                            ],
                          if (moved.isEmpty &&
                              groups.every((g) => g.$2.isEmpty))
                            const SliverFillRemaining(
                              hasScrollBody: false,
                              child: EmptyState(
                                Symbols.search_off_rounded,
                                "No matching chats",
                                "Try another part of the chat’s name.",
                              ),
                            ),
                          const SliverToBoxAdapter(child: SizedBox(height: 24)),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(EnumProperty<Network>("network", network));
  }
}

/// A group's name over its chats. With [onChecked], the whole heading is the
/// parent checkbox of the group, in line with the chats' own.
class _GroupHeading extends StatelessWidget {
  const new(this.title, {this.checked = false, this.onChecked, this.trailing});
  final String title;

  /// Null while only some of the group is checked.
  final bool? checked;
  final ValueChanged<bool>? onChecked;
  final Widget? trailing;

  @override
  Widget build(BuildContext c) {
    final ThemeData theme = Theme.of(c);
    final label = Text(
      title,
      style: theme.textTheme.labelLarge?.copyWith(
        color: theme.colorScheme.primary,
        fontWeight: FontWeight.w600,
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 4),
      child: onChecked == null
          ? Padding(
              padding: const EdgeInsets.only(left: 16),
              child: Row(
                children: [
                  Expanded(child: label),
                  ?trailing,
                ],
              ),
            )
          : Material(
              type: MaterialType.transparency,
              child: CheckboxListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                minTileHeight: 48,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                title: label,
                checkboxSemanticLabel: "Select all",
                tristate: true,
                value: checked,
                // A partly checked group fills up first.
                onChanged: (_) => onChecked!(checked != true),
              ),
            ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("title", title))
      ..add(DiagnosticsProperty<bool?>("checked", checked))
      ..add(ObjectFlagProperty.has("onChecked", onChecked));
  }
}

/// One chat of a group, in the shape of a settings row. A checked chat is
/// tinted and rounded all the way round.
class _ChatTile extends StatelessWidget {
  const new(
    this.room, {
    required this.first,
    required this.last,
    this.detail,
    this.selected = false,
    this.onChanged,
  });
  final RoomSummary room;
  final String? detail;
  final bool first;
  final bool last;
  final bool selected;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext c) {
    final ThemeData theme = Theme.of(c);
    final ColorScheme colors = theme.colorScheme;
    final Color ink = selected ? colors.onSecondaryContainer : colors.onSurface;
    final avatar = Avatar(
      Contact(
        id: room.id,
        name: chatName(room),
        kind: room.isChannel ? Kind.channels : Kind.chats,
        routes: [
          Endpoint(
            roomId: room.id,
            network: networkOf(room.network),
            handle: room.dmIdentifiers.firstOrNull ?? room.id,
          ),
        ],
      ),
      size: 40,
      badges: false,
    );
    final title = Text(
      chatName(room),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.bodyLarge?.copyWith(
        color: ink,
        fontWeight: FontWeight.w500,
      ),
    );
    final Text? subtitle = switch (detail) {
      final String d? => Text(
        d,
        style: theme.textTheme.bodyMedium?.copyWith(
          color: selected ? ink : colors.onSurfaceVariant,
        ),
      ),
      null => null,
    };
    const padding = EdgeInsets.symmetric(horizontal: 16);
    return Padding(
      padding: EdgeInsets.only(top: first ? 0 : SettingsSurface.gap),
      child: SettingsSurface(
        above: first || selected ? 0 : 1,
        below: last || selected ? 0 : 1,
        selected: selected,
        child: onChanged == null
            ? ListTile(
                contentPadding: padding,
                minTileHeight: 64,
                leading: avatar,
                title: title,
                subtitle: subtitle,
              )
            : CheckboxListTile(
                contentPadding: padding,
                minTileHeight: 64,
                secondary: avatar,
                title: title,
                subtitle: subtitle,
                value: selected,
                onChanged: (v) => onChanged!(v ?? false),
              ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<RoomSummary>("room", room))
      ..add(StringProperty("detail", detail))
      ..add(FlagProperty("first", value: first, ifTrue: "first"))
      ..add(FlagProperty("last", value: last, ifTrue: "last"))
      ..add(FlagProperty("selected", value: selected, ifTrue: "selected"))
      ..add(ObjectFlagProperty.has("onChanged", onChanged));
  }
}

/// How many chats are checked, and the button that says where they go.
class _AssignBar extends StatelessWidget {
  const new({required this.count, required this.onAssign});
  final int count;
  final VoidCallback? onAssign;

  @override
  Widget build(BuildContext c) {
    final ColorScheme colors = Theme.of(c).colorScheme;
    return Material(
      color: colors.surfaceContainerHigh,
      child: SafeArea(
        top: false,
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(32, 8, 16, 8),
              child: SizedBox(
                width: double.infinity,
                // Large text puts the button on a line of its own.
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 16,
                  runSpacing: 4,
                  children: [
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        count == 0
                            ? "No chats selected"
                            : "${_count(count)} selected",
                        style: Theme.of(c).textTheme.bodyLarge?.copyWith(
                          color: count == 0
                              ? colors.onSurfaceVariant
                              : colors.onSurface,
                        ),
                      ),
                    ),
                    FilledButton(
                      onPressed: onAssign,
                      child: const Text("Choose account"),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(IntProperty("count", count))
      ..add(ObjectFlagProperty.has("onAssign", onAssign));
  }
}

/// Asks which account the checked chats go to. Pops an existing account, the
/// name of a new one, or neither to leave the chats with no account.
class _AssignDialog extends HookConsumerWidget {
  const new({
    required this.network,
    required this.count,
    required this.accounts,
    required this.removable,
  });
  final Network network;
  final int count;
  final Set<String> accounts;

  /// Whether any of the chats has an assignment to drop.
  final bool removable;

  static const _fresh = "new";
  static const _none = "none";

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final Control p = ref.watch(controlProvider(session));
    final ThemeData theme = Theme.of(c);
    final ValueNotifier<String?> choice = useState<String?>(
      accounts.isEmpty && !removable ? _fresh : null,
    );
    final TextEditingController text = useTextEditingController();
    final FocusNode focus = useFocusNode();
    final ValueNotifier<String?> error = useState<String?>(null);
    void submit() {
      final String? picked = choice.value;
      if (picked == null) return;
      if (picked != _fresh) {
        Navigator.pop(c, (
          account: picked == _none ? null : picked,
          name: null,
        ));
        return;
      }
      final String name = text.text.trim();
      if (name.isEmpty) {
        // Said on the field itself (no snackbars or toasts, #56).
        error.value = "Enter an account name first.";
        focus.requestFocus();
        return;
      }
      Navigator.pop(c, (account: null, name: name));
    }

    Widget option(String value, String title, String? detail) =>
        RadioListTile<String>(
          value: value,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyLarge,
          ),
          subtitle: detail == null
              ? null
              : Text(
                  detail,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
        );

    // It holds the accounts to choose from.
    // ignore: loom_lints/shared_confirm
    return AlertDialog(
      title: Text("Assign ${_count(count)} to"),
      // The options' own padding brings them in line with the title.
      contentPadding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: RadioGroup<String>(
            groupValue: choice.value,
            onChanged: (v) {
              choice.value = v;
              error.value = null;
              if (v == _fresh) {
                WidgetsBinding.instance.addPostFrameCallback(
                  (_) => focus.requestFocus(),
                );
              }
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final id in accounts)
                  option(
                    id,
                    p.scopeName(id, network),
                    // A label made here has no login to name.
                    id.startsWith("account:${network.name}:manual-")
                        ? null
                        : originalAccount(p, id, network),
                  ),
                option(_fresh, "New account", null),
                if (choice.value == _fresh)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                    child: TextField(
                      controller: text,
                      focusNode: focus,
                      autofocus: true,
                      maxLength: 40,
                      onChanged: (_) => error.value = null,
                      onSubmitted: (_) => submit(),
                      decoration: InputDecoration(
                        hintText: "Account name",
                        errorMaxLines: 2,
                        errorText: error.value,
                      ),
                    ),
                  ),
                if (removable) option(_none, "No account", null),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: Text(
                    "This only changes settings on this device. Messages "
                    "still go where they went before.",
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: const Text("Cancel"),
        ),
        TextButton(
          onPressed: choice.value == null ? null : submit,
          child: const Text("Assign"),
        ),
      ],
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(EnumProperty<Network>("network", network))
      ..add(IntProperty("count", count))
      ..add(IterableProperty<String>("accounts", accounts))
      ..add(FlagProperty("removable", value: removable, ifTrue: "removable"));
  }
}

class _AccountPage extends HookConsumerWidget {
  const new(this.network, this.scope);
  final Network network;
  final String scope;
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final Control p = ref.watch(controlProvider(session));
    final apple = scope == localApple;
    final OpenBubblesNetwork local = useListenable(
      ref.watch(openBubblesProvider),
    );
    final AsyncSnapshot<String?> engine = useFuture(
      useMemoized(
        () => apple
            ? const MethodChannel("dev.petalnet.loom/engine_file")
                  .invokeMethod<String>("status")
            : Future<String?>.value(),
        [apple],
      ),
    );
    final AsyncValue<Map<String, RoomSummary>> chats = ref.watch(
      roomMapProvider(session),
    );
    final List<RoomSummary> rooms =
        (chats.value ?? const <String, RoomSummary>{}).values
            .where((r) => p.account(r.id) == scope)
            .toList();
    final int last = rooms
        .map((r) => r.lastTs?.toInt() ?? 0)
        .fold<int>(0, (a, b) => a > b ? a : b);
    final bool typing = ref.watch(typingPreferenceProvider);
    final String? sync = ref.watch(syncStatusProvider(session)).value;
    // A setting that only exists per account: nothing to follow.
    Widget option(String key, String title, bool fallback) => SettingsRow(
      title,
      value: p.value(key, fallback, scope: scope),
      onChanged: (v) => p.set(key, v, scope: scope),
    );
    // A setting the app also has: say where the value comes from, and offer
    // the way back once this account has its own.
    List<Widget> followed(String key, String title, bool fallback) {
      final Inherited from = inherited(p, key, scope);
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

    final ColorScheme colors = Theme.of(c).colorScheme;
    final String title = p.scopeName(scope, network);
    final String original = originalAccount(p, scope, network);
    final matrix = network == Network.matrix;
    final bool bridged = !apple && !matrix;
    final bool remote = rooms.any((r) => r.onOtherDevice);
    final String? activity = last > 0
        ? DateFormat.yMMMd().add_jm().format(
            DateTime.fromMillisecondsSinceEpoch(last),
          )
        : null;
    final int count = rooms.length;
    final int reacting = rooms.where((r) => r.reactions).length;
    final String status = apple
        ? (local.connected ? "Connected" : "Setup · ${local.stage}")
        : switch (sync) {
            "synced" => "Matrix synced",
            "running" => "Matrix connecting",
            _ => "Sync unknown",
          };
    final String capabilities = apple
        ? "Direct text, replies, edits and unsend on eligible messages."
        : matrix
        ? "Text, files, voice, edits, typing and receipts."
        : limitsNotice(p.scopeNetworkLabel(scope, network), rooms) ??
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
                      AccountMark(network: network, scope: scope, size: 56),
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
                      _badge(
                        colors,
                        Symbols.forum_rounded,
                        apple ? _count(count) : _countOf(chats, count),
                      ),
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
                      (local.state.isEmpty
                          ? local.busy
                                ? "Checking…"
                                : "Not connected"
                          : local.handles.isEmpty
                          ? "No addresses available"
                          : local.handles.join(" · ")),
                ),
                SettingsRow(
                  "Saved history",
                  detail: local.historyFailed
                      ? "Couldn’t open history"
                      : "${_count(count)} · ${local.backup == null ? "No backup open" : "Backup available"}",
                ),
              ]),
            if (pushSupported && apple) const IMessageDelivery(),
            if (pushSupported && matrix && session is LiveSession)
              const MatrixDeliveryControls(),
            SettingsGroup("Messaging", [
              if (bridged)
                SettingsRow(
                  "Review chat assignments",
                  detail: chats.hasValue
                      ? "${_count(count)} assigned"
                      : _countOf(chats, count),
                  leading: const Icon(Symbols.account_tree_rounded),
                  onTap: () => c.openPage<void>(AssignChats(network)),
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
                onTap: () => c.openPage<void>(ReactionSettings(scope: scope)),
              ),
              if (!apple || !pushSupported)
                SettingsRow(
                  "Notifications",
                  leading: const Icon(Symbols.notifications_rounded),
                  onTap: () =>
                      c.openPage<void>(NotificationSettings(scope: scope)),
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
      ..add(EnumProperty<Network>("network", network))
      ..add(StringProperty("scope", scope));
  }
}
