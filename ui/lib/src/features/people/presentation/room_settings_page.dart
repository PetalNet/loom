import "dart:async";

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, StringProperty;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/confirm_dialog.dart";
import "../../../components/empty_state.dart";
import "../../../components/loom_dialog.dart";
import "../../../components/settings_rows.dart";
import "../../../shared/shown_id.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../application/room_admin.dart";
import "people_sheet.dart";
import "room_moderation.dart";

/// A Matrix room's settings (#245), opened from the group's profile: who
/// can join, who can read its history, its address, and the people banned
/// from it. Only what the room's power levels let this account change is
/// here; a bridged room has no such page. Roles, removing and banning are
/// on each person in the profile's People list.
class RoomSettingsPage extends ConsumerStatefulWidget {
  const new({required this.room, required this.name, super.key});

  final String room;

  /// The room's name, for the confirmations.
  final String name;

  @override
  ConsumerState<RoomSettingsPage> createState() => _RoomSettingsState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("room", room))
      ..add(StringProperty("name", name));
  }
}

enum _Setting { join, history, alias }

class _RoomSettingsState extends ConsumerState<RoomSettingsPage> {
  /// The setting being sent, and the last one that did not go through.
  _Setting? _busy;
  _Setting? _failed;

  /// What this page has set: the room's own state follows a sync later.
  String? _joinRule;
  String? _history;
  ({String? alias})? _alias;

  Future<void> _send(_Setting setting, Future<void> Function() change) async {
    // One change at a time: the rows stay as they are while it is sent.
    if (_busy != null) return;
    setState(() {
      _busy = setting;
      _failed = null;
    });
    try {
      await change();
    } on Object {
      if (mounted) setState(() => _failed = setting);
    } finally {
      if (mounted) setState(() => _busy = null);
      ref.invalidate(
        roomPowersProvider((ref.read(currentSessionProvider), widget.room)),
      );
    }
  }

  /// The room a change is about to be made to: its name is anyone's to
  /// set, its ID is not.
  Widget get _subject => _named(askedName(widget.name), widget.room);

  /// A room or space: the name it gives itself, when it has one, and under
  /// it, on its own line and never cut short, the ID that says which it is.
  Widget _named(String? name, String id) {
    final ColorScheme s = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 2,
      children: [
        if (name != null)
          Text(name, style: type(15, FontWeight.w600, s.onSurface)),
        SelectableText(
          shownId(id),
          style: type(13.5, FontWeight.w400, s.onSurfaceVariant),
        ),
      ],
    );
  }

  /// What a join rule opens, said before it is set.
  String _joinNote(String rule, String history) => switch (rule) {
    "public" when history == "shared" || history == "world_readable" =>
      "Anyone on Matrix can join without an invite, and anyone who has "
          "the room's address or ID can find it. Whoever joins can read "
          "everything already sent here. This applies to everyone, in "
          "every app.",
    "public" =>
      "Anyone on Matrix can join without an invite, and anyone who has "
          "the room's address or ID can find it. Whoever joins reads what "
          "the history setting allows. This applies to everyone, in every "
          "app.",
    "restricted" =>
      "Anyone in the spaces above can join without an invite. Check each "
          "ID: a space's name is anyone's to choose. This applies to "
          "everyone, in every app.",
    "knock" =>
      "Anyone can ask to join; someone in the room lets them in. This "
          "applies to everyone, in every app.",
    _ => "${joinRuleLabel(rule)}. This applies to everyone, in every app.",
  };

  /// What a history setting shows, and to whom, said before it is set.
  String _historyNote(String visibility) => switch (visibility) {
    "world_readable" =>
      "Anyone can read this room without joining or being invited: its "
          "name, who is in it and what is sent here. Messages already "
          "sent may become readable too. Encrypted messages still need "
          "their keys. This applies to everyone, in every app.",
    "shared" =>
      "Everyone who joins can read the whole history, from before they "
          "joined. Messages already sent may become readable to them "
          "too. This applies to everyone, in every app.",
    _ =>
      "${historyLabel(visibility)}. This applies to messages sent from "
          "now on; earlier ones keep the setting they were sent under.",
  };

  Future<void> _pickJoinRule(RoomPowers powers, String current) async {
    final LoomSession session = ref.read(currentSessionProvider);
    final RoomModerator? moderator = session.moderator;
    final String? rule = await _pick(
      context,
      title: "Who can join",
      current: current,
      choices: powers.joinRuleChoices,
      label: joinRuleLabel,
      detail: (rule) => switch (rule) {
        "public" => "No invite needed.",
        "invite" => "Someone in the room invites them.",
        "knock" => "Someone in the room lets them in.",
        "restricted" => "Anyone in a space this room belongs to.",
        _ => null,
      },
    );
    if (rule == null || rule == current || moderator == null || !mounted) {
      return;
    }
    // The spaces "restricted" lets in are shown, each by ID, and exactly
    // those are sent: the core sets the rule for no other.
    final List<RoomSpace> spaces = rule == "restricted"
        ? powers.restrictedSpaces
        : const <RoomSpace>[];
    final ColorScheme s = Theme.of(context).colorScheme;
    final bool ok = await context.confirm(
      title: "Change who can join?",
      action: "Change",
      icon: Symbols.door_front_rounded,
      subject: spaces.isEmpty
          ? _subject
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 10,
              children: [
                _subject,
                Text(
                  spaces.length == 1
                      ? "Members of this space can join:"
                      : "Members of these spaces can join:",
                  style: type(13.5, FontWeight.w500, s.onSurfaceVariant),
                ),
                for (final space in spaces)
                  _named(switch (space.name) {
                    final String name? => askedName(name),
                    null => null,
                  }, space.roomId),
              ],
            ),
      network: Network.matrix,
      note: _joinNote(rule, _history ?? powers.historyVisibility),
    );
    if (!ok || !mounted) return;
    await _send(_Setting.join, () async {
      await moderator.setJoinRule(
        roomId: widget.room,
        rule: rule,
        spaces: [for (final space in spaces) space.roomId],
      );
      _joinRule = rule;
    });
  }

  Future<void> _pickHistory(String current) async {
    final LoomSession session = ref.read(currentSessionProvider);
    final RoomModerator? moderator = session.moderator;
    final String? visibility = await _pick(
      context,
      title: "Who can read history",
      current: current,
      choices: historyChoices,
      label: historyLabel,
      detail: (_) => null,
    );
    if (visibility == null ||
        visibility == current ||
        moderator == null ||
        !mounted) {
      return;
    }
    final bool ok = await context.confirm(
      title: "Change who can read history?",
      action: "Change",
      icon: Symbols.history_rounded,
      subject: _subject,
      network: Network.matrix,
      note: _historyNote(visibility),
    );
    if (!ok || !mounted) return;
    await _send(_Setting.history, () async {
      await moderator.setHistoryVisibility(
        roomId: widget.room,
        visibility: visibility,
      );
      _history = visibility;
    });
  }

  Future<void> _editAlias(String? current) async {
    final LoomSession session = ref.read(currentSessionProvider);
    final RoomModerator? moderator = session.moderator;
    final String server = session.userId().split(":").skip(1).join(":");
    final String? typed = await showLoomDialog<String>(
      context: context,
      builder: (_) => _AddressDialog(current: current, server: server),
    );
    if (typed == null || moderator == null || !mounted) return;
    await _send(_Setting.alias, () async {
      final String? set = await moderator.setRoomAlias(
        roomId: widget.room,
        alias: typed.isEmpty ? null : typed,
      );
      _alias = (alias: set);
    });
  }

  @override
  Widget build(BuildContext context) {
    final AsyncValue<RoomPowers?> powers = ref.watch(
      roomPowersProvider((ref.watch(currentSessionProvider), widget.room)),
    );
    return Scaffold(
      appBar: AppBar(title: const Text("Room settings")),
      body: SafeArea(
        child: switch (powers.value) {
          final RoomPowers value? when hasRoomSettings(value) => _body(value),
          _ when powers.isLoading => const SizedBox.shrink(),
          _ => const EmptyState(
            Symbols.admin_panel_settings_rounded,
            "Nothing to change here",
            "This room's settings are not yours to change, or could not be "
                "read. Check your connection and open this page again.",
          ),
        },
      ),
    );
  }

  Widget _body(RoomPowers powers) {
    const unsent = "Not changed. Check your connection.";
    final String joinRule = _joinRule ?? powers.joinRule;
    final String history = _history ?? powers.historyVisibility;
    final String? alias = _alias == null ? powers.alias : _alias!.alias;
    final access = [
      if (powers.joinRuleChoices.isNotEmpty)
        SettingsRow(
          "Who can join",
          detail: _failed == _Setting.join ? unsent : joinRuleLabel(joinRule),
          leading: const Icon(Symbols.door_front_rounded),
          onTap: () => unawaited(_pickJoinRule(powers, joinRule)),
        ),
      if (powers.canSetHistory)
        SettingsRow(
          "Who can read history",
          detail: _failed == _Setting.history ? unsent : historyLabel(history),
          leading: const Icon(Symbols.history_rounded),
          onTap: () => unawaited(_pickHistory(history)),
        ),
      if (powers.canSetAlias)
        SettingsRow(
          "Address",
          detail: _failed == _Setting.alias
              ? "Not changed. The address may be taken."
              : alias == null
              ? "None"
              : shownId(alias),
          leading: const Icon(Symbols.alternate_email_rounded),
          onTap: () => unawaited(_editAlias(alias)),
        ),
    ];
    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        if (access.isNotEmpty) SettingsGroup("Access", access),
        if (powers.canUnban)
          SettingsGroup("People", [
            SettingsRow(
              "Banned people",
              leading: const Icon(Symbols.gavel_rounded),
              onTap: () => unawaited(
                showLoomDialog<void>(
                  context: context,
                  builder: (_) => _Banned(room: widget.room),
                ),
              ),
            ),
          ]),
        const SettingsNote(
          Symbols.info_rounded,
          "These are the room's own settings on Matrix: they apply to "
          "everyone, in every app. To change someone's role, or to remove "
          "or ban them, open People from the group's menu.",
        ),
      ],
    );
  }
}

/// One of [choices], or null when dismissed.
Future<String?> _pick(
  BuildContext context, {
  required String title,
  required String current,
  required List<String> choices,
  required String Function(String) label,
  required String? Function(String) detail,
}) => showLoomDialog<String>(
  context: context,
  builder: (c) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      LoomDialogHeader(title: title),
      Flexible(
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 16),
          child: RadioGroup<String>(
            groupValue: current,
            onChanged: (v) => Navigator.pop(c, v),
            child: Column(
              children: [
                for (final choice in choices)
                  RadioListTile<String>(
                    value: choice,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                    title: Text(label(choice)),
                    subtitle: switch (detail(choice)) {
                      final String d? => Text(d),
                      null => null,
                    },
                  ),
              ],
            ),
          ),
        ),
      ),
    ],
  ),
);

/// Types the room's address. Pops the name typed, or "" to remove the
/// address; null when dismissed.
class _AddressDialog extends StatefulWidget {
  const new({required this.current, required this.server});
  final String? current;

  /// This account's server, where a new address is registered.
  final String server;

  @override
  State<_AddressDialog> createState() => _AddressDialogState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("current", current))
      ..add(StringProperty("server", server));
  }
}

class _AddressDialogState extends State<_AddressDialog> {
  late final _text = TextEditingController(text: _local(widget.current));

  /// A name the core takes: lowercase letters, digits, `-`, `_` and `.`,
  /// nothing that reads as another address.
  static final _plain = RegExp(r"^[a-z0-9._-]{1,100}$");

  /// The name in [typed], which may spell out this account's server, or
  /// null when it is not an address that can be made here.
  String? _name(String typed) {
    final String bare = typed.startsWith("#") ? typed.substring(1) : typed;
    final suffix = ":${widget.server}";
    final String name = bare.endsWith(suffix)
        ? bare.substring(0, bare.length - suffix.length)
        : bare;
    return _plain.hasMatch(name) ? name : null;
  }

  /// An address as typed: on this account's server, just its name.
  String _local(String? alias) {
    if (alias == null) return "";
    final String bare = alias.startsWith("#") ? alias.substring(1) : alias;
    final suffix = ":${widget.server}";
    return bare.endsWith(suffix)
        ? bare.substring(0, bare.length - suffix.length)
        : bare;
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const LoomDialogHeader(title: "Address"),
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            ListenableBuilder(
              listenable: _text,
              builder: (_, _) {
                final String typed = _text.text.trim();
                return TextField(
                  controller: _text,
                  autofocus: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (v) {
                    if (_name(v.trim()) != null) Navigator.pop(c, v.trim());
                  },
                  decoration: InputDecoration(
                    labelText: "Name",
                    prefixText: "#",
                    helperText: switch (_name(typed)) {
                      _ when typed.isEmpty =>
                        "People find and join the room by this.",
                      final String name? =>
                        "People find the room as #$name:${widget.server}",
                      null =>
                        "Use lowercase letters, numbers, - _ and . only. "
                            "The address is made on ${widget.server}.",
                    },
                    helperMaxLines: 2,
                  ),
                );
              },
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              spacing: 8,
              children: [
                if (widget.current != null)
                  TextButton(
                    onPressed: () => Navigator.pop(c, ""),
                    child: const Text("Remove address"),
                  ),
                ListenableBuilder(
                  listenable: _text,
                  builder: (_, _) {
                    final String typed = _text.text.trim();
                    // Nothing that can be saved, so there is no Save.
                    return Visibility(
                      visible: _name(typed) != null,
                      maintainSize: true,
                      maintainAnimation: true,
                      maintainState: true,
                      child: FilledButton(
                        onPressed: () => Navigator.pop(c, typed),
                        child: const Text("Save"),
                      ),
                    );
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    ],
  );
}

/// The people banned from a room, in the shared people sheet, each with a
/// way to lift the ban.
class _Banned extends ConsumerStatefulWidget {
  const new({required this.room});
  final String room;

  @override
  ConsumerState<_Banned> createState() => _BannedState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(StringProperty("room", room));
  }
}

class _BannedState extends ConsumerState<_Banned> {
  final _busy = <String>{};
  final _lifted = <String>{};
  String? _failed;

  static const Moderation _lift = (kind: ModerationKind.unban, role: null);

  Future<void> _unban(RoomPerson person) async {
    final LoomSession session = ref.read(currentSessionProvider);
    final RoomModerator? moderator = session.moderator;
    final String user = person.userId;
    if (moderator == null || _busy.contains(user)) return;
    setState(() {
      _busy.add(user);
      _failed = null;
    });
    try {
      final String? done = await moderate(
        context,
        moderator: moderator,
        room: widget.room,
        person: person,
        name: person.name,
        action: _lift,
      );
      if (done != null && mounted) setState(() => _lifted.add(user));
    } on Object {
      if (mounted) setState(() => _failed = user);
    } finally {
      if (mounted) setState(() => _busy.remove(user));
      ref.invalidate(moderatedPeopleProvider((session, widget.room)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final ColorScheme cs = Theme.of(context).colorScheme;
    final AsyncValue<IList<RoomPerson>> people = ref.watch(
      moderatedPeopleProvider((session, widget.room)),
    );
    final List<RoomPerson> banned = [
      for (final p in people.value ?? const IListConst(<RoomPerson>[]))
        if (p.membership == "ban" || _lifted.contains(p.userId)) p,
    ];
    final Map<String, RoomPerson> byId = {for (final p in banned) p.userId: p};
    // The full Matrix ID is on every row: a banned person's name is theirs
    // to choose, and may be anyone's.
    String note(RoomPerson p) => _failed == p.userId
        ? moderationFailure(_lift)
        : _lifted.contains(p.userId)
        ? "Ban lifted"
        : p.reason == null
        ? shownId(p.userId)
        : "${shownId(p.userId)} · ${p.reason}";
    if (banned.isEmpty) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LoomDialogHeader(
            leading: Icon(Symbols.gavel_rounded, color: cs.primary),
            title: "Banned people",
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
            child: Text(switch (people) {
              AsyncValue(isLoading: true, hasValue: false) => "Loading…",
              AsyncError() => "Could not load the list. Check your connection.",
              _ => "No one is banned from this room.",
            }, style: type(14, FontWeight.w400, cs.onSurfaceVariant)),
          ),
        ],
      );
    }
    return PeopleSheet(
      leading: Icon(Symbols.gavel_rounded, color: cs.primary),
      title: "Banned people",
      groups: [
        (
          key: "banned",
          label: "",
          people: [for (final p in banned) (userId: p.userId, note: note(p))],
        ),
      ],
      // Banned people are not in the room's roster: their names come from
      // the bans themselves.
      room: null,
      known: {
        for (final p in banned) p.userId: (name: p.name, avatar: p.avatar),
      },
      failed: {?_failed},
      trailing: (c, id, name) {
        final RoomPerson? person = byId[id];
        if (person == null ||
            !person.canUnban ||
            _lifted.contains(id) ||
            _busy.contains(id)) {
          return null;
        }
        return IconButton(
          tooltip: "Lift ban",
          icon: const Icon(Symbols.undo_rounded),
          onPressed: () => unawaited(_unban(person)),
        );
      },
    );
  }
}
