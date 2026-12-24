import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:hooks_riverpod/misc.dart"
    show FutureProviderFamily, ProviderFamily;
import "package:riverpod_annotation/riverpod_annotation.dart";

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

/// Whether the composer offers "@room" in a room (#239). Until the answer
/// is in, and if it can't be had, it doesn't.
final FutureProviderFamily<bool, (LoomSession, String)> roomMentionProvider =
    FutureProvider.autoDispose.family<bool, (LoomSession, String)>((ref, key) {
      final (session, roomId) = key;
      return ref
          .watch(networkRegistryProvider(session))
          .forRoom(roomId)
          .canMentionRoom(roomId)
          .then((can) => can, onError: (Object _) => false);
    });
