import "../../../shared/untrusted_text.dart";
import "../../openbubbles/application/contacts.dart" show isLocalRoom;
import "../../session/domain/session.dart";

/// How a message reached this device, for a photo's details (#43, #102): the
/// network it is on, and who carried it here.
typedef Arrival = ({String through, String how});

/// The [Arrival] of [e] on [network]. [rooms] says who runs its chat's
/// bridge; a chat that is not among them has only its network named.
Arrival arrivalOf(Event e, Network network, Iterable<RoomSummary>? rooms) {
  if (network == Network.matrix) {
    return (through: network.label, how: "Sent directly");
  }
  // Rooms this device makes itself: iMessage without a bridge, whether it
  // came in live or from an imported history.
  if (isLocalRoom(e.roomId)) {
    return (through: network.label, how: "without a bridge");
  }
  final RoomSummary? room = rooms?.where((r) => r.id == e.roomId).firstOrNull;
  // A network Loom doesn't know has the name its bridge gives it, if the core
  // vouches for that bridge. In any other room a member may have written the
  // name, so it is not repeated here, as in the chat's lock.
  final String own =
      network == Network.bridge && hostLabel(room?.bridgeHost) != null
      ? plainName(room?.bridgeName ?? "", max: 40)
      : "";
  return (
    through: own.isEmpty ? network.label : own,
    how: bridgeLine(room?.bridgeHost),
  );
}
