import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:hooks_riverpod/misc.dart" show ProviderFamily;

import "../../session/domain/session.dart";
import "address_book.dart";

/// The people a chat can be started with, as New chat lists them: saved
/// contacts, then people known only from chats.
typedef DirectoryPeople = ({List<Contact> contacts, List<Contact> fromChats});

/// New chat's people. They come from the address book: everyone in it whose
/// chats are with one person, split by whether they are saved.
final ProviderFamily<DirectoryPeople, LoomSession> directoryProvider = Provider
    .autoDispose
    .family<DirectoryPeople, LoomSession>((ref, session) {
      final AddressBook book = ref.watch(addressBookProvider(session));
      final Set<String> invites = {
        for (final r in book.rooms)
          if (r.invite) r.id,
      };
      final saved = <Contact>[];
      final fromChats = <Contact>[];
      for (final Contact p in book.cards) {
        if (p.kind == Kind.channels) continue;
        if (p.routes.any((r) => invites.contains(r.roomId))) continue;
        if (!book.isPerson(p)) continue;
        (book.store.saved(p.id) ? saved : fromChats).add(p);
      }
      return (contacts: saved, fromChats: fromChats);
    });
