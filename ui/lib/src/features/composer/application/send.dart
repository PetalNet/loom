import "dart:async";

import "package:hooks_riverpod/experimental/mutation.dart";

import "../../session/domain/session.dart";

/// Sends, keyed by [sendKey]: each route shows its own pending or failed
/// state, and only an explicit submit calls the core.
final sendMessage = Mutation<void>();

/// A room's chat, or one [thread] in it.
Object sendKey(LoomSession session, String room, [String? thread]) =>
    thread == null ? (session, room) : (session, room, thread);

/// Edits, keyed by (session, room, item).
final editMessage = Mutation<void>();

/// Returns false while the same route already has a send in flight, or when
/// the core rejects it; the mutation state carries the error for the UI.
///
/// [via] takes the place of the plain send, for a message with conditions of
/// its own, such as a command to a bridge's bot.
Future<bool> submitText(
  MutationTarget target,
  LoomSession session,
  String roomId,
  String body, {
  RoomMessages? to,
  String? thread,
  Future<void> Function()? via,
}) async {
  final Mutation<void> mutation = sendMessage(sendKey(session, roomId, thread));
  if (target.container.read(mutation) is MutationPending) return false;
  try {
    await mutation.run(
      target,
      (_) =>
          via?.call() ?? (to ?? session).sendText(roomId: roomId, body: body),
    );
    return true;
  } on Object {
    return false;
  }
}

Future<bool> submitEdit(
  MutationTarget target,
  LoomSession session,
  Event e,
  String body, {
  required RoomMessages to,
}) async {
  try {
    await editMessage((
      session,
      e.roomId,
      e.id,
    )).run(target, (_) => to.edit(roomId: e.roomId, itemId: e.id, body: body));
    return true;
  } on Object {
    return false;
  }
}
