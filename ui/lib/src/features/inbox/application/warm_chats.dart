import "dart:async";

import "package:collection/collection.dart" show IterableExtension;
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:hooks_riverpod/hooks_riverpod.dart"
    show AsyncData, AsyncValue, ProviderListenableSelect, ProviderSubscription;
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../conversation/application/timeline.dart";
import "../../networks/registry.dart";
import "../../people/application/people.dart";
import "../../session/domain/session.dart";

part "warm_chats.g.dart";

/// How many rooms are kept loaded for the newest chats. Each costs a live
/// timeline and its cache write, so only the chats likely to be opened.
const warmRooms = 12;

/// The inbox has the start of the app to itself for this long.
const warmAfter = Duration(seconds: 1);

/// How many pressed chats' rooms are kept beyond those.
const _pressed = 4;

/// Keeps the newest chats' timelines loaded while the inbox is up, so that
/// opening one paints its messages at once (#525).
@riverpod
class WarmChats extends _$WarmChats {
  final _held = <String, ProviderSubscription<AsyncValue<IList<Event>>>>{};

  /// Rooms pressed lately, the latest last.
  final _recent = <String>[];

  /// Rooms with nothing on this device that a page has been asked for.
  final _paged = <String>{};

  List<String> _newest = const [];

  @override
  void build(LoomSession session) {
    Timer? start;
    ref
      ..listen(
        unifiedRoomsProvider(session).select(
          (rooms) => [
            for (final RoomSummary r
                in rooms.value
                        ?.where(
                          (r) =>
                              !r.invite &&
                              !r.isSpace &&
                              !r.lowPriority &&
                              !r.archived,
                        )
                        .take(warmRooms) ??
                    const Iterable<RoomSummary>.empty())
              r.id,
          ].lock,
        ),
        (_, top) {
          _newest = _chats(top.unlockView);
          // Always after a moment: a chat that has only just appeared is
          // left to whoever is opening it. A list that keeps reordering
          // doesn't put it off.
          start ??= Timer(warmAfter, () {
            start = null;
            _keep();
          });
        },
        fireImmediately: true,
      )
      ..onDispose(() {
        start?.cancel();
        for (final ProviderSubscription<AsyncValue<IList<Event>>> held
            in _held.values) {
          held.close();
        }
        _held.clear();
      });
  }

  /// The rooms of the chats that [top] rooms are of, in their order, so that
  /// a chat on two networks is warm on both.
  List<String> _chats(List<String> top) {
    final IList<Contact> people =
        ref.read(contactsProvider(session)).value ?? const IListConst([]);
    return <String>{
      for (final room in top)
        ...people
                .firstWhereOrNull((p) => p.routes.any((r) => r.roomId == room))
                ?.routes
                .map((r) => r.roomId) ??
            [room],
    }.take(warmRooms).toList();
  }

  /// A finger is on a chat: its rooms start loading before the tap is done.
  void press(Contact person) {
    for (final Endpoint r in person.routes) {
      _recent
        ..remove(r.roomId)
        ..add(r.roomId);
    }
    while (_recent.length > _pressed) {
      _recent.removeAt(0);
    }
    _keep();
  }

  void _keep() {
    if (!ref.mounted) return;
    final Set<String> wanted = {..._newest, ..._recent};
    _held.removeWhere((room, held) {
      if (wanted.contains(room)) return false;
      held.close();
      return true;
    });
    for (final room in wanted) {
      _held[room] ??= ref.listen(
        timelineProvider(session, room),
        (_, timeline) {
          if (timeline case AsyncData(:final value)
              when value.isEmpty && _paged.add(room)) {
            unawaited(_page(room));
          }
        },
        // The chat says so when it is opened.
        onError: (_, _) {},
      );
    }
  }

  /// One page for a chat with nothing to show yet.
  Future<void> _page(String room) async {
    try {
      await ref
          .read(networkRegistryProvider(session))
          .chatIn(room, null)
          .older(room);
    } on Object {
      // Offline: opening the chat asks again.
    }
  }
}
