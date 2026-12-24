import "dart:async";

import "package:collection/collection.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:hooks_riverpod/experimental/persist.dart";
import "package:hooks_riverpod/hooks_riverpod.dart"
    show ProviderListenableSelect;
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../../shared/provider_utils.dart";
import "../../../shared/storage.dart";
import "../../networks/registry.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";
import "../domain/people_book.dart";
import "address_book.dart";
import "people.dart";

part "people.g.dart";

extension PeopleBookOf on Ref {
  PeopleBook peopleBookOf(LoomSession session) {
    final PeopleBook b = watch(peopleSourceProvider);
    if (!watch(offlinePreviewProvider)) {
      final AddressBook book = watch(addressBookProvider(session));
      return PeopleBook(book.cards, book.pinIds.toSet(), {}, canonical: true);
    }
    final PeopleLinks remote =
        watch(manualPeopleProvider(session)).value ?? noLinks;
    // Only this one preference shapes the book. Other writes must not
    // rebuild every person and inbox row.
    final String? saved = watch(
      controlProvider(session)
          .select((c) => c.local("deviceLinks", null) as String?),
    );
    final PeopleLinks device = saved == null ? noLinks : parseLinks(saved);
    var links = remote;
    for (final Set<String> link in device.links) {
      links = combineRooms(links, link);
    }
    if (device.apart.isNotEmpty) links = splitRooms(links, device.apart);
    // The preview's fixture people take the same hand-made moves between
    // Chats and Channels as the live address book's cards (#426).
    final IMap<String, bool> moves = watch(
      addressBookProvider(session).select((book) => book.channelMoves),
    );
    return PeopleBook(
      moves.isEmpty
          ? b.contacts
          : [
              for (final p in b.contacts)
                if (moves[p.id] case final on?)
                  p.copyWith(kind: on ? Kind.channels : Kind.chats)
                else
                  p,
            ],
      b.pins,
      b.folders,
      fromRooms: b.fromRooms,
      links: links,
    );
  }
}

/// The people the inbox starts from before manual links. The live client
/// has no address book, so people come from its rooms; the offline preview
/// overrides this with its fixture book.
@riverpod
PeopleBook peopleSource(Ref ref) => PeopleBook([], {}, {}, fromRooms: true);

/// Photos shared with a person, by asset ID with their labels, or null when
/// the client has no media history to show (the live client today). The
/// offline preview overrides it.
@riverpod
Map<String, String>? sharedPhotos(Ref ref, String personId) => null;

/// Contacts combined or split by hand (#111), cached so the inbox paints
/// them merged before the account data loads.
@Riverpod(retry: noRetry)
class ManualPeople extends _$ManualPeople {
  @override
  Future<PeopleLinks> build(LoomSession session) async {
    ref.retainSession(session);
    if (ref.watch(cacheStorageProvider) case final storage?) {
      persist(
        storage,
        key: "people.${session.userId()}",
        options: offlineCache,
        encode: encodeLinks,
        decode: parseLinks,
      );
    }
    return parseLinks(await session.peopleLinks());
  }

  /// Shows [a] and [b] as one person on every device of this account.
  Future<void> combine(Contact a, Contact b) => _change([a, b], split: false);

  /// Shows each of [p]'s chats on its own again.
  Future<void> split(Contact p) => _change([p], split: true);

  // A link involving a local bridge lives exclusively on this device.
  Future<void> _change(List<Contact> people, {required bool split}) {
    if (!ref.read(offlinePreviewProvider)) {
      final AddressBook book = ref.read(addressBookProvider(session));
      return split
          ? book.split(people.first)
          : book.link(people.first, people.last);
    }
    final Set<String> rooms = {
      for (final p in people)
        for (final r in p.routes) r.roomId,
    };
    final PeopleLinks Function(PeopleLinks p, Set<String> rooms) change = split
        ? splitRooms
        : combineRooms;
    final Control prefs = ref.read(controlProvider(session));
    final raw = prefs.local("deviceLinks", null) as String?;
    final PeopleLinks device = raw == null ? noLinks : parseLinks(raw);
    if (rooms.any(
          (id) =>
              ref.read(networkRegistryProvider(session)).forRoom(id).deviceOnly,
        ) ||
        rooms.any(device.apart.contains) ||
        device.links.any((l) => l.any(rooms.contains))) {
      return prefs.set("deviceLinks", encodeLinks(change(device, rooms)));
    }
    return _save(change(state.value ?? noLinks, rooms));
  }

  Future<void> _save(PeopleLinks next) async {
    final AsyncValue<PeopleLinks> before = state;
    state = AsyncData(next);
    try {
      await session.setPeopleLinks(encodeLinks(next));
    } on Object {
      state = before;
      rethrow;
    }
  }
}

/// A room's name everywhere Loom shows one (inbox row, chat header,
/// notification title): the name of the person or chat the inbox lists it
/// under, so a bridged DM reads "Parker", never the SDK's computed "parker
/// and 2 others" that counts bridge bots. Null until the room list has it.
@riverpod
String? roomName(Ref ref, LoomSession session, String roomId) =>
    !ref.watch(offlinePreviewProvider)
    ? ref.watch(addressBookProvider(session).select((b) => b.names[roomId]))
    : ref
          .watch(contactsProvider(session))
          .where((c) => c.routes.any((r) => r.roomId == roomId))
          .firstOrNull
          ?.name;

@riverpod
IList<Contact> contacts(Ref ref, LoomSession session) => ref
    .peopleBookOf(session)
    .directory(ref.watch(unifiedRoomsProvider(session)).value?.unlock ?? [])
    .lock;
