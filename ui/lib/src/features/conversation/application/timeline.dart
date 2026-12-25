import "dart:async";
import "dart:collection";

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:hooks_riverpod/experimental/persist.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../../shared/provider_utils.dart";
import "../../../shared/storage.dart";
import "../../networks/registry.dart";
import "../../people/application/address_book.dart";
import "../../people/application/people.dart";
import "../../people/domain/app_profile.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";
import "../data/event_cache.dart";
import "../domain/room_events.dart";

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

@riverpod
AsyncValue<IList<Event>> mergedConversation(
  Ref ref,
  LoomSession session,
  String personId,
) {
  final AsyncValue<IList<Contact>> people = ref.watch(
    contactsProvider(session),
  );
  // Whose messages these are is not known until the chats have loaded.
  if (!people.hasValue) return people.derive((_) => const IListConst([]));
  final Contact? person = people.requireValue
      .where((p) => p.id == personId)
      .firstOrNull;
  if (person == null) return const AsyncData(IListConst([]));
  final List<AsyncValue<IList<Event>>> parts = [
    for (final r in person.routes)
      ref.watch(timelineProvider(session, r.roomId)),
  ];
  final Profiles profiles = ref.watch(profilesProvider(session));
  final Iterable<AsyncValue<IList<Event>>> loaded = parts.where(
    (p) => p.hasValue,
  );
  if (loaded.isEmpty && parts.isNotEmpty) return parts.first;
  return AsyncData(
    // byTime returns a fresh list or an already unmodifiable view.
    // Contacts replace room profiles here, after the timeline's cache, so
    // every view of a message agrees and the cache keeps what rooms say.
    [
      for (final e in byTime([
        for (final p in loaded) p.requireValue.unlockView,
      ]))
        profiles.event(e),
    ].lockUnsafe,
  );
}
