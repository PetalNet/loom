import "dart:async";

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DiagnosticsProperty, StringProperty;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../components/loom_dialog.dart";
import "../../../components/rounded_menu_item.dart";
import "../../people/application/ignored.dart";
import "../../people/application/room_admin.dart";
import "../../people/presentation/people_sheet.dart";
import "../../people/presentation/room_moderation.dart";
import "../../session/domain/session.dart";
import "../application/members.dart";

/// Who reacted to a message, in the shared people sheet: a tab per emoji when
/// there are several, opening on [initialKey]. Reacting and removing happen
/// on the reaction itself (a tap toggles yours), never here (#401).
Future<void> showReactionPeople(
  BuildContext context, {
  required Map<String, List<String>> reactions,
  required String Function(String key) labelOf,
  String? initialKey,
  LoomSession? session,
  String? room,
  Map<String, KnownPerson> known = const {},
  OpenPerson? onOpen,
}) => showPeopleSheet(
  context,
  title: "Reactions",
  groups: [
    for (final MapEntry(:key, :value) in reactions.entries)
      (
        key: key,
        label: labelOf(key),
        people: [for (final id in value) (userId: id, note: null)],
      ),
  ],
  initialGroup: initialKey,
  session: session,
  room: room,
  known: known,
  onOpen: onOpen,
);

/// Who has seen a message, in the same sheet. [readAt] is the second line
/// under a reader, such as "Read 14:02".
Future<void> showSeenBy(
  BuildContext context, {
  required List<String> readers,
  String? Function(String userId)? readAt,
  LoomSession? session,
  String? room,
  Map<String, KnownPerson> known = const {},
  OpenPerson? onOpen,
}) => showPeopleSheet(
  context,
  title: "Seen by",
  groups: [
    (
      key: "seen",
      label: "",
      people: [for (final id in readers) (userId: id, note: readAt?.call(id))],
    ),
  ],
  session: session,
  room: room,
  known: known,
  onOpen: onOpen,
);

/// Everyone in [room], in the same sheet. In a Matrix room each person has a
/// menu to ignore them, or to stop (#252), and, where the room's power
/// levels give this account the power, to change their role, remove them or
/// ban them (#245). A bridged person is not on Matrix's ignore list and is
/// moderated on their own network, so a bridged room's rows have no menu.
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
  const new({required this.session, required this.room, required this.matrix});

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

  /// What was just done to someone, and what could not be.
  final _done = <String, String>{};
  ({String user, String note})? _refused;

  Future<void> _moderate(
    RoomPerson person,
    String name,
    Moderation action,
  ) async {
    final RoomModerator? moderator = widget.session.moderator;
    final String user = person.userId;
    if (moderator == null || _busy.contains(user)) return;
    setState(() => _refused = null);
    String? done;
    try {
      done = await moderate(
        context,
        moderator: moderator,
        room: widget.room,
        person: person,
        name: name,
        action: action,
      );
      if (done == null) return;
    } on Object {
      if (mounted) {
        setState(
          () => _refused = (user: user, note: moderationFailure(action)),
        );
      }
      return;
    }
    if (!mounted) return;
    setState(() => _done[user] = done!);
    ref.invalidate(moderatedPeopleProvider((widget.session, widget.room)));
  }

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
    final ColorScheme cs = Theme.of(context).colorScheme;
    final String self = widget.session.userId();
    final List<Typer> people =
        ref
            .watch(shownMembersProvider((widget.session, widget.room)))
            ?.where((m) => m.userId != self)
            .toList() ??
        const <Typer>[];
    final IList<String>? ignored = widget.matrix
        ? ref.watch(ignoredUsersProvider(widget.session)).value
        : null;
    final ({bool on, String user})? failed = _failed;
    final ({String note, String user})? refused = _refused;
    // Roles and powers come from the room's state, by Matrix ID, and
    // whether the room is Matrix's own from the core: not from the network
    // the inbox lists it under, which a member's profile can sway. The
    // core answers nobody for a bridge's room.
    final Map<String, RoomPerson> roles = {
      for (final p
          in ref
                  .watch(moderatedPeopleProvider((widget.session, widget.room)))
                  .value ??
              const IListConst(<RoomPerson>[]))
        p.userId: p,
    };
    String? note(String id) {
      if (refused?.user == id) return refused!.note;
      if (failed?.user == id) {
        return failed!.on
            ? "Could not ignore. Check your connection."
            : "Still ignored. Check your connection.";
      }
      if (_done[id] case final done?) return done;
      final List<String> said = [
        ?roleLabel(roles[id]?.role ?? ""),
        if (ignored?.contains(id) ?? false) "Ignored",
      ];
      return said.isEmpty ? null : said.join(" · ");
    }

    return PeopleSheet(
      leading: Icon(Symbols.group_rounded, color: cs.primary),
      title: "People",
      groups: [
        (
          key: "people",
          label: "",
          people: [
            for (final m in people) (userId: m.userId, note: note(m.userId)),
          ],
        ),
      ],
      session: widget.session,
      room: widget.room,
      failed: {?failed?.user, ?refused?.user},
      // Ignoring only once the account's list is known: the row says which
      // way the change goes. Someone just acted on keeps no stale choices.
      trailing: (c, id, name) {
        final RoomPerson? person = _done.containsKey(id) ? null : roles[id];
        final List<ModerationItem> actions = person == null
            ? const <ModerationItem>[]
            : moderationItems(person);
        if (ignored == null && actions.isEmpty) return null;
        return PopupMenuButton<Object>(
          tooltip: "More for $name",
          icon: const Icon(Symbols.more_vert_rounded),
          onSelected: (picked) => unawaited(switch (picked) {
            final bool on => _setIgnored(id, name, on: on),
            final Moderation action => _moderate(person!, name, action),
            _ => Future<void>.value(),
          }),
          itemBuilder: (_) {
            final bool isIgnored = ignored?.contains(id) ?? false;
            final int count = actions.length + (ignored == null ? 0 : 1);
            return [
              for (final (i, item) in actions.indexed)
                RoundedMenuItem<Object>.icon(
                  item.icon,
                  item.label,
                  value: item.action,
                  danger: item.danger,
                  first: i == 0,
                  last: i == count - 1,
                ),
              if (ignored != null)
                RoundedMenuItem<Object>.icon(
                  isIgnored ? Symbols.undo_rounded : Symbols.block_rounded,
                  isIgnored ? "Stop ignoring" : "Ignore on Matrix",
                  value: !isIgnored,
                  danger: !isIgnored,
                  first: count == 1,
                  last: true,
                ),
            ];
          },
        );
      },
    );
  }
}
