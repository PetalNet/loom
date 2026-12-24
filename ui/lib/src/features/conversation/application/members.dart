import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:hooks_riverpod/misc.dart"
    show FutureProviderFamily, ProviderFamily;
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../../shared/shown_id.dart";
import "../../networks/registry.dart";
import "../../people/application/address_book.dart";
import "../../people/domain/app_profile.dart";
import "../../session/domain/session.dart";

part "members.g.dart";

/// A room's members as the room names them, which is what a mention sends.
/// Anything on screen uses [shownMembersProvider]. A failed fetch is no one,
/// as before: names fall back to what messages say.
@riverpod
Future<IList<Typer>> roomMembers(Ref ref, LoomSession session, String roomId) =>
    ref
        .watch(networkRegistryProvider(session))
        .forRoom(roomId)
        .members(roomId)
        .then(IList.new, onError: (Object _) => const IListConst(<Typer>[]));

/// A room's members as the app shows them, for the header, reader names and
/// reactions (#34): contacts by their own name and photo. Null while loading.
final ProviderFamily<IList<Typer>?, (LoomSession, String)>
shownMembersProvider = Provider.autoDispose
    .family<IList<Typer>?, (LoomSession, String)>((ref, key) {
      final (session, roomId) = key;
      final Profiles profiles = ref.watch(profilesProvider(session));
      return ref
          .watch(roomMembersProvider(session, roomId))
          .value
          ?.map(profiles.typer)
          .toIList();
    });

/// Who the person a mention points at is, by Matrix ID, or null while that
/// is being asked.
typedef MentionNames = Typer? Function(String userId);

/// Everyone in a room, whom its mentions can name. A failed fetch is no one.
@riverpod
Future<IList<Typer>> roomPeople(Ref ref, LoomSession session, String roomId) =>
    ref
        .watch(networkRegistryProvider(session))
        .forRoom(roomId)
        .people(roomId)
        .then(IList.new, onError: (Object _) => const IListConst(<Typer>[]));

/// Who a room's mentions name, as this account knows them (#239): the saved
/// contact, else the room's member, else the bare Matrix ID. The words of
/// the link are the sender's and can say anyone, so they are never asked.
final ProviderFamily<MentionNames, (LoomSession, String)> mentionNamesProvider =
    Provider.autoDispose.family<MentionNames, (LoomSession, String)>((
      ref,
      key,
    ) {
      final (session, roomId) = key;
      final Profiles profiles = ref.watch(profilesProvider(session));
      final IList<Typer>? people = ref
          .watch(roomPeopleProvider(session, roomId))
          .value;
      final Map<String, Typer>? byId = people == null
          ? null
          : {for (final p in people) p.userId: p};
      return (id) {
        final AppProfile? contact = profiles[id];
        if (contact == null && byId == null) return null;
        final Typer? member = byId?[id];
        return Typer(
          userId: id,
          name: contact?.name ?? member?.name ?? shownId(id),
          avatar: contact?.avatar ?? member?.avatar,
        );
      };
    });

/// Whether the composer offers "@room" in a room (#239). If the answer
/// can't be had, or is not in within a few seconds, it doesn't. An open
/// chat keeps this alive, so its @ picker is not asked again at each "@"
/// and never opens before the answer.
final FutureProviderFamily<bool, (LoomSession, String)> roomMentionProvider =
    FutureProvider.autoDispose.family<bool, (LoomSession, String)>((ref, key) {
      final (session, roomId) = key;
      return ref
          .watch(networkRegistryProvider(session))
          .forRoom(roomId)
          .canMentionRoom(roomId)
          .timeout(const Duration(seconds: 4), onTimeout: () => false)
          .then((can) => can, onError: (Object _) => false);
    });
