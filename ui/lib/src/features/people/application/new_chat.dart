import "dart:async";

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:hooks_riverpod/misc.dart"
    show FutureProviderFamily, ProviderFamily;

import "../../../shared/provider_utils.dart";
import "../../networks/registry.dart";
import "../../session/domain/session.dart";
import "address_book.dart";
import "ignored.dart";
import "people.dart";

/// A new group's room and, once sync has delivered it, its inbox entry.
typedef NewGroup = ({String room, Contact? contact});

/// A Matrix ID written in full, as New chat takes one: `@name:server`.
/// Strictly, as the core takes one: a name of visible ASCII (no spaces, no
/// invisible or look-alike characters) and a hostname, an IPv4 address or a
/// bracketed IPv6 address, with an optional port.
final _matrixId = RegExp(
  r"^@[\x21-\x39\x3b-\x7e]+:"
  r"([A-Za-z0-9.-]+|\[[0-9A-Fa-f:.]{1,45}\])(:[0-9]{1,5})?$",
);

/// [text] when it is a full Matrix ID, or null.
String? matrixId(String text) {
  final String id = text.trim();
  return id.length <= 255 && _matrixId.hasMatch(id) ? id : null;
}

/// The people a New chat search finds on Matrix (#243): the owner of a
/// Matrix ID typed in full, then the homeserver's directory. Empty for a
/// search too short to mean anyone, and for a session that can't start
/// chats. The search waits out fast typing before it asks the server.
final FutureProviderFamily<IList<Typer>, (LoomSession, String)>
matrixPeopleProvider = FutureProvider.autoDispose
    .family<IList<Typer>, (LoomSession, String)>((ref, key) async {
      final (session, term) = key;
      final RoomStarter? starter = session.roomStarter;
      if (starter == null || term.length < 2) return const IListConst([]);
      var wanted = true;
      ref.onDispose(() => wanted = false);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      if (!wanted) return const IListConst([]);
      return (await starter.findPeople(term: term)).lock;
    }, retry: noRetry);

/// The Matrix people this account already talks to or has saved, for the
/// New group picker: each contact's direct Matrix chat partner, and any
/// Matrix ID saved on their card. Who someone is comes from the room, never
/// from a name.
final ProviderFamily<IList<Typer>, LoomSession> matrixContactsProvider =
    Provider.autoDispose.family<IList<Typer>, LoomSession>((ref, session) {
      final Map<String, RoomSummary> rooms =
          ref.watch(roomMapProvider(session)).value ?? const {};
      final AddressBook book = ref.watch(addressBookProvider(session));
      final String me = session.userId();
      final people = <String, Typer>{};
      for (final Contact p
          in ref.watch(contactsProvider(session)).value ??
              const IListConst<Contact>([])) {
        if (p.kind == Kind.channels) continue;
        final Set<String> ids = {
          if (book.isPerson(p)) ?matrixUserOf(p, rooms),
          ...book.handles(p.id).map(matrixId).nonNulls,
        };
        for (final id in ids) {
          if (id == me) continue;
          final RoomSummary? room = p.routes
              .map((r) => rooms[r.roomId])
              .nonNulls
              .where((r) => r.partner == id)
              .firstOrNull;
          people[id] ??= Typer(userId: id, name: p.name, avatar: room?.avatar);
        }
      }
      return (people.values.toList()..sort(
            (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
          ))
          .lock;
    });

/// The inbox's entry for [room], once sync has brought a room this device
/// just created; null when it hasn't arrived after [patience].
Future<Contact?> contactOfRoom(
  ProviderContainer scope,
  LoomSession session,
  String room, {
  Duration patience = const Duration(seconds: 20),
}) {
  final found = Completer<Contact?>();
  final ProviderSubscription<AsyncValue<IList<Contact>>> watching = scope
      .listen(contactsProvider(session), (_, cards) {
        final Contact? card = cards.value
            ?.where((c) => c.routes.any((r) => r.roomId == room))
            .firstOrNull;
        if (card != null && !found.isCompleted) found.complete(card);
      }, fireImmediately: true);
  return found.future
      .timeout(patience, onTimeout: () => null)
      .whenComplete(watching.close);
}
