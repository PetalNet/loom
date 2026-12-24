import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:hooks_riverpod/misc.dart" show FutureProviderFamily;

import "../../session/domain/session.dart";

/// What this account may do in a room, from the room's power levels (#245).
/// Null for a session that can't change rooms (the offline preview) and
/// while loading or after a failed read: callers then offer only what any
/// member has.
final FutureProviderFamily<RoomPowers?, (LoomSession, String)>
roomPowersProvider = FutureProvider.autoDispose
    .family<RoomPowers?, (LoomSession, String)>((ref, key) async {
      final (session, room) = key;
      try {
        return await session.moderator?.roomPowers(roomId: room);
      } on Object {
        // A room the homeserver doesn't hold, such as an on-device archive.
        return null;
      }
    });

/// Everyone joined, invited or banned in a Matrix room, with their role and
/// what this account may do to them. Empty where there is nothing to
/// moderate: a bridged room, or the offline preview.
final FutureProviderFamily<IList<RoomPerson>, (LoomSession, String)>
moderatedPeopleProvider = FutureProvider.autoDispose
    .family<IList<RoomPerson>, (LoomSession, String)>((ref, key) async {
      final (session, room) = key;
      final RoomModerator? moderator = session.moderator;
      if (moderator == null) return const IListConst(<RoomPerson>[]);
      final RoomPowers? powers = await ref.watch(
        roomPowersProvider(key).future,
      );
      if (powers == null || !powers.native) {
        return const IListConst(<RoomPerson>[]);
      }
      return IList(await moderator.moderatedPeople(roomId: room));
    });

/// Whether a room has settings this account can change: the page is only
/// offered when it would show something.
bool hasRoomSettings(RoomPowers? powers) =>
    powers != null &&
    powers.native &&
    (powers.joinRuleChoices.isNotEmpty ||
        powers.canSetHistory ||
        powers.canSetAlias ||
        powers.canUnban);

/// A role's name as shown, or null for an ordinary member.
String? roleLabel(String role) => switch (role) {
  "owner" => "Owner",
  "admin" => "Admin",
  "moderator" => "Moderator",
  _ => null,
};

String joinRuleLabel(String rule) => switch (rule) {
  "public" => "Anyone",
  "invite" => "Invited people only",
  "knock" => "Anyone can ask to join",
  "restricted" => "Members of its space",
  "knock_restricted" => "Members of its space, others can ask",
  "private" => "No one",
  _ => rule,
};

String historyLabel(String visibility) => switch (visibility) {
  "world_readable" => "Anyone, without joining",
  "shared" => "Members, all of it",
  "invited" => "Members, from when they were invited",
  "joined" => "Members, from when they joined",
  _ => visibility,
};

/// Every history setting, most open first.
const historyChoices = ["world_readable", "shared", "invited", "joined"];
