import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../ghost/ghost_store.dart";
import "../../ghost/ghost_ui.dart" show contactGhosted;
import "../../networks/registry.dart";
import "../../people/application/address_book.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../../settings/application/preferences.dart";
import "inbox_view.dart";
import "room_actions.dart";
import "room_flags.dart";
import "room_reads.dart";

part "inbox_actions.g.dart";

/// What the chat menu, a swipe and the selection bar can do to a chat.
enum ChatAction {
  pin,
  mute,
  read,
  archive,
  ghost,
  low,
  combine,

  /// Choose which of a person's networks share a timeline (#504).
  networks,
  split,

  /// Send a chat to Channels, or bring one back to Chats (#426).
  moveChannel,

  /// Send a chat to Agents, or bring one back to Chats.
  moveAgent,

  /// Mark a contact as an agent, or unmark one (#439).
  agent,
}

/// Runs the inbox's chat actions. Its state is the contact whose last action
/// failed: their row says so in place of its preview until the next action
/// (no snackbars, Eli).
@Riverpod(dependencies: [InboxPicks])
class InboxActions extends _$InboxActions {
  @override
  String? build() => null;

  LoomSession get _session => ref.read(currentSessionProvider);
  AddressBook get _book => ref.read(addressBookProvider(_session));
  GhostController get _ghost => ref.read(ghostProvider(_session));

  /// Runs [action], and marks [id] when it fails.
  Future<bool> _guard(String id, Future<void> Function() action) async {
    try {
      await action();
      return true;
    } on Object {
      if (ref.mounted) state = id;
      return false;
    }
  }

  /// Puts the pin [id] where [target] is.
  Future<void> move(String id, String target) async {
    final int index = _book.pinIds.indexOf(target);
    if (index < 0 || id == target) return;
    await _guard(id, () => _book.move(id, index));
  }

  /// Sends every one of these chats to Channels.
  Future<void> moveToChannels(Iterable<InboxEntry> entries) => _guard(
    entries.first.id,
    () => _book.setChannels({for (final e in entries) e.person.id}),
  );

  /// Swipe, the chat menu and the chat header all flip this one flag: the
  /// contact's (or group's), shown in place on the row. No snackbar.
  Future<void> _toggleGhost(Contact person, {required bool felt}) async {
    final List<String> rooms = [for (final e in person.routes) e.roomId];
    final GhostController ghost = _ghost;
    if (!felt) ref.read(preferencesProvider.notifier).tick();
    if (!contactGhosted(ghost, person)) {
      return await ghost.setChat(person.id, ghostForever, rooms: rooms);
    }
    // Off means off on every linked route, including a room flag kept
    // from before the contact was linked.
    for (final String id in [person.id, ...rooms]) {
      if (ghost.isChatActive(id)) await ghost.setChat(id, null);
    }
  }

  /// [on] sets the action's state outright, as a selection does for all
  /// its chats at once; without it the action flips this chat's own. A swipe
  /// has already been [felt], so nothing ticks again.
  Future<bool> apply(
    InboxEntry e,
    ChatAction action, {
    bool? on,
    bool felt = false,
  }) {
    state = null;
    return _guard(e.id, () => _apply(e, action, on, felt: felt));
  }

  Future<void> _apply(
    InboxEntry e,
    ChatAction action,
    bool? on, {
    required bool felt,
  }) async {
    final InboxEntry(row: r, :person) = e;
    final AddressBook book = _book;
    final LoomSession session = _session;
    final RoomReads reads = ref.read(roomReadsProvider(session).notifier);
    switch (action) {
      case ChatAction.pin:
        return await book.pin(
          person.id,
          on ?? !book.pinIds.contains(person.id),
        );
      case ChatAction.moveChannel:
        return await book.setChannel(
          person.id,
          on: person.kind != Kind.channels,
        );
      case ChatAction.moveAgent:
        return await book.moveAgent(person, agents: person.kind != Kind.agents);
      case ChatAction.agent:
        return await book.setAgent(person.id, on: !person.agent);
      case ChatAction.split:
        return await book.split(r.contact);
      case ChatAction.ghost:
        return await _toggleGhost(person, felt: felt);
      // Combining picks the other contact on a page of its own.
      case ChatAction.combine || ChatAction.networks:
        return;
      case ChatAction.mute ||
          ChatAction.low ||
          ChatAction.archive ||
          ChatAction.read:
    }
    final NetworkRegistry registry = ref.read(networkRegistryProvider(session));
    final Map<String, RoomSummary> rooms =
        ref.read(roomMapProvider(session)).value ?? const {};
    final RoomFlagChanges flags = ref.read(roomFlagsProvider(session).notifier);
    // Unarchiving an agent's chat gives it another 72 quiet hours.
    if (action == ChatAction.archive &&
        !(on ?? r.folder != Folder.archive) &&
        person.kind == Kind.agents) {
      await book.keepAgent([for (final e in r.contact.routes) e.roomId]);
    }
    final bool toRead = on ?? r.unread > 0;
    final bool markUnread = action == ChatAction.read && !toRead;
    if (markUnread) reads.forget(r.latest.roomId);
    Future<void> read(String id) async {
      if (!ref.mounted) return;
      // Ghosted routes stay unread; the row's own mark says why.
      if (_ghost.isRoomProtected(id)) return;
      // Marked unread a moment ago, which the room list may not say yet. The
      // receipt goes once that has been answered, so that it has the last
      // word.
      if (flags.takeBackUnread(id) case final Future<void> answered) {
        await answered;
        if (!ref.mounted) return;
      } else if (rooms[id]?.unread == BigInt.zero &&
          rooms[id]?.markedUnread == false) {
        return;
      }
      await reads.mark(id);
    }

    final bool ok = await applyRoomAction(r, (id) {
      final NetworkAdapter adapter = registry.forRoom(id);
      // Shown at once, and taken back if it is refused.
      Future<void> change(
        RoomFlag flag,
        Future<void> Function(bool want) send, {
        required bool want,
      }) => flags.change(id, flag, want: want, send: () => send(want));
      return switch (action) {
        ChatAction.mute => change(
          RoomFlag.muted,
          (want) => adapter.setMuted(id, want),
          want: on ?? !r.muted,
        ),
        ChatAction.low => change(
          RoomFlag.low,
          (want) => adapter.setLowPriority(id, want),
          want: on ?? r.folder != Folder.low,
        ),
        ChatAction.archive => change(
          RoomFlag.archived,
          (want) => adapter.setArchived(id, want),
          want: on ?? r.folder != Folder.archive,
        ),
        _ =>
          toRead
              ? read(id)
              : change(
                  RoomFlag.marked,
                  (_) => adapter.markUnread(id),
                  want: true,
                ),
      };
    }, markUnread: markUnread);
    if (!ok) throw StateError("Not every network took it");
    if (action == ChatAction.archive &&
        (on ?? r.folder != Folder.archive) &&
        book.pinIds.contains(person.id)) {
      final Set<String> archived = {for (final e in r.contact.routes) e.roomId};
      if (person.routes.every(
        (e) => archived.contains(e.roomId) || rooms[e.roomId]?.archived == true,
      )) {
        await book.pin(person.id, false);
      }
    }
  }

  /// Marks all of these chats read, on every network they are on. What Ghost
  /// Mode protects stays unread.
  Future<void> markRead(Iterable<InboxEntry> entries) async {
    state = null;
    final Map<String, RoomSummary> rooms =
        ref.read(roomMapProvider(_session)).value ?? const {};
    final GhostController ghost = _ghost;
    final Map<String, String> chats = {
      for (final e in entries)
        for (final Endpoint(:roomId) in e.row.contact.routes)
          if (rooms[roomId] case final room?
              when (room.unread > BigInt.zero || room.markedUnread) &&
                  !ghost.isRoomProtected(roomId))
            roomId: e.id,
    };
    final Set<String> refused = await ref
        .read(roomReadsProvider(_session).notifier)
        .markAll(chats.keys);
    if (ref.mounted && refused.isNotEmpty) state = chats[refused.first];
  }

  /// Applies [action] to the ticked chats, which lets go of them.
  Future<void> applyToAll(
    IList<InboxEntry> entries,
    ChatAction action, {
    required bool on,
  }) async {
    ref.read(inboxPicksProvider.notifier).clear();
    String? bad;
    Future<void> one(InboxEntry e) async {
      final bool ok = await apply(e, action, on: on);
      if (ref.mounted && !ok) bad ??= e.id;
    }

    // What shows before the server answers is asked for all together, so
    // that every row changes at once. The rest goes one chat at a time.
    final bool together = switch (action) {
      ChatAction.mute || ChatAction.low || ChatAction.archive => true,
      ChatAction.read => !on,
      _ => false,
    };
    if (together) {
      await Future.wait([for (final e in entries) one(e)]);
    } else {
      for (final e in entries) {
        await one(e);
        if (!ref.mounted) return;
      }
    }
    if (ref.mounted) state = bad;
  }
}
