import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:hooks_riverpod/hooks_riverpod.dart"
    show ProviderListenableSelect;
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../session/domain/session.dart";
import "chat.dart";

part "message_selection.g.dart";

/// A message of the open chat: its room and its item there.
typedef MessageKey = (String roomId, String itemId);

MessageKey messageKey(Event e) => (e.roomId, e.id);

/// Whether [e] can be ticked: a message that has been sent and is still there.
/// A notice, or one on its way or failed, has nothing to do to it in bulk.
bool selectable(Event e) =>
    e.delivery != Delivery.system &&
    e.delivery != Delivery.queued &&
    e.delivery != Delivery.failed &&
    e.kind != "redacted" &&
    !e.kind.startsWith("state");

/// The messages ticked in the open chat. Any at all is select mode.
@Riverpod(dependencies: [currentChat])
class MessageSelection extends _$MessageSelection {
  @override
  ISet<MessageKey> build() {
    ref.watch(currentChatProvider.select((c) => (c.person.id, c.thread)));
    return const ISet.empty();
  }

  /// Ticks all of [events], or unticks them where all are ticked: the photos
  /// of a stack go together.
  void toggle(Iterable<Event> events) {
    final List<MessageKey> keys = [for (final e in events) messageKey(e)];
    state = keys.every(state.contains)
        ? state.removeAll(keys)
        : state.addAll(keys);
  }

  void clear() => state = const ISet.empty();
}
