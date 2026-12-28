import "dart:async";

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        FlagProperty,
        IntProperty,
        IterableProperty,
        ObjectFlagProperty,
        StringProperty;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/loom_dialog.dart";
import "../../../components/photo.dart";
import "../../../components/unfold.dart";
import "../../../shared/shown_id.dart";
import "../../conversation/application/members.dart";
import "../../conversation/domain/sender_label.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../application/address_book.dart";
import "../domain/app_profile.dart";
import "account_agent_badge.dart";
import "contact_profile.dart";

/// One person in a [showPeopleSheet] list. `note` is a second line, such as
/// when they read a message.
typedef SheetPerson = ({String userId, String? note});

/// A named set of people. With more than one group the sheet shows a tab for
/// each (the reactions on a message); `label` is that tab's emoji, or its
/// name where the groups are [PeopleSheet.named].
typedef PeopleGroup = ({String key, String label, List<SheetPerson> people});

/// What a caller already knows about a person, used until (or instead of) the
/// room's member list.
typedef KnownPerson = ({String name, String? avatar});

/// A control at the end of a person's row, such as a menu; null for none.
typedef PersonTrailing = Widget? Function(
  BuildContext context,
  String userId,
  String name,
);

/// Called with a tapped person in place of opening their profile.
typedef OpenPerson = void Function(
  BuildContext context,
  String userId,
  String name,
);

/// The one list of people in a chat: who reacted, who has seen a message,
/// who is in the room ([PeopleSheet]). Only the [title] and the rows differ.
///
/// Every row, your own included, is a real person: their name and photo, and
/// a tap opens their profile whether or not they are a saved contact. The
/// sheet changes nothing itself.
Future<void> showPeopleSheet(
  BuildContext context, {
  required String title,
  required List<PeopleGroup> groups,
  String? room,
  String? initialGroup,
  Map<String, KnownPerson> known = const {},
  OpenPerson? onOpen,
}) => showLoomDialog<void>(
  context: context,
  builder: (_) => PeopleSheet(
    title: title,
    groups: groups,
    room: room,
    initialGroup: groups.any((g) => g.key == initialGroup)
        ? initialGroup
        : groups.firstOrNull?.key,
    known: known,
    onOpen: onOpen,
  ),
);

/// The sheet itself, for a caller whose list changes while it is open (a
/// room's people); everything else goes through [showPeopleSheet].
class PeopleSheet extends ConsumerStatefulWidget {
  const new({
    required this.title,
    required this.groups,
    required this.room,
    this.initialGroup,
    this.known = const {},
    this.onOpen,
    this.leading,
    this.trailing,
    this.failed = const {},
    this.named = false,
    this.noteLines = 1,
    super.key,
  });

  final String title;
  final List<PeopleGroup> groups;

  /// Shown before the title in place of a single group's emoji.
  final Widget? leading;

  /// A control at the end of each row, such as a menu.
  final PersonTrailing? trailing;

  /// People whose note reports something that went wrong.
  final Set<String> failed;

  /// Whether each group's label is a word and the groups are different
  /// people: the header counts the first group alone, the other tabs count
  /// their own, and there is no tab of everyone.
  final bool named;

  /// The most lines of a person's note, or null for all of it.
  final int? noteLines;

  /// The room to read member names and photos from, when it has a roster.
  final String? room;
  final String? initialGroup;
  final Map<String, KnownPerson> known;
  final OpenPerson? onOpen;

  @override
  ConsumerState<PeopleSheet> createState() => _PeopleSheetState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("title", title))
      ..add(IterableProperty<PeopleGroup>("groups", groups))
      ..add(StringProperty("room", room))
      ..add(StringProperty("initialGroup", initialGroup))
      ..add(DiagnosticsProperty<Map<String, KnownPerson>>("known", known))
      ..add(ObjectFlagProperty<OpenPerson?>.has("onOpen", onOpen))
      ..add(ObjectFlagProperty<PersonTrailing?>.has("trailing", trailing))
      ..add(IterableProperty<String>("failed", failed))
      ..add(FlagProperty("named", value: named, ifTrue: "named"))
      ..add(IntProperty("noteLines", noteLines));
  }
}

typedef _Row = ({String group, String label, SheetPerson person});

class _PeopleSheetState extends ConsumerState<PeopleSheet> {
  /// Null is the "All" tab, which only exists with several groups.
  late String? _picked = widget.initialGroup;

  /// The tab shown: a group that is gone gives way to the first.
  String? get _tab =>
      (_picked == null && !widget.named) ||
          widget.groups.any((g) => g.key == _picked)
      ? _picked
      : widget.groups.firstOrNull?.key;

  /// The groups the tabs were last drawn for, which stay while they fold.
  var _tabbed = const <PeopleGroup>[];

  /// Each person once per group, in the order given.
  static List<SheetPerson> _unique(PeopleGroup g) {
    final seen = <String>{};
    return [
      for (final p in g.people)
        if (p.userId.trim().isNotEmpty && seen.add(p.userId)) p,
    ];
  }

  List<_Row> _rows() => [
    for (final g in widget.groups)
      if (_tab == null || g.key == _tab)
        for (final p in _unique(g)) (group: g.key, label: g.label, person: p),
  ];

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final LoomSession session = ref.watch(currentSessionProvider);
    final String? room = widget.room;
    final IList<Typer>? members = room == null
        ? null
        : ref.watch(shownMembersProvider((session, room)));
    final Profiles profiles = ref.watch(profilesProvider(session));
    final Map<String, Typer> byId = {
      if (members != null)
        for (final m in members) m.userId: m,
    };

    String nameOf(String id) {
      for (final String? raw in [
        byId[id]?.name,
        profiles[id]?.name,
        widget.known[id]?.name,
      ]) {
        final String name = raw?.trim() ?? "";
        if (name.isNotEmpty) return name;
      }
      final String formatted = formatSenderId(id);
      return formatted.isEmpty ? shownId(id) : formatted;
    }

    String? avatarOf(String id) =>
        byId[id]?.avatar ?? profiles[id]?.avatar ?? widget.known[id]?.avatar;

    final List<_Row> rows = _rows();
    // A raw ID only appears when two different people share a name.
    final sameName = <String, Set<String>>{};
    for (final r in rows) {
      (sameName[nameOf(r.person.userId)] ??= {}).add(r.person.userId);
    }
    final bool tabs = widget.groups.length > 1;
    if (tabs) _tabbed = widget.groups;
    final int all = widget.groups.fold<int>(0, (n, g) => n + _unique(g).length);
    final OpenPerson? open = widget.onOpen;

    void openPerson(String id) {
      final String name = nameOf(id);
      if (open != null) return open(context, id, name);
      unawaited(
        openAccountProfile(
          context,
          userId: id,
          name: name,
          avatar: avatarOf(id),
        ),
      );
    }

    final String single = !tabs && !widget.named
        ? widget.groups.firstOrNull?.label ?? ""
        : "";
    // Whom the header counts, and nothing where a tab for all does.
    final int count = widget.named
        ? widget.groups.isEmpty
              ? 0
              : _unique(widget.groups.first).length
        : tabs
        ? 0
        : rows.length;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 480),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // The shared header: Material's 24 dialog inset, with Close.
            LoomDialogHeader(
              leading:
                  widget.leading ??
                  (single.isEmpty
                      ? null
                      : Text(
                          single,
                          style: const TextStyle(
                            fontFamily: emojiFamily,
                            fontSize: 22,
                            height: 1.1,
                          ),
                        )),
              title: widget.title,
              action: count > 1
                  ? Padding(
                      padding: const EdgeInsetsDirectional.only(end: 4),
                      child: Text(
                        "$count",
                        style: type(
                          15,
                          FontWeight.w500,
                          cs.onSurfaceVariant,
                        ).merge(figures),
                      ),
                    )
                  : null,
            ),
            // A second group can come and go while the sheet is open.
            Unfold(
              open: tabs,
              child: SizedBox(
                width: double.infinity,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                  child: Row(
                    spacing: 8,
                    children: [
                      if (!widget.named)
                        _TabChip(
                          label: "All $all",
                          selected: _tab == null,
                          onTap: () => setState(() => _picked = null),
                        ),
                      for (final (i, g) in _tabbed.indexed)
                        _TabChip(
                          emoji: widget.named ? null : g.label,
                          label: !widget.named
                              ? "${_unique(g).length}"
                              // The header counts the first.
                              : i == 0
                              ? g.label
                              : "${g.label} ${_unique(g).length}",
                          selected: _tab == g.key,
                          onTap: () => setState(() => _picked = g.key),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            Flexible(
              child: rows.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                      child: Text(
                        "No names available",
                        style: type(14, FontWeight.w400, cs.onSurfaceVariant),
                      ),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      padding: const EdgeInsets.only(bottom: 16),
                      itemCount: rows.length,
                      itemBuilder: (c, i) {
                        final _Row row = rows[i];
                        final String id = row.person.userId;
                        final String name = nameOf(id);
                        final bool shared =
                            (sameName[name]?.length ?? 0) > 1 &&
                            name != shownId(id);
                        final String? second =
                            row.person.note ?? (shared ? shownId(id) : null);
                        final Widget? end = widget.trailing?.call(c, id, name);
                        return ListTile(
                          key: ValueKey("${row.group}/$id"),
                          // A control at the end brings its own space.
                          contentPadding: EdgeInsetsDirectional.only(
                            start: 24,
                            end: end == null ? 24 : 12,
                          ),
                          minVerticalPadding: 10,
                          leading: AccountAgentBadged(
                            userId: id,
                            size: _PersonPhoto._size,
                            child: _PersonPhoto(
                              id: id,
                              name: name,
                              avatar: avatarOf(id),
                              own: id == session.userId(),
                            ),
                          ),
                          title: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: second == null
                              ? null
                              : Text(
                                  second,
                                  maxLines: widget.noteLines,
                                  overflow: widget.noteLines == null
                                      ? null
                                      : TextOverflow.ellipsis,
                                  style: widget.failed.contains(id)
                                      ? TextStyle(color: cs.error)
                                      : null,
                                ),
                          trailing:
                              end ??
                              (tabs && !widget.named && _tab == null
                                  ? Text(
                                      row.label,
                                      style: const TextStyle(
                                        fontFamily: emojiFamily,
                                        fontSize: 20,
                                      ),
                                    )
                                  : null),
                          onTap: () => openPerson(id),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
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
    final ColorScheme cs = Theme.of(c).colorScheme;
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? cs.secondaryContainer : cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 6,
              children: [
                if (emoji != null)
                  Text(
                    emoji!,
                    style: const TextStyle(
                      fontFamily: emojiFamily,
                      fontSize: 15,
                    ),
                  ),
                // One weight for both states, so choosing a tab never
                // changes a chip's width.
                Text(
                  label,
                  style: type(
                    13,
                    FontWeight.w600,
                    selected ? cs.onSecondaryContainer : cs.onSurfaceVariant,
                  ).merge(figures),
                ),
              ],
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
      ..add(StringProperty("emoji", emoji))
      ..add(StringProperty("label", label))
      ..add(DiagnosticsProperty<bool>("selected", selected))
      ..add(ObjectFlagProperty<VoidCallback>.has("onTap", onTap));
  }
}

class _PersonPhoto extends StatelessWidget {
  const new({
    required this.id,
    required this.name,
    required this.avatar,
    required this.own,
  });

  final String id;
  final String name;
  final String? avatar;

  /// Your own row: without a room photo it shows your account's.
  final bool own;

  static const _size = 40.0;

  @override
  Widget build(BuildContext c) {
    final String clean = name.replaceFirst("@", "").trim();
    final String letter = clean.characters.firstOrNull?.toUpperCase() ?? "?";
    final fallback = Container(
      width: _size,
      height: _size,
      decoration: BoxDecoration(color: nameHue(id), shape: BoxShape.circle),
      alignment: Alignment.center,
      child: Text(
        letter,
        style: const TextStyle(
          fontFamily: textFamily,
          fontSize: 16,
          fontWeight: FontWeight.w700,
          color: Color(0xff111318),
        ),
      ),
    );
    final String? source = avatar;
    if (source == null || source.isEmpty) {
      return own ? const AccountPhoto(size: _size) : fallback;
    }
    return SizedBox.square(
      dimension: _size,
      child: ClipOval(
        child: MatrixPhoto(source: source, size: _size, fallback: fallback),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("id", id))
      ..add(StringProperty("name", name))
      ..add(StringProperty("avatar", avatar))
      ..add(DiagnosticsProperty<bool>("own", own));
  }
}
