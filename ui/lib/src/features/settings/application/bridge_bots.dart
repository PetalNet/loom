import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:hooks_riverpod/misc.dart" show FutureProviderFamily;

import "../../../shared/provider_utils.dart";
import "../../networks/registry.dart" show DeriveAsync, roomMapProvider;
import "../../people/application/people.dart";
import "../../session/domain/session.dart";
import "control.dart";

/// A bridge's Matrix bot, or who could be one: its management chat, the
/// chat's contact, the Matrix ID of the only other member, and whether it is
/// here only because the person added it.
typedef BridgeBot = ({RoomSummary room, Contact chat, String id, bool added});

typedef BridgeBotList = ({
  /// The bots Loom manages, by name.
  List<BridgeBot> managed,

  /// Hidden from the inbox, but not verified for management commands.
  List<({RoomSummary room, Contact chat})> other,

  /// Bots the person added whose chat is gone, or is not with the bot alone
  /// any more: the bot's Matrix ID by room. They get no buttons.
  Map<String, String> held,

  /// This account's own bridges without a chat with their bot.
  List<OwnBridgeBot> unstarted,

  /// The other chats of two, those whose member calls itself a bridge bot
  /// first. That is a hint and no more: anyone can say it.
  List<BridgeBot> candidates,
});

/// The bots of this account's own bridges, by its own bridge state. Asked
/// again each time Settings > Bridges opens.
final FutureProviderFamily<IList<OwnBridgeBot>, LoomSession>
ownBridgeBotsProvider = FutureProvider.autoDispose
    .family<IList<OwnBridgeBot>, LoomSession>(
      (ref, session) async => (await session.bridgeBots.ownBridgeBots()).lock,
      retry: noRetry,
    );

/// The bridge bots of [session]. A member that only calls itself a bridge
/// bot is a candidate and gets no buttons: they would send it "login" and
/// open its chat to ask for a code.
AsyncValue<BridgeBotList> watchBridgeBots(WidgetRef ref, LoomSession session) {
  final IList<Contact> chats =
      ref.watch(contactsProvider(session)).value ??
      const IListConst<Contact>([]);
  final IList<OwnBridgeBot> own =
      ref.watch(ownBridgeBotsProvider(session)).value ??
      const IListConst<OwnBridgeBot>([]);
  final IMap<String, String> added = ref.watch(
    controlProvider(session).select((control) => control.addedBots.lock),
  );
  final Set<String> ownIds = {for (final b in own) b.userId};
  return ref.watch(roomMapProvider(session)).derive((rooms) {
    final other = <({RoomSummary room, Contact chat})>[];
    final Map<String, Contact> byRoom = {
      for (final chat in chats)
        for (final route in chat.routes) route.roomId: chat,
    };
    final managed = <BridgeBot>[];
    final candidates = <BridgeBot>[];
    final started = <String>{};
    final present = <String>{};
    for (final RoomSummary room in rooms.values) {
      final String? bot = managedBot(room, added: added[room.id], own: ownIds);
      if (room.invite) continue;
      final Contact? chat = byRoom[room.id];
      if (chat == null) continue;
      if (bot == null && room.isBridgeBot && !added.containsKey(room.id)) {
        other.add((room: room, chat: chat));
      }
      final String? id = bot ?? room.loneMember;
      if (id == null) continue;
      if (bot != null) {
        started.add(bot);
        present.add(room.id);
        managed.add((
          room: room,
          chat: chat,
          id: id,
          added: managedBot(room, own: ownIds) == null,
        ));
      } else if (room.isBridgeBot ||
          networkOf(room.network) == Network.matrix) {
        candidates.add((room: room, chat: chat, id: id, added: false));
      }
    }
    int byName(BridgeBot a, BridgeBot b) =>
        a.chat.name.toLowerCase().compareTo(b.chat.name.toLowerCase());
    return (
      managed: managed..sort(byName),
      other: other,
      held: {
        for (final MapEntry(:key, :value) in added.entries)
          if (!present.contains(key)) key: value,
      },
      unstarted: [
        for (final b in own)
          if (!started.contains(b.userId)) b,
      ]..sort((a, b) => a.userId.compareTo(b.userId)),
      candidates: candidates
        ..sort(
          (a, b) => a.room.isBridgeBot == b.room.isBridgeBot
              ? byName(a, b)
              : (a.room.isBridgeBot ? -1 : 1),
        ),
    );
  });
}
