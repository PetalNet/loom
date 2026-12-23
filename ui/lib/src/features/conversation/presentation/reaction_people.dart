import "dart:async";

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        IntProperty,
        IterableProperty,
        ObjectFlagProperty,
        StringProperty;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/loom_dialog.dart";
import "../../../components/photo.dart";
import "../../people/application/address_book.dart";
import "../../people/application/ignored.dart";
import "../../people/domain/app_profile.dart";
import "../../session/domain/session.dart";
import "../application/members.dart";
import "../domain/sender_label.dart";

/// Show who reacted on a message, with emoji tabs when a message has multiple
/// reactions, real circular member avatars, clean display names (never raw
/// bridge IDs unless needed to disambiguate duplicate names), and an optional
/// inline toggle for your own reaction.
Future<void> showReactionPeople(
  BuildContext context, {
  required String emoji,
  required List<String> senders,
  required String self,
  Map<String, String> names = const {},
  ({LoomSession session, String room})? source,
  Map<String, List<String>>? allReactions,
  String? initialKey,
  Set<String> myKeys = const {},
  String Function(String key)? labelOf,
  Future<void> Function(String key)? onToggle,
}) async {
  final reactions = (allReactions != null && allReactions.isNotEmpty)
      ? allReactions
      : {initialKey ?? emoji: senders};
  final startKey = initialKey != null && reactions.containsKey(initialKey)
      ? initialKey
      : reactions.keys.first;
  await showLoomDialog<void>(
    context: context,
    builder: (c) => _ReactionsDialog(
      reactions: reactions,
      initialKey: startKey,
      self: self,
      names: names,
      source: source,
      myKeys: myKeys,
      labelOf: labelOf ?? (k) => k == startKey ? emoji : k,
      onToggle: onToggle,
    ),
  );
}

class _ReactionsDialog extends ConsumerStatefulWidget {
  const new({
    required this.reactions,
    required this.initialKey,
    required this.self,
    required this.names,
    required this.source,
    required this.myKeys,
    required this.labelOf,
    required this.onToggle,
  });

  final Map<String, List<String>> reactions;
  final String initialKey;
  final String self;
  final Map<String, String> names;
  final ({LoomSession session, String room})? source;
  final Set<String> myKeys;
  final String Function(String key) labelOf;
  final Future<void> Function(String key)? onToggle;

  @override
  ConsumerState<_ReactionsDialog> createState() => _ReactionsDialogState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(
        DiagnosticsProperty<Map<String, List<String>>>("reactions", reactions),
      )
      ..add(StringProperty("initialKey", initialKey))
      ..add(StringProperty("self", self))
      ..add(DiagnosticsProperty<Map<String, String>>("names", names))
      ..add(
        DiagnosticsProperty<({LoomSession session, String room})?>(
          "source",
          source,
        ),
      )
      ..add(IterableProperty<String>("myKeys", myKeys))
      ..add(
        ObjectFlagProperty<String Function(String)>.has("labelOf", labelOf),
      )
      ..add(
        ObjectFlagProperty<Future<void> Function(String)?>.has(
          "onToggle",
          onToggle,
        ),
      );
  }
}

class _ReactionsDialogState extends ConsumerState<_ReactionsDialog> {
  /// `null` means the "All" tab when multiple emojis exist.
  late String? _tab = widget.initialKey;

  List<({String key, String userId})> _entries() {
    if (_tab == null) {
      return [
        for (final MapEntry(:key, :value) in widget.reactions.entries)
          for (final id in value.where((s) => s.trim().isNotEmpty).toSet())
            (key: key, userId: id),
      ];
    }
    final list = widget.reactions[_tab] ?? const <String>[];
    return [
      for (final id in list.where((s) => s.trim().isNotEmpty).toSet())
        (key: _tab!, userId: id),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final members = widget.source == null
        ? null
        : ref.watch(
            shownMembersProvider((
              widget.source!.session,
              widget.source!.room,
            )),
          );
    final profiles = widget.source == null
        ? Profiles.none
        : ref.watch(profilesProvider(widget.source!.session));
    final memberMap = {
      if (members != null)
        for (final m in members) m.userId: m,
    };
    final labels = {
      ...widget.names,
      for (final m in memberMap.values)
        if (m.name.trim().isNotEmpty) m.userId: m.name.trim(),
    };

    final entries = _entries();
    final totalAll = widget.reactions.values.fold<int>(
      0,
      (sum, list) =>
          sum + list.where((s) => s.trim().isNotEmpty).toSet().length,
    );
    final multiEmoji = widget.reactions.length > 1;
    final activeKey = _tab;
    final activeEmoji = activeKey == null ? null : widget.labelOf(activeKey);
    final mineOnTab =
        activeKey != null &&
        (widget.myKeys.contains(activeKey) ||
            (widget.reactions[activeKey]?.contains(widget.self) ?? false));

    // Count display names across visible rows so we only show a raw ID
    // subtitle when two distinct people actually share the same display name.
    String displayName(String id) {
      if (id == widget.self) return "You";
      final raw = labels[id] ?? profiles[id]?.name;
      if (raw != null && raw.trim().isNotEmpty) return raw.trim();
      final formatted = formatSenderId(id);
      return formatted.isEmpty ? id : formatted;
    }

    final nameCounts = <String, int>{};
    for (final e in entries) {
      final n = displayName(e.userId);
      nameCounts[n] = (nameCounts[n] ?? 0) + 1;
    }

    final title = switch (entries.length) {
      0 => "No names available",
      1 => "1 reaction",
      final n => "$n reactions",
    };

    return _PeopleSheet(
      leading: activeEmoji == null
          ? Icon(Symbols.mood_rounded, color: cs.primary)
          : Text(
              activeEmoji,
              style: const TextStyle(
                fontFamily: emojiFamily,
                fontSize: 26,
              ),
            ),
      title: title,
      action: widget.onToggle != null && activeKey != null
          ? FilledButton.tonal(
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              onPressed: () {
                final key = activeKey;
                Navigator.pop(context);
                unawaited(widget.onToggle!(key));
              },
              child: Text(mineOnTab ? "Remove" : "React"),
            )
          : null,
      tabs: multiEmoji
          ? SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Row(
                spacing: 6,
                children: [
                  _TabChip(
                    label: "All $totalAll",
                    selected: _tab == null,
                    onTap: () => setState(() => _tab = null),
                  ),
                  for (final MapEntry(:key, :value) in widget.reactions.entries)
                    _TabChip(
                      emoji: widget.labelOf(key),
                      label:
                          "${value.where((s) => s.trim().isNotEmpty).toSet().length}",
                      selected: _tab == key,
                      onTap: () => setState(() => _tab = key),
                    ),
                ],
              ),
            )
          : null,
      count: entries.length,
      itemBuilder: (c, i) {
        final entry = entries[i];
        final id = entry.userId;
        final name = displayName(id);
        final avatar = memberMap[id]?.avatar ?? profiles[id]?.avatar;
        final showDuplicateId =
            id != widget.self && (nameCounts[name] ?? 0) > 1 && name != id;
        return ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 24),
          leading: _ReactorAvatar(
            session: widget.source?.session,
            id: id,
            name: name,
            avatar: avatar,
          ),
          title: Text(name),
          subtitle: showDuplicateId ? Text(id) : null,
          trailing: _tab == null
              ? Text(
                  widget.labelOf(entry.key),
                  style: const TextStyle(
                    fontFamily: emojiFamily,
                    fontSize: 20,
                  ),
                )
              : null,
        );
      },
    );
  }
}

/// The people sheet: a title row with Close, optional tabs, then a row per
/// person. Reactions and a room's members both use it.
class _PeopleSheet extends StatelessWidget {
  const new({
    required this.leading,
    required this.title,
    required this.count,
    required this.itemBuilder,
    this.action,
    this.tabs,
  });

  final Widget leading;
  final String title;
  final Widget? action;
  final Widget? tabs;
  final int count;
  final NullableIndexedWidgetBuilder itemBuilder;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 460),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LoomDialogHeader(leading: leading, title: title, action: action),
          ?tabs,
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              padding: const EdgeInsets.only(bottom: 16),
              itemCount: count,
              itemBuilder: itemBuilder,
            ),
          ),
        ],
      ),
    ),
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("title", title))
      ..add(IntProperty("count", count))
      ..add(
        ObjectFlagProperty<NullableIndexedWidgetBuilder>.has(
          "itemBuilder",
          itemBuilder,
        ),
      );
  }
}

/// Shows everyone in [room]. In a Matrix room each person has a menu to
/// ignore them, or to stop (#252); a bridged person is not on Matrix's
/// ignore list, so a bridged room's rows have no menu.
Future<void> showRoomPeople(
  BuildContext context, {
  required LoomSession session,
  required String room,
  required bool matrix,
}) => showLoomDialog<void>(
  context: context,
  builder: (c) => _RoomPeople(session: session, room: room, matrix: matrix),
);

class _RoomPeople extends ConsumerStatefulWidget {
  const new({
    required this.session,
    required this.room,
    required this.matrix,
  });

  final LoomSession session;
  final String room;
  final bool matrix;

  @override
  ConsumerState<_RoomPeople> createState() => _RoomPeopleState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(StringProperty("room", room))
      ..add(DiagnosticsProperty<bool>("matrix", matrix));
  }
}

class _RoomPeopleState extends ConsumerState<_RoomPeople> {
  /// Who a change is being sent for, and the last change that failed.
  final _busy = <String>{};
  ({String user, bool on})? _failed;

  Future<void> _setIgnored(String user, String name, {required bool on}) async {
    if (_busy.contains(user)) return;
    if (on && !await context.confirmIgnore(name)) return;
    if (!mounted) return;
    setState(() {
      _busy.add(user);
      _failed = null;
    });
    try {
      await widget.session.setIgnored(userId: user, on: on);
    } on Object {
      if (mounted) setState(() => _failed = (user: user, on: on));
    } finally {
      if (mounted) setState(() => _busy.remove(user));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final self = widget.session.userId();
    final people =
        ref
            .watch(shownMembersProvider((widget.session, widget.room)))
            ?.where((m) => m.userId != self)
            .toList() ??
        const <Typer>[];
    final ignored = widget.matrix
        ? ref.watch(ignoredUsersProvider(widget.session)).value
        : null;
    String nameOf(Typer m) {
      if (m.name.trim().isNotEmpty) return m.name.trim();
      final formatted = formatSenderId(m.userId);
      return formatted.isEmpty ? m.userId : formatted;
    }

    final nameCounts = <String, int>{};
    for (final m in people) {
      nameCounts.update(nameOf(m), (n) => n + 1, ifAbsent: () => 1);
    }
    return _PeopleSheet(
      leading: Icon(Symbols.group_rounded, color: cs.primary),
      title: switch (people.length) {
        0 => "People",
        1 => "1 person",
        final n => "$n people",
      },
      count: people.length,
      itemBuilder: (c, i) {
        final m = people[i];
        final id = m.userId;
        final name = nameOf(m);
        final isIgnored = ignored?.contains(id) ?? false;
        final failed = _failed?.user == id ? _failed : null;
        return ListTile(
          key: ValueKey(id),
          // The menu button brings its own space at the end.
          contentPadding: const EdgeInsetsDirectional.only(start: 24, end: 12),
          leading: _ReactorAvatar(
            session: widget.session,
            id: id,
            name: name,
            avatar: m.avatar,
          ),
          title: Text(name),
          subtitle: failed != null
              ? Text(
                  failed.on
                      ? "Could not ignore. Check your connection."
                      : "Still ignored. Check your connection.",
                  style: TextStyle(color: cs.error),
                )
              : isIgnored
              ? const Text("Ignored")
              : (nameCounts[name] ?? 0) > 1 && name != id
              ? Text(id)
              : null,
          // Only once the account's list is known: the row says which way
          // the change goes.
          trailing: ignored == null
              ? null
              : PopupMenuButton<bool>(
                  tooltip: "More for $name",
                  icon: const Icon(Symbols.more_vert_rounded),
                  onSelected: (on) => unawaited(_setIgnored(id, name, on: on)),
                  itemBuilder: (c) => [
                    if (isIgnored)
                      const PopupMenuItem(
                        value: false,
                        child: Row(
                          spacing: 12,
                          children: [
                            Icon(Symbols.undo_rounded, size: 19),
                            Flexible(child: Text("Stop ignoring")),
                          ],
                        ),
                      )
                    else
                      PopupMenuItem(
                        value: true,
                        child: Row(
                          spacing: 12,
                          children: [
                            Icon(
                              Symbols.block_rounded,
                              size: 19,
                              color: cs.error,
                            ),
                            Flexible(
                              child: Text(
                                "Ignore on Matrix",
                                style: TextStyle(color: cs.error),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
        );
      },
    );
  }
}

class _TabChip extends StatelessWidget {
  const new({
    required this.label,
    required this.selected,
    required this.onTap,
    this.emoji,
  });

  final String? emoji;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext c) {
    final cs = Theme.of(c).colorScheme;
    return Material(
      color: selected ? cs.secondaryContainer : cs.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 5,
            children: [
              if (emoji != null)
                Text(
                  emoji!,
                  style: const TextStyle(fontFamily: emojiFamily, fontSize: 15),
                ),
              Text(
                label,
                style: type(
                  13,
                  selected ? FontWeight.w600 : FontWeight.w500,
                  selected ? cs.onSecondaryContainer : cs.onSurfaceVariant,
                ).merge(figures),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("emoji", emoji))
      ..add(StringProperty("label", label))
      ..add(DiagnosticsProperty<bool>("selected", selected))
      ..add(ObjectFlagProperty<VoidCallback>.has("onTap", onTap));
  }
}

class _ReactorAvatar extends StatelessWidget {
  const new({
    required this.session,
    required this.id,
    required this.name,
    required this.avatar,
  });

  final LoomSession? session;
  final String id;
  final String name;
  final String? avatar;

  @override
  Widget build(BuildContext c) {
    final clean = name.replaceFirst("@", "").trim();
    final letter = clean.characters.firstOrNull?.toUpperCase() ?? "?";
    final fallback = Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(color: nameHue(id), shape: BoxShape.circle),
      alignment: Alignment.center,
      child: Text(
        letter,
        style: const TextStyle(
          fontFamily: textFamily,
          fontSize: 15,
          fontWeight: FontWeight.w700,
          color: Color(0xff111318),
        ),
      ),
    );
    if (session == null || avatar == null || avatar!.isEmpty) return fallback;
    return SizedBox.square(
      dimension: 36,
      child: ClipOval(
        child: MatrixPhoto(
          session: session!,
          source: avatar,
          size: 36,
          fallback: fallback,
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession?>("session", session))
      ..add(StringProperty("id", id))
      ..add(StringProperty("name", name))
      ..add(StringProperty("avatar", avatar));
  }
}
