import "dart:async";

import "package:collection/collection.dart" show IterableExtension;
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:hooks_riverpod/hooks_riverpod.dart"
    show AsyncData, AsyncValue, ProviderListenableSelect, ProviderSubscription;
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../../shared/clock.dart";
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

/// The rooms start one at a time, this far apart: on the web the core shares
/// the page's thread, and a tap must not wait behind all of them.
const warmStep = Duration(milliseconds: 100);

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

  /// The next of [_newest] waiting its turn.
  Timer? _next;

  /// The app is out of sight: nothing is kept loaded, so nothing is worked out
  /// for every message that arrives meanwhile.
  bool _away = false;

  @override
  void build(LoomSession session) {
    Timer? start;
    List<String> latest = const [];
    // Unsubscribe from the room list too: there is no need to build a
    // contact directory or schedule a fresh warm-up on every hidden sync.
    _away = !ref.watch(screenVisibleProvider);
    if (_away) return;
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
          latest = top.unlockView;
          // After a moment: a chat that has only just appeared is
          // left to whoever is opening it. A list that keeps reordering
          // doesn't put it off.
          start ??= Timer(warmAfter, () {
            start = null;
            _newest = _chats(latest);
            _keep();
          });
        },
        fireImmediately: true,
      )
      ..onDispose(() {
        start?.cancel();
        _next?.cancel();
        _close((_) => true);
      });
  }

  /// The rooms of the chats that [top] rooms are of, in their order, so that
  /// a chat on two networks is warm on both.
  List<String> _chats(List<String> top) {
    final IList<Contact> people =
        ref.read(contactsProvider(session)).value ?? const IListConst([]);
    // A burst of replies can reorder the entire top twelve. Look up their
    // owners in one pass even when each is near the end of a large directory.
    final Set<String> missing = top.toSet();
    final owners = <String, Contact>{};
    for (final person in people) {
      if (missing.isEmpty) break;
      for (final Endpoint route in person.routes) {
        if (missing.remove(route.roomId)) owners[route.roomId] = person;
      }
    }
    return <String>{
      for (final room in top)
        ...owners[room]?.routes.map((r) => r.roomId) ?? [room],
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
    if (!ref.mounted || _away) return;
    // These alone: the rest wait their turn.
    _drop();
    _recent.forEach(_hold);
  }

  void _keep() {
    if (!ref.mounted || _away) return;
    _drop();
    _next?.cancel();
    _warm();
  }

  void _warm() {
    final String? room = _newest.firstWhereOrNull((r) => !_held.containsKey(r));
    if (room == null) return;
    _hold(room);
    _next = Timer(warmStep, _warm);
  }

  void _drop() =>
      _close((room) => !_newest.contains(room) && !_recent.contains(room));

  void _close(bool Function(String room) which) =>
      _held.removeWhere((room, held) {
        if (!which(room)) return false;
        held.close();
        return true;
      });

  void _hold(String room) {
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
