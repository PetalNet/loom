import "dart:async";

import "package:clock/clock.dart";
import "package:collection/collection.dart" show IterableExtension;
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:hooks_riverpod/hooks_riverpod.dart"
    show AsyncValue, ProviderListenableSelect, ProviderSubscription;
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../networks/registry.dart";
import "../../people/application/people.dart";
import "../../session/domain/session.dart";
import "../domain/history_window.dart";
import "derived.dart";
import "timeline.dart";

part "history.g.dart";

/// How long a page may take before the other networks go on without it.
const pageTimeout = Duration(seconds: 6);

/// The same while the chat has nothing to show yet and waits for all of them.
const openTimeout = Duration(seconds: 3);

/// How long after a failed page scrolling asks that room again.
const _retryAfter = Duration(seconds: 15);

/// Rooms this close to the newest one are asked together as a chat opens
/// with nothing loaded; a quieter one waits until history reaches it.
const _recent = Duration(days: 7);

/// Rows one request for older history tries to bring up, and the most rounds
/// of pages it asks for on the way.
const _enough = 20;
const _rounds = 10;

/// Where the paging of a merged chat stands.
typedef Reach = ({
  ISet<String> atStart,

  /// Rooms whose last page did not come, and whether they may still answer.
  IMap<String, bool> missing,

  /// Events of a room older than this wait until the reader is back at the
  /// newest message: a late page would otherwise land in what is being read.
  IMap<String, DateTime> cut,

  /// The chat opened with nothing to show and waits for its recent rooms.
  bool opening,

  /// A jump went further back than every room has loaded.
  DateTime? forced,
});

/// A room of a merged chat whose messages are not here: `waiting` while they
/// may still come, and `empty` with none of them to show.
typedef Unloaded = ({bool waiting, bool empty});

/// How long after a room failed to load it is read again; doubled each time,
/// up to [_readAgainMost].
const _readAgain = Duration(seconds: 5);
const _readAgainMost = Duration(minutes: 1);

/// The rooms a merged chat goes on without: those whose messages failed to
/// load, or are slow to. The chat shows the others, so it has to say so; an
/// on-device bridge's room, with no connection to come back, is read again.
@riverpod
class RoomLoads extends _$RoomLoads {
  final _slow = <String, Timer>{};
  final _again = <String, Timer>{};
  final _tries = <String, int>{};
  final _missing = <String, Unloaded>{};
  bool _built = false;

  @override
  IMap<String, Unloaded> build(LoomSession session, String personId) {
    _built = false;
    ref.onDispose(() {
      for (final Timer timer in [..._slow.values, ..._again.values]) {
        timer.cancel();
      }
      _slow.clear();
      _again.clear();
      _missing.clear();
    });
    final IList<String> rooms = ref.watch(
      contactsProvider(session).select(
        (people) => [
          for (final r
              in people.value
                      ?.firstWhereOrNull((p) => p.id == personId)
                      ?.routes ??
                  const <Endpoint>[])
            r.roomId,
        ].lock,
      ),
    );
    // A chat of one room says for itself what is wrong with it.
    if (rooms.length > 1) {
      for (final room in rooms) {
        // An invite has no timeline until it is answered.
        if (ref.read(roomMapProvider(session)).value?[room]?.invite ?? false) {
          continue;
        }
        ref.listen(
          timelineProvider(session, room),
          (_, timeline) => _see(room, timeline),
          fireImmediately: true,
          onError: (_, _) {},
        );
      }
    }
    _built = true;
    return _missing.lock;
  }

  void _see(String room, AsyncValue<IList<Event>> timeline) {
    final bool empty = timeline.value?.isEmpty ?? true;
    if (timeline.hasError) {
      _slow.remove(room)?.cancel();
      _put(room, (waiting: false, empty: empty));
      if (!timeline.isLoading) {
        final int tries = _tries[room] ?? 0;
        final Duration wait = _readAgain * (1 << tries.clamp(0, 4));
        _again[room] ??= Timer(
          wait > _readAgainMost ? _readAgainMost : wait,
          () {
            _again.remove(room);
            _tries[room] = tries + 1;
            ref.invalidate(timelineProvider(session, room));
          },
        );
      }
    } else if (timeline.isLoading || timeline.isFromCache) {
      // One that failed is still failed while it is read again.
      if (!_missing.containsKey(room)) {
        _slow[room] ??= Timer(pageTimeout, () {
          _put(room, (waiting: true, empty: empty));
        });
      }
    } else {
      _slow.remove(room)?.cancel();
      _again.remove(room)?.cancel();
      _tries.remove(room);
      _put(room, null);
    }
  }

  void _put(String room, Unloaded? now) {
    if (now == null) {
      if (_missing.remove(room) == null) return;
    } else {
      if (_missing[room] == now) return;
      _missing[room] = now;
    }
    if (_built) state = _missing.lock;
  }

  /// Reads the failed rooms again now, as the reader says to.
  void retry() {
    for (final MapEntry(key: room, value: unloaded) in _missing.entries) {
      if (unloaded.waiting) continue;
      _again.remove(room)?.cancel();
      _tries.remove(room);
      ref.invalidate(timelineProvider(session, room));
    }
  }
}

/// Loads a merged chat's history, one room at a time where only one is
/// behind (#518).
@riverpod
class HistoryReach extends _$HistoryReach {
  /// What has been shown so far, by the rooms shown.
  final _shown = <ISet<String>?, DateTime>{};

  /// The reader is up in history.
  bool _reading = false;

  final _asked = <String>{};

  /// Rooms that lost what they had and are asked whether or not they hold
  /// anything back.
  final _emptied = <String>{};
  final _failedAt = <String, DateTime>{};

  /// The waits under way, which end with the chat.
  final _waits = <Timer>{};

  @override
  Reach build(LoomSession session, String personId) {
    ref
      ..onDispose(() {
        for (final Timer wait in _waits) {
          wait.cancel();
        }
      })
      // A room that comes back with nothing shown of it yet lands among what
      // already shows: under someone reading, it waits.
      ..listen(roomLoadsProvider(session, personId), (before, now) {
        for (final MapEntry(key: room, value: was)
            in before?.entries ?? const <MapEntry<String, Unloaded>>[]) {
          if (_reading && was.empty && !now.containsKey(room)) {
            _set(cut: state.cut.add(room, clock.now()));
          }
        }
      });
    return const (
      atStart: ISetConst({}),
      missing: IMapConst({}),
      cut: IMapConst({}),
      opening: false,
      forced: null,
    );
  }

  /// [wait] with a [limit]. Unlike [Future.timeout], its timer goes with the
  /// chat.
  Future<T> _within<T>(Future<T> wait, Duration limit) {
    final done = Completer<T>();
    final timer = Timer(limit, () {
      if (!done.isCompleted) {
        done.completeError(TimeoutException(null, limit));
      }
    });
    _waits.add(timer);
    void end(void Function() complete) {
      timer.cancel();
      _waits.remove(timer);
      if (!done.isCompleted) complete();
    }

    unawaited(
      wait.then(
        (value) => end(() => done.complete(value)),
        onError: (Object e, StackTrace st) =>
            end(() => done.completeError(e, st)),
      ),
    );
    return done.future;
  }

  void _set({
    ISet<String>? atStart,
    IMap<String, bool>? missing,
    IMap<String, DateTime>? cut,
    bool? opening,
    DateTime? Function()? forced,
  }) => state = (
    atStart: atStart ?? state.atStart,
    missing: missing ?? state.missing,
    cut: cut ?? state.cut,
    opening: opening ?? state.opening,
    forced: forced == null ? state.forced : forced(),
  );

  /// Whether [e] came too late to be put into what is being read.
  bool waits(Event e) =>
      _reading && (state.cut[e.roomId]?.isAfter(e.time) ?? false);

  /// The person's rooms, as the open chat has them: it asks for pages before
  /// the contacts are read here.
  var _routes = const <String>[];

  // A command, not a property: nothing reads it back.
  // ignore: use_setters_to_change_properties
  void follow(List<String> routes) => _routes = routes;

  /// The shown rooms of the person, in their order.
  List<String> rooms(ISet<String>? only) => [
    for (final room in _routes)
      if (only?.contains(room) ?? true) room,
  ];

  /// The edge for [only] rooms whose pages are at [reaches], as it moves on
  /// from what was shown; kept when there is something loaded to show.
  DateTime edge(
    ISet<String>? only,
    Iterable<RoomReach> reaches, {
    DateTime? newest,
  }) {
    DateTime at = historyEdge(
      reaches,
      shown: _shown[only],
      newest: newest,
      reading: _reading,
    );
    if (state.forced case final forced? when forced.isBefore(at)) at = forced;
    if (newest != null) _shown[only] = at;
    return at;
  }

  /// Everything loaded of [room], shown or not.
  List<Event> _events(String room) => [
    for (final e
        in ref.read(mergedConversationProvider(session, personId)).value ??
            const IListConst<Event>([]))
      if (e.roomId == room) e,
  ];

  RoomReach _reach(String room) => (
    room: room,
    oldest: oldestSent(_events(room)),
    latest: switch (ref.read(roomMapProvider(session)).value?[room]?.lastTs) {
      final BigInt ts => DateTime.fromMillisecondsSinceEpoch(ts.toInt()),
      null => null,
    },
    atStart: state.atStart.contains(room),
    failed: _holdsNobody(
      room,
      ref.read(roomLoadsProvider(session, personId))[room],
      state,
    ),
  );

  /// The edge as it stands. The list that is shown can't be asked: it
  /// depends on this.
  DateTime _edge(ISet<String>? only) {
    DateTime? newest;
    for (final String room in rooms(only)) {
      if (_events(room).lastOrNull?.time case final at?
          when newest == null || at.isAfter(newest)) {
        newest = at;
      }
    }
    return edge(only, [for (final r in rooms(only)) _reach(r)], newest: newest);
  }

  /// How many loaded events the edge lets through.
  int _count(ISet<String>? only) {
    final DateTime edge = _edge(only);
    return rooms(only).fold(
      0,
      (n, room) =>
          n + _events(room).where((e) => !e.time.isBefore(edge)).length,
    );
  }

  bool allAtStart(ISet<String>? only) =>
      rooms(only).every(state.atStart.contains);

  /// Whether asking for older history would ask any room.
  bool canPage(ISet<String>? only) => rooms(only)
      .any((r) => !state.atStart.contains(r) && !_asked.contains(r) && _due(r));

  bool _due(String room) => switch (_failedAt[room]) {
    final DateTime at => clock.now().difference(at) >= _retryAfter,
    null => true,
  };

  /// The rooms' timelines, listened to for as long as the chat is open: what
  /// is asked of them must be there, and read once.
  final _timelines = <String, ProviderSubscription<AsyncValue<IList<Event>>>>{};

  /// The chat's messages, kept listened to: its rooms' timelines are made by
  /// this, once the chat is known.
  ProviderSubscription<AsyncValue<IList<Event>>>? _conversation;

  /// Waits for the chat to be read at all, which is when its rooms' timelines
  /// are there to be asked about.
  Future<void> _known() async {
    final known = Completer<void>();
    void look(AsyncValue<IList<Event>> chat) {
      if ((chat.hasValue || chat.hasError) && !known.isCompleted) {
        known.complete();
      }
    }

    _conversation?.close();
    _conversation = ref.listen(
      mergedConversationProvider(session, personId),
      (_, chat) => look(chat),
      onError: (_, _) {},
    );
    look(_conversation!.read());
    if (known.isCompleted) return;
    try {
      await _within(known.future, openTimeout);
    } on TimeoutException {
      // No room has answered: each is waited for below.
    }
  }

  /// Rooms that showed nothing in the time given them: not waited for again.
  final _silent = <String>{};

  /// Waits for what each room has on this device: a room not read yet must
  /// not be taken for an empty one.
  Future<void> _read(ISet<String>? only) async {
    await _known();
    if (!ref.mounted) return;
    await Future.wait([
      for (final String room in rooms(only))
        () async {
          final ProviderSubscription<AsyncValue<IList<Event>>> timeline =
              _timelines[room] ??= ref.listen(
                timelineProvider(session, room),
                (_, _) {},
                // Its page says what is wrong with it.
                onError: (_, _) {},
              );
          final AsyncValue<IList<Event>> now = timeline.read();
          if (now.hasValue || now.hasError || _silent.contains(room)) return;
          try {
            await _within(
              ref.read(timelineProvider(session, room).future),
              openTimeout,
            );
          } on TimeoutException {
            _silent.add(room);
          } on Object {
            // Likewise.
          }
        }(),
    ]);
  }

  /// Loads until more history shows, asking only the rooms that hold it back.
  Future<void> older(ISet<String>? only) async {
    await _read(only);
    if (!ref.mounted) return;
    final int before = _count(only);
    // Only with nothing on this device at all: with anything, that shows now.
    final bool opening = rooms(only).every(
      (r) => ref.read(timelineProvider(session, r)).value?.isEmpty ?? true,
    );
    if (opening) _set(opening: true);
    // Those that failed a while ago get another try, holding nobody up.
    for (final String room in rooms(only)) {
      if (state.missing.containsKey(room) && _due(room)) {
        unawaited(_page(room, pageTimeout, only: only));
      }
    }
    // How often each was asked, and how far back it was to begin with.
    final asked = <String, int>{};
    final Map<String, DateTime?> from = {
      for (final r in rooms(only)) r: oldestSent(_events(r)),
    };
    try {
      for (var round = 0; round < _rounds && ref.mounted; round++) {
        final DateTime edge = _edge(only);
        final List<RoomReach> reaches = [
          for (final r in rooms(only)) _reach(r),
        ];
        DateTime? newest;
        for (final r in reaches) {
          if (r.latest case final at?
              when newest == null || at.isAfter(newest)) {
            newest = at;
          }
        }
        final List<String> holders = [
          for (final r in reaches)
            if (!r.failed &&
                !_asked.contains(r.room) &&
                (_emptied.remove(r.room) ||
                    holdsEdge(
                      r,
                      edge == allHistory
                          ? newest?.subtract(_recent) ?? edge
                          : edge,
                    )))
              r.room,
        ];
        if (holders.isEmpty) break;
        for (final r in holders) {
          asked[r] = (asked[r] ?? 0) + 1;
        }
        final Duration limit = state.opening ? openTimeout : pageTimeout;
        await Future.wait([
          for (final r in holders) _page(r, limit, only: only),
        ]);
        if (!ref.mounted || _count(only) - before >= _enough) break;
      }
      // Pages that keep coming with nothing in them would hide the other
      // rooms' history for good.
      for (final MapEntry(key: room, value: times) in asked.entries) {
        if (ref.mounted &&
            times == _rounds &&
            !state.atStart.contains(room) &&
            oldestSent(_events(room)) == from[room]) {
          _fail(room, waiting: false);
        }
      }
    } finally {
      if (ref.mounted && state.opening) _set(opening: false);
    }
  }

  /// Asks for the rooms with nothing loaded that are recent or [unread], as
  /// the chat opens on what is cached.
  Future<void> fill(ISet<String>? only, Set<String> unread) async {
    await _read(only);
    if (!ref.mounted) return;
    final DateTime edge = _edge(only);
    await Future.wait([
      for (final String room in rooms(only))
        if (_reach(room) case final r
            when r.oldest == null &&
                !r.atStart &&
                !r.failed &&
                !_asked.contains(room) &&
                (unread.contains(room) ||
                    r.latest != null && !r.latest!.isBefore(edge)))
          _page(room, pageTimeout, only: only),
    ]);
  }

  /// One page of [room]. It never throws, and takes at most [limit]: a page
  /// that comes later still counts.
  Future<void> _page(
    String room,
    Duration limit, {
    ISet<String>? only,
    bool asked = false,
  }) async {
    if (!_asked.add(room)) return;
    final DateTime? was = oldestSent(_events(room));
    // A recent room with nothing loaded lands among what already shows:
    // under someone reading, it waits, unless they [asked] for it.
    if (_reach(room)
        case (oldest: null, :final latest?, room: _, atStart: _, failed: _)
        when !asked && latest.isAfter(_shown[only] ?? latest)) {
      _set(cut: state.cut.add(room, clock.now()));
    }
    final Future<bool> call = ref
        .read(networkRegistryProvider(session))
        .chatIn(room, null)
        .older(room);
    unawaited(
      call.then(
        (start) {
          _asked.remove(room);
          _failedAt.remove(room);
          if (!ref.mounted) return;
          _set(
            atStart: start ? state.atStart.add(room) : null,
            missing: state.missing.remove(room),
            cut: _reading ? null : state.cut.remove(room),
          );
        },
        onError: (Object _) {
          _asked.remove(room);
          if (ref.mounted) _fail(room, waiting: false);
        },
      ),
    );
    try {
      if (await _within(call, limit)) return;
      // The page reaches the timeline a moment after the request returns.
      for (var i = 0; i < 5; i++) {
        if (!ref.mounted || oldestSent(_events(room)) != was) return;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    } on TimeoutException {
      if (ref.mounted) _fail(room, waiting: true);
    } on Object {
      // Said above.
    }
  }

  void _fail(String room, {required bool waiting}) {
    _failedAt[room] = clock.now();
    _set(
      missing: state.missing.add(room, waiting),
      cut: state.cut.containsKey(room)
          ? null
          : state.cut.add(room, oldestSent(_events(room)) ?? clock.now()),
    );
  }

  /// Asks a room that failed again, as the reader says to.
  Future<void> retry(ISet<String>? only) async {
    _failedAt.clear();
    final List<String> failed = state.missing.keys.toList();
    _set(cut: const IMapConst({}));
    await Future.wait([
      for (final r in failed) _page(r, pageTimeout, only: only, asked: true),
    ]);
  }

  /// One page of one room, for a message looked for there. False when
  /// nothing more can be asked of it.
  Future<bool> page(String room) async {
    if (state.atStart.contains(room)) return false;
    await _page(room, pageTimeout);
    return ref.mounted && !state.missing.containsKey(room);
  }

  /// Loads the other rooms back to [time], so that a jump there leaves no
  /// hole. A room that can't get there in a few pages is shown past anyway,
  /// and true says so.
  Future<bool> reveal(ISet<String>? only, DateTime time) async {
    for (var round = 0; round < _rounds; round++) {
      if (!ref.mounted || !_edge(only).isAfter(time)) return false;
      final List<String> behind = [
        for (final String room in rooms(only))
          if (_reach(room) case final r
              when !r.failed && holdsEdge(r, time.add(_tick)))
            room,
      ];
      if (behind.isEmpty) break;
      await Future.wait([
        for (final r in behind) _page(r, pageTimeout, only: only),
      ]);
    }
    if (!ref.mounted || !_edge(only).isAfter(time)) return false;
    _set(forced: () => time);
    return true;
  }

  static const _tick = Duration(milliseconds: 1);

  /// The reader left the newest message, or came back to it.
  void read({required bool up}) {
    if (up == _reading) return;
    _reading = up;
    if (up) return;
    final IMap<String, DateTime> cut = state.cut.where(
      (room, _) => state.missing.containsKey(room),
    );
    if (cut.length != state.cut.length || state.forced != null) {
      _set(cut: cut, forced: () => null);
    }
  }

  /// What was loaded has been let go of (an ignore list change, #252).
  void reset() {
    _shown.clear();
    _emptied.addAll(_routes);
    _set(atStart: const ISetConst({}), forced: () => null);
  }
}

/// Whether [room] is one the others' history does not wait for: its page or
/// its messages did not come. A slow room with something cached still counts.
bool _holdsNobody(String room, Unloaded? load, Reach reach) =>
    reach.missing.containsKey(room) ||
    load != null && (!load.waiting || load.empty);

/// A message still waiting to go, which has no place in history yet.
bool _unsent(Event e) =>
    e.eventId == null &&
    (e.delivery == Delivery.queued || e.delivery == Delivery.failed);

/// The time of the oldest event of [events] the server has.
DateTime? oldestSent(List<Event> events) {
  for (final e in events) {
    if (!_unsent(e)) return e.time;
  }
  return null;
}

/// What a chat of [rooms] shows of [timelineListProvider]: everything, but in
/// a merged chat only back to where every network's messages are loaded.
@riverpod
IList<Event> historyList(
  Ref ref,
  LoomSession session,
  String personId, {
  ISet<String>? rooms,
  ThreadRef? thread,
}) {
  final IList<Event> all = ref.watch(
    timelineListProvider(session, personId, rooms: rooms, thread: thread),
  );
  if (thread != null) return all;
  final List<String> ids = [
    for (final r
        in ref
                .watch(contactsProvider(session))
                .value
                ?.where((p) => p.id == personId)
                .firstOrNull
                ?.routes ??
            const <Endpoint>[])
      if (rooms?.contains(r.roomId) ?? true) r.roomId,
  ];
  if (ids.length < 2) return all;
  final Reach reach = ref.watch(historyReachProvider(session, personId));
  final HistoryReach notifier = ref.read(
    historyReachProvider(session, personId).notifier,
  );
  // Of everything loaded: a row that draws nothing still says how far back
  // its room is loaded.
  final IMap<String, DateTime> oldest = ref.watch(
    mergedConversationProvider(session, personId).select((merged) {
      final Map<String, DateTime> at = {};
      for (final Event e in merged.value ?? const IListConst<Event>([])) {
        if (!_unsent(e)) at.putIfAbsent(e.roomId, () => e.time);
      }
      return at.lock;
    }),
  );
  final IMap<String, Unloaded> loads = ref.watch(
    roomLoadsProvider(session, personId),
  );
  final List<RoomReach> reaches = [
    for (final String id in ids)
      (
        room: id,
        oldest: oldest[id],
        latest: switch (ref.watch(
          roomMapProvider(session).select((all) => all.value?[id]?.lastTs),
        )) {
          final BigInt ts => DateTime.fromMillisecondsSinceEpoch(ts.toInt()),
          null => null,
        },
        atStart: reach.atStart.contains(id),
        failed: _holdsNobody(id, loads[id], reach),
      ),
  ];
  final DateTime edge = notifier.edge(
    rooms,
    reaches,
    newest: all.lastOrNull?.time,
  );
  // Nothing is up yet: all the networks show at once, or after a while
  // those that have answered.
  if (reach.opening &&
      reaches.any((r) => r.oldest == null && !r.failed && holdsEdge(r, edge))) {
    return const IListConst([]);
  }
  bool shown(Event e) {
    if (_unsent(e)) return true;
    if (notifier.waits(e)) return false;
    return !e.time.isBefore(edge);
  }

  return all.every(shown) ? all : all.where(shown).toIList();
}
