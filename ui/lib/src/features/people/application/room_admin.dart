import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:hooks_riverpod/misc.dart"
    show FutureProviderFamily, StreamProviderFamily;

import "../../session/domain/session.dart";

/// Counts the times a room's people, power levels, topic or encryption
/// changed while something listens: what was read from them has to be read
/// again. A session without room controls tells of none.
///
/// When the session can't tell of them, it is asked again, a little later each
/// time, for as long as something listens. What it tells first counts as a
/// change, so nothing that happened meanwhile is missed.
final StreamProviderFamily<int, (LoomSession, String)> roomChangesProvider =
    StreamProvider.autoDispose.family<int, (LoomSession, String)>((ref, key) {
      final (session, room) = key;
      final Object control = session;
      if (control is! RoomControl) return const Stream.empty();
      var changes = 0;
      return control.roomChanges(roomId: room).map((_) => ++changes);
    }, retry: (count, _) => Duration(seconds: count < 5 ? 1 << count : 30));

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

/// Everyone joined, invited, asking to join or banned in a Matrix room, with
/// their role and what this account may do to them. Empty where there is
/// nothing to moderate: a bridged room, or the offline preview.
///
/// Read again whenever the room changes, from here or from another client;
/// what was read before stays until then.
final FutureProviderFamily<IList<RoomPerson>, (LoomSession, String)>
moderatedPeopleProvider = FutureProvider.autoDispose
    .family<IList<RoomPerson>, (LoomSession, String)>((ref, key) async {
      final (session, room) = key;
      final RoomModerator? moderator = session.moderator;
      if (moderator == null) return const IListConst(<RoomPerson>[]);
      // Before anything is waited for: with nobody listening meanwhile the
      // changes would start over, and starting is told as one.
      ref.listen(roomChangesProvider(key), (_, now) {
        if (now is AsyncData) ref.invalidateSelf();
      });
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

/// Whether someone whom nobody in the room invites or lets in can join it:
/// anyone, the members of another room, or by a rule Loom does not know.
bool opensToOthers(RoomPowers? powers) =>
    powers != null &&
    !const {"invite", "knock", "private"}.contains(powers.joinRule);

/// Whether people may ask to join a room that is Matrix's own.
bool takesRequests(RoomPowers? powers) =>
    powers != null &&
    powers.native &&
    (powers.joinRule == "knock" || powers.joinRule == "knock_restricted");

/// Whether someone in [moderatedPeopleProvider]'s list asks to join the room
/// rather than being in it.
bool asksToJoin(RoomPerson person) => person.membership == "knock";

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
