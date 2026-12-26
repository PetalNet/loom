import "dart:async";

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        FlagProperty,
        ObjectFlagProperty,
        StringProperty;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../components/loom_dialog.dart";
import "../../../components/rounded_menu_item.dart";
import "../../../shared/shown_id.dart";
import "../../../shared/untrusted_text.dart";
import "../../people/application/ignored.dart";
import "../../people/application/room_admin.dart";
import "../../people/presentation/people_sheet.dart";
import "../../people/presentation/room_moderation.dart";
import "../../session/application/account.dart";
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
  room: room,
  known: known,
  onOpen: onOpen,
);

/// Everyone in [room], in the same sheet. In a Matrix room each person has a
/// menu to ignore them, or to stop (#252), and, where the room's power
/// levels give this account the power, to change their role, remove them or
/// ban them (#245). Who asks to join is a group of its own, never counted as
/// being here, with a way to let each in or decline them for whoever has the
/// power (#242). A bridged person is not on Matrix's ignore list and is
/// moderated on their own network, so a bridged room's rows have no menu.
Future<void> showRoomPeople(
  BuildContext context, {
  required String room,
  required bool matrix,
}) => showLoomDialog<void>(
  context: context,
  builder: (c) => _RoomPeople(room: room, matrix: matrix),
);

/// One request to join: who asks, and the event they asked with.
typedef _Request = ({String user, String? event});

class _RoomPeople extends ConsumerStatefulWidget {
  const new({required this.room, required this.matrix});

  final String room;
  final bool matrix;

  @override
  ConsumerState<_RoomPeople> createState() => _RoomPeopleState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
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

  /// How each request to join was answered, until the room's own list has
  /// caught up, and the last answer that failed. Both are of the request
  /// itself: whoever asks again can be answered again, even when the list
  /// never showed them gone.
  final _answered = <_Request, String>{};
  ({_Request request, String note})? _unanswered;

  static _Request _requestOf(RoomPerson p) =>
      (user: p.userId, event: p.eventId);

  Future<void> _answer(
    RoomPerson person,
    String name,
    ModerationKind kind,
  ) async {
    final LoomSession session = ref.read(currentSessionProvider);
    final RoomModerator? moderator = session.moderator;
    final String user = person.userId;
    if (moderator == null || _busy.contains(user)) return;
    final Moderation action = (kind: kind, role: null);
    final _Request request = _requestOf(person);
    setState(() => _unanswered = null);
    try {
      final String? done = await moderate(
        context,
        moderator: moderator,
        room: widget.room,
        person: person,
        name: name,
        action: action,
        onSend: () {
          if (mounted) setState(() => _busy.add(user));
        },
      );
      if (done == null) return;
      if (mounted) setState(() => _answered[request] = done);
    } on Object {
      if (mounted) {
        setState(
          () =>
              _unanswered = (request: request, note: moderationFailure(action)),
        );
      }
    } finally {
      if (mounted) setState(() => _busy.remove(user));
    }
    // After a refusal too: they may no longer be asking.
    if (!mounted) return;
    ref.invalidate(moderatedPeopleProvider((session, widget.room)));
  }

  Future<void> _moderate(
    RoomPerson person,
    String name,
    Moderation action,
  ) async {
    final LoomSession session = ref.read(currentSessionProvider);
    final RoomModerator? moderator = session.moderator;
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
    ref.invalidate(moderatedPeopleProvider((session, widget.room)));
  }

  Future<void> _setIgnored(String user, String name, {required bool on}) async {
    final LoomSession session = ref.read(currentSessionProvider);
    if (_busy.contains(user)) return;
    if (on && !await context.confirmIgnore(name)) return;
    if (!mounted) return;
    setState(() {
      _busy.add(user);
      _failed = null;
    });
    try {
      await session.setIgnored(userId: user, on: on);
    } on Object {
      if (mounted) setState(() => _failed = (user: user, on: on));
    } finally {
      if (mounted) setState(() => _busy.remove(user));
    }
  }

  @override
  Widget build(BuildContext context) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final ColorScheme cs = Theme.of(context).colorScheme;
    final String self = session.userId();
    final List<Typer> people =
        ref
            .watch(shownMembersProvider((session, widget.room)))
            ?.where((m) => m.userId != self)
            .toList() ??
        const <Typer>[];
    final IList<String>? ignored = widget.matrix
        ? ref.watch(ignoredUsersProvider(session)).value
        : null;
    final (LoomSession, String) key = (session, widget.room);
    ref
      // Someone let in is one of the people once they have joined.
      ..listen(roomChangesProvider(key), (_, now) {
        if (now is! AsyncData) return;
        ref.invalidate(roomMembersProvider(session, widget.room));
      })
      ..listen(moderatedPeopleProvider(key), (_, now) {
        if (!now.hasValue || now.isLoading) return;
        // What was said of a request goes with it.
        final Set<_Request> asking = {
          for (final p in now.requireValue)
            if (asksToJoin(p)) _requestOf(p),
        };
        setState(() {
          _answered.removeWhere((request, _) => !asking.contains(request));
          if (!asking.contains(_unanswered?.request)) _unanswered = null;
        });
      });
    final ({bool on, String user})? failed = _failed;
    final ({String note, String user})? refused = _refused;
    // Roles and powers come from the room's state, by Matrix ID, and
    // whether the room is Matrix's own from the core: not from the network
    // the inbox lists it under, which a member's profile can sway. The
    // core answers nobody for a bridge's room.
    final Map<String, RoomPerson> roles = {
      for (final p
          in ref.watch(moderatedPeopleProvider(key)).value ??
              const IListConst(<RoomPerson>[]))
        p.userId: p,
    };
    final Map<String, RoomPerson> asking = {
      for (final p in roles.values)
        if (asksToJoin(p)) p.userId: p,
    };
    final ({String note, _Request request})? unanswered = _unanswered;
    // Whoever asks is a stranger, and their name and reason are whatever
    // they typed: the full Matrix ID always comes first, on its own line.
    String request(RoomPerson p) => [
      shownId(p.userId),
      if (unanswered?.request == _requestOf(p))
        unanswered!.note
      else if (_answered[_requestOf(p)] case final answer?)
        answer
      else if (plainName(p.reason ?? "", max: 200) case final why
          when why.isNotEmpty)
        "Reason: $why",
    ].join("\n");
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
          label: "People",
          people: [
            for (final m in people)
              // The two lists are read apart: never in both groups.
              if (!asking.containsKey(m.userId))
                (userId: m.userId, note: note(m.userId)),
          ],
        ),
        if (asking.isNotEmpty)
          (
            key: "requests",
            label: "Requests",
            people: [
              for (final p in asking.values)
                (userId: p.userId, note: request(p)),
            ],
          ),
      ],
      named: true,
      initialGroup: "people",
      noteLines: asking.isEmpty ? 1 : null,
      known: {
        for (final p in asking.values)
          p.userId: (name: p.name, avatar: p.avatar),
      },
      room: widget.room,
      failed: {?failed?.user, ?refused?.user, ?unanswered?.request.user},
      // Ignoring only once the account's list is known: the row says which
      // way the change goes. Someone just acted on keeps no stale choices.
      trailing: (c, id, name) {
        if (asking[id] case final person?) {
          return _answered.containsKey(_requestOf(person)) ||
                  !(person.canAccept || person.canDecline)
              ? null
              : _RequestAnswers(
                  person,
                  busy: _busy.contains(id),
                  onAnswer: (kind) => unawaited(_answer(person, name, kind)),
                );
        }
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

/// The answers this account may give to someone who asks to join: only the
/// ones it has the power for, and nothing without either. While one is sent
/// its progress takes their place, so the row keeps its shape.
class _RequestAnswers extends StatelessWidget {
  const new(this.person, {required this.busy, required this.onAnswer});

  final RoomPerson person;
  final bool busy;
  final ValueChanged<ModerationKind> onAnswer;

  @override
  Widget build(BuildContext context) => Stack(
    alignment: Alignment.center,
    children: [
      Visibility(
        visible: !busy,
        maintainState: true,
        maintainAnimation: true,
        maintainSize: true,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (person.canAccept)
              IconButton(
                tooltip: "Let in",
                visualDensity: VisualDensity.compact,
                icon: const Icon(Symbols.check_rounded),
                onPressed: () => onAnswer(ModerationKind.accept),
              ),
            if (person.canDecline)
              IconButton(
                tooltip: "Decline",
                visualDensity: VisualDensity.compact,
                icon: const Icon(Symbols.close_rounded),
                onPressed: () => onAnswer(ModerationKind.decline),
              ),
          ],
        ),
      ),
      if (busy)
        const SizedBox.square(
          dimension: 20,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
    ],
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<RoomPerson>("person", person))
      ..add(FlagProperty("busy", value: busy, ifTrue: "busy"))
      ..add(
        ObjectFlagProperty<ValueChanged<ModerationKind>>.has(
          "onAnswer",
          onAnswer,
        ),
      );
  }
}
