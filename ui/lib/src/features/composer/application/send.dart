import "dart:async";

import "package:hooks_riverpod/experimental/mutation.dart";

import "../../session/domain/session.dart";

/// Sends, keyed by (session, room): each route shows its own pending or
/// failed state, and only an explicit submit calls the core.
final sendMessage = Mutation<void>();

/// Edits, keyed by (session, room, item).
final editMessage = Mutation<void>();

/// Returns false while the same route already has a send in flight, or when
/// the core rejects it; the mutation state carries the error for the UI.
Future<bool> submitText(
  MutationTarget target,
  LoomSession session,
  String roomId,
  String body,
) async {
  final Mutation<void> mutation = sendMessage((session, roomId));
  if (target.container.read(mutation) is MutationPending) return false;
  try {
    await mutation.run(
      target,
      (_) => session.sendText(roomId: roomId, body: body),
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
  String body,
) async {
  try {
    await editMessage((session, e.roomId, e.id)).run(
      target,
      (_) => session.edit(roomId: e.roomId, itemId: e.id, body: body),
    );
    return true;
  } on Object {
    return false;
  }
}
