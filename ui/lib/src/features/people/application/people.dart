import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:hooks_riverpod/hooks_riverpod.dart"
    show Provider, ProviderListenableSelect;
import "package:hooks_riverpod/misc.dart" show ProviderFamily;
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../networks/registry.dart";
import "../../session/domain/session.dart";
import "../domain/people_book.dart";
import "address_book.dart";
import "people.dart";

part "people.g.dart";

extension PeopleBookOf on Ref {
  PeopleBook peopleBookOf(LoomSession session) {
    final AddressBook book = watch(addressBookProvider(session));
    return PeopleBook(book.cards, book.pinIds.toSet());
  }
}

/// Photos shared with a person, by asset ID with their labels, or null when
/// the client has no media history to show (the live client today). The
/// offline preview overrides it.
@riverpod
Map<String, String>? sharedPhotos(Ref ref, String personId) => null;

/// A room's name everywhere Loom shows one (inbox row, chat header,
/// notification title): the name of the person or chat the inbox lists it
/// under, so a bridged DM reads "Petra", never the SDK's computed "petra
/// and 2 others" that counts bridge bots. Null until the room list has it.
@riverpod
String? roomName(Ref ref, LoomSession session, String roomId) =>
    ref.watch(addressBookProvider(session).select((b) => b.names[roomId]));

/// Everyone with a chat, once the room list is there to say who has one.
@riverpod
AsyncValue<IList<Contact>> contacts(Ref ref, LoomSession session) {
  final PeopleBook book = ref.peopleBookOf(session);
  final AsyncValue<ISet<String>> allowed = ref.watch(
    unifiedRoomsProvider(session).select(
      (rooms) => rooms.derive((list) => ISet({for (final r in list) r.id})),
    ),
  );
  return allowed.derive(
    (ids) => [
      for (final p in book.contacts)
        if (p.routes.any((r) => ids.contains(r.roomId)))
          p.copyWith(
            routes: p.routes.where((r) => ids.contains(r.roomId)).toList(),
          ),
    ].lock,
  );
}

/// One person from [contactsProvider], by ID, so watchers rebuild only when
/// that contact changes rather than on every directory update.
final ProviderFamily<Contact?, (LoomSession, String)> contactByIdProvider =
    Provider.autoDispose.family<Contact?, (LoomSession, String)>((ref, key) {
      final (session, personId) = key;
      return ref.watch(
        contactsProvider(session).select(
          (people) => people.value?.where((p) => p.id == personId).firstOrNull,
        ),
      );
    });
