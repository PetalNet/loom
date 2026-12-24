import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:hooks_riverpod/misc.dart" show StreamProviderFamily;
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../components/confirm_dialog.dart";
import "../../session/domain/session.dart";

/// The Matrix users this account ignores (#252): the account's
/// `m.ignored_user_list`, which other Matrix apps read and write too.
final StreamProviderFamily<IList<String>, LoomSession> ignoredUsersProvider =
    StreamProvider.autoDispose.family<IList<String>, LoomSession>(
      (ref, session) => session.ignoredUsers().map(IList.new),
    );

/// The Matrix user a contact is, from their direct Matrix chat, or null:
/// only a Matrix account can go on the ignore list.
String? matrixUserOf(Contact contact, Map<String, RoomSummary> rooms) {
  for (final Endpoint route in contact.routes) {
    if (route.network != Network.matrix) continue;
    final RoomSummary? room = rooms[route.roomId];
    if (room != null && room.isDirect && room.dmUser != null) {
      return room.dmUser;
    }
  }
  return null;
}

extension IgnorePerson on BuildContext {
  /// Asks before ignoring [name], with the locked confirm dialog. True on
  /// Ignore.
  Future<bool> confirmIgnore(String name) => confirm(
    title: "Ignore $name?",
    action: "Ignore",
    icon: Symbols.block_rounded,
    network: Network.matrix,
    note:
        "Their messages are hidden in every Matrix chat, on all your "
        "devices. They are not told. Undo it in Settings, under Privacy & "
        "security.",
  );
}
