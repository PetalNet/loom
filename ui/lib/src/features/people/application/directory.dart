import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:hooks_riverpod/misc.dart" show ProviderFamily;

import "../../networks/registry.dart" show roomMapProvider;
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "address_book.dart";
import "people.dart";

/// The people a chat can be started with, as New chat lists them: saved
/// contacts, then people known only from chats. `profiles` is whether each
/// has a contact page of their own to open and save to.
typedef DirectoryPeople = ({
  List<Contact> contacts,
  List<Contact> fromChats,
  bool profiles,
});

/// New chat's people. They come from the address book: everyone in it whose
/// chats are all direct, split by whether they are saved. The offline
/// preview's people come from its fixture book instead, which has no saved
/// contacts or contact pages and so lists everyone as a contact; this is the
/// one place that knows.
final ProviderFamily<DirectoryPeople, LoomSession> directoryProvider = Provider
    .autoDispose
    .family<DirectoryPeople, LoomSession>((ref, session) {
      if (ref.watch(offlinePreviewProvider)) {
        final Map<String, RoomSummary> rooms = ref.watch(
          roomMapProvider(session),
        );
        return (
          contacts: [
            for (final p in ref.watch(contactsProvider(session)))
              // An invite nobody has answered is no one to write to (#242).
              if (p.kind == Kind.chats &&
                  !p.routes.any((r) => rooms[r.roomId]?.invite ?? false))
                p,
          ],
          fromChats: <Contact>[],
          profiles: false,
        );
      }
      final AddressBook book = ref.watch(addressBookProvider(session));
      final Set<String> direct = {
        for (final r in book.rooms)
          if (r.isDirect && !r.invite) r.id,
      };
      final saved = <Contact>[];
      final fromChats = <Contact>[];
      for (final Contact p in book.cards) {
        if (p.kind != Kind.chats) continue;
        if (p.routes.any((r) => !direct.contains(r.roomId))) continue;
        (book.store.saved(p.id) ? saved : fromChats).add(p);
      }
      return (contacts: saved, fromChats: fromChats, profiles: true);
    });
