import "dart:async";

import "package:collection/collection.dart" show IterableExtension;
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:hooks_riverpod/experimental/persist.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../../shared/provider_utils.dart";
import "../../../shared/storage.dart";
import "../../networks/chat_adapter.dart";
import "../../networks/registry.dart";
import "../../people/application/address_book.dart";
import "../../people/application/people.dart";
import "../../people/domain/app_profile.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";
import "../data/event_cache.dart";
import "../domain/room_events.dart";
import "../domain/sms_reactions.dart";

part "timeline.g.dart";

/// Closing a chat keeps its streams this long, so reopening it is instant,
/// then cancels them: the core now stops its listener on cancel, and keeping
/// every opened chat alive until logout left a live subscription per room.
const _chatGrace = Duration(seconds: 30);

/// Who is typing in one room (never this account). Disposing it when the
/// chat closes cancels the core's stream, which drops the SDK handler.
@Riverpod(retry: noRetry)
Stream<List<Typer>> typing(Ref ref, LoomSession session, String roomId) {
  ref.retainSessionFor(session, _chatGrace);
  return ref
      .watch(networkRegistryProvider(session))
      .forRoom(roomId)
      .typing(ref, roomId);
}

/// One room's timeline; the newest 60 events are cached for offline opening.
@Riverpod(retry: noRetry)
class Timeline extends _$Timeline {
  @override
  Stream<IList<Event>> build(LoomSession session, String roomId) {
    ref.retainSessionFor(session, _chatGrace);
    // An invite nobody has answered has no timeline to read: nothing of the
    // room is fetched or cached until it is accepted (#242). The screen
    // shows the invite meanwhile, so this stays loading.
    if (ref.watch(
      roomMapProvider(session)
          .select((all) => all.value?[roomId]?.invite ?? false),
    )) {
      return const Stream.empty();
    }
    final String me = session.userId();
    final NetworkAdapter adapter = ref
        .watch(networkRegistryProvider(session))
        .forRoom(roomId);
    // The same choice the live timeline is built with (#241).
    final bool roomChanges = ref.watch(
      controlProvider(
        session,
      ).select((p) => p.value(roomChangesKey, false, scope: roomScope(roomId))),
    );
    if (ref.watch(cacheStorageProvider) case final storage?
        when !adapter.deviceOnly) {
      persist(
        storage,
        key: "timeline.$me.$roomId",
        options: offlineCache,
        encode: timelineToCache,
        decode: (raw) => timelineFromCache(raw, roomChanges: roomChanges),
      );
    }
    // A chat that failed to load is read again once its network is back.
    var built = false;
    ref.onDispose(
      adapter.chat.listenConnection(ref, (link) {
        // The current status is reported before build returns.
        if (built && link == .connected && state.hasError) ref.invalidateSelf();
      }),
    );
    built = true;
    return adapter.timeline(ref, roomId);
  }
}

/// One thread's messages (#236): its root, then the replies. Not cached here:
/// the core keeps them for offline.
@Riverpod(retry: noRetry)
class ThreadTimeline extends _$ThreadTimeline {
  @override
  Stream<IList<Event>> build(LoomSession session, ThreadRef thread) {
    ref.retainSessionFor(session, _chatGrace);
    final ThreadAdapter? chat = ref
        .watch(networkRegistryProvider(session))
        .forRoom(thread.room)
        .chat
        .inThread(thread.root);
    if (chat == null) throw StateError("This network has no threads");
    var built = false;
    ref.onDispose(
      chat.listenConnection(ref, (link) {
        // The current status is reported before build returns.
        if (built && link == Link.connected && state.hasError) {
          ref.invalidateSelf();
        }
      }),
    );
    built = true;
    return chat.timeline(thread.room);
  }
}

/// The person's messages for their photos and videos (#407): the chat's, and
/// those of the threads loaded from it, which the chat leaves out (#236).
@riverpod
AsyncValue<IList<Event>> sharedTimeline(
  Ref ref,
  LoomSession session,
  String personId,
) {
  final AsyncValue<IList<Event>> chat = ref.watch(
    mergedConversationProvider(session, personId),
  );
  return chat.derive((events) {
    final Set<String> here = {for (final e in events) ?e.eventId};
    final List<Event> more = [
      for (final e in events)
        if ((e.thread, e.eventId) case (_?, final String root))
          if ((room: e.roomId, root: root) case final thread
              when ref.watch(threadTimelineProvider(session, thread).exists))
            ...?ref
                .watch(
                  mergedConversationProvider(session, personId, thread: thread),
                )
                .value
                ?.where((r) => !here.contains(r.eventId)),
    ];
    if (more.isEmpty) return events;
    return [
      ...events,
      ...more,
    ].sorted((a, b) => a.time.compareTo(b.time)).toIList();
  });
}

/// Everything in the person's rooms, or in one [thread] of theirs.
@riverpod
AsyncValue<IList<Event>> mergedConversation(
  Ref ref,
  LoomSession session,
  String personId, {
  ThreadRef? thread,
}) {
  if (thread != null) {
    final Profiles profiles = ref.watch(profilesProvider(session));
    return ref
        .watch(threadTimelineProvider(session, thread))
        .derive((events) => events.map(profiles.event).toIList());
  }
  final AsyncValue<IList<Endpoint>> routes = ref.watch(
    contactsProvider(session).select(
      (people) => people.derive(
        (list) =>
            (list.where((p) => p.id == personId).firstOrNull?.routes ??
                    const <Endpoint>[])
                .lock,
      ),
    ),
  );
  if (!routes.hasValue) return routes.derive((_) => const IListConst([]));
  final IList<Endpoint> endpoints = routes.requireValue;
  if (endpoints.isEmpty) return const AsyncData(IListConst([]));
  final List<AsyncValue<IList<Event>>> parts = [
    for (final route in endpoints)
      ref.watch(timelineProvider(session, route.roomId)),
  ];
  final Profiles profiles = ref.watch(profilesProvider(session));
  final Iterable<AsyncValue<IList<Event>>> loaded = parts.where(
    (p) => p.hasValue,
  );
  // One still loading may yet show the chat: a failed one doesn't end it.
  if (loaded.isEmpty && parts.isNotEmpty) {
    return parts.firstWhere((p) => !p.hasError, orElse: () => parts.first);
  }
  return AsyncData(
    // byTime returns a fresh list or an already unmodifiable view.
    // Contacts replace room profiles here, after the timeline's cache, so
    // every view of a message agrees and the cache keeps what rooms say.
    [
      for (final e in byTime([
        for (final (index, part) in parts.indexed)
          if (part.hasValue)
            hydrateSmsReactions(
              endpoints[index].network,
              part.requireValue.unlockView,
            ),
      ]))
        profiles.event(e),
    ].lockUnsafe,
  );
}
