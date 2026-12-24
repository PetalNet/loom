import "dart:async";

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/avatar.dart";
import "../../../components/chats_pending.dart";
import "../../../components/confirm_dialog.dart";
import "../../../components/settings_rows.dart";
import "../../composer/application/send.dart";
import "../../conversation/application/timeline.dart";
import "../../conversation/presentation/open_chat.dart";
import "../../networks/registry.dart" show DeriveAsync, roomMapProvider;
import "../../people/application/people.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../domain/bridge_commands.dart";

/// A bridge's Matrix bot: its management chat and the chat's contact.
typedef _Bot = ({RoomSummary room, Contact chat});

/// The bots of this account's own bridges that it has a chat with, by name
/// ([ownBridgeBot]). A member that only calls itself a bridge bot gets no
/// buttons here: they would send it "login" and open its chat to ask for a
/// code.
AsyncValue<List<_Bot>> _bots(WidgetRef ref) {
  final LoomSession session = ref.watch(currentSessionProvider);
  final IList<Contact> chats =
      ref.watch(contactsProvider(session)).value ??
      const IListConst<Contact>([]);
  return ref
      .watch(roomMapProvider(session))
      .derive(
        (rooms) => [
          for (final room in rooms.values)
            if (ownBridgeBot(room))
              for (final chat
                  in chats
                      .where((p) => p.routes.any((r) => r.roomId == room.id))
                      .take(1))
                (room: room, chat: chat),
        ]..sort((a, b) => a.chat.name.compareTo(b.chat.name)),
      );
}

/// Settings > Bridges, the mautrix bot manager (#437): every bridge bot this
/// account talks to, each one tap from what it can do and from its chat.
class BridgeManager extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final AsyncValue<List<_Bot>> found = _bots(ref);
    final List<_Bot> bots = found.value ?? const [];
    return Scaffold(
      appBar: AppBar(title: const Text("Bridges")),
      body: SafeArea(
        child: !found.hasValue
            ? ChatsPending(found)
            : ListView(
                padding: const EdgeInsets.only(bottom: 32),
                children: [
                  if (bots.isNotEmpty)
                    SettingsGroup("mautrix bot manager", [
                      for (final bot in bots)
                        SettingsRow(
                          bot.chat.name,
                          detail: [
                            ?hostLabel(bot.room.bridgeHost),
                            if (bot.room.name != bot.chat.name) bot.room.name,
                          ].join(" · ").orNull,
                          leading: Avatar(bot.chat, size: 40),
                          onTap: () =>
                              c.openPage<void>(_BridgePage(bot.room.id)),
                        ),
                    ]),
                  SettingsNote(
                    Symbols.info_rounded,
                    bots.isEmpty
                        ? "No bridge bots yet. The Matrix bot of one of this "
                              "account's own bridges shows here once you have a "
                              "chat with it. Loom can tell a bridge is yours on "
                              "Beeper; any other bot is managed from its own chat."
                        : "A bridge connects another network to Matrix, and is "
                              "set up by messaging its Matrix bot. The buttons "
                              "here send those messages for you.",
                  ),
                ],
              ),
      ),
    );
  }
}

extension on String {
  String? get orNull => isEmpty ? null : this;
}

/// One bridge: its bot's chat, and a button for each thing the bot can be
/// asked that needs nothing more typed.
class _BridgePage extends ConsumerWidget {
  const new(this.roomId);
  final String roomId;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final _Bot? bot = _bots(ref).value
        ?.where((b) => b.room.id == roomId)
        .firstOrNull;
    // The chat was left while this page was open.
    if (bot == null) {
      return Scaffold(appBar: AppBar(title: const Text("Bridges")));
    }
    final Contact chat = bot.chat;
    final (:List<BridgeAction> actions, :List<String> typed) = bridgeMenu([
      for (final e
          in ref.watch(timelineProvider(session, roomId)).value ??
              const <Event>[])
        if (e.delivery != Delivery.system)
          (own: e.delivery != Delivery.received, body: e.body),
    ]);
    void open() => openChat(c, chat, room: roomId);
    Future<void> run(BridgeAction action) async {
      if (action.confirm &&
          !await c.confirm(
            title: "${action.title}?",
            action: "Send",
            subject: Text(
              "Sends “${action.command}” to ${chat.name}. It may take "
              "effect at once.",
            ),
          )) {
        return;
      }
      if (!c.mounted) return;
      // The chat opens on the message as it sends, so the bot's answer, a
      // QR code or a question, is read and answered there.
      unawaited(submitText(ref, session, roomId, action.command));
      open();
    }

    return Scaffold(
      appBar: AppBar(title: Text(chat.name)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            SettingsGroup(null, [
              SettingsRow(
                "Open bot chat",
                detail:
                    "Everything sent from here shows there. Any other "
                    "command can be typed in the chat.",
                leading: Avatar(chat, size: 40),
                onTap: open,
              ),
            ]),
            // The list follows the bot's own help reply. It arrives while
            // the chat is open on top; when it does not, the rows trade
            // places in one move.
            AnimatedSize(
              duration: c.motion,
              curve: Curves.easeInOutCubicEmphasized,
              alignment: Alignment.topCenter,
              child: SettingsGroup("Ask the bot", [
                for (final action in actions)
                  SettingsRow(
                    key: ValueKey(action.command),
                    action.title,
                    detail: [
                      "Sends “${action.command}”.",
                      ?action.note,
                    ].join(" "),
                    onTap: () => unawaited(run(action)),
                  ),
              ]),
            ),
            const SettingsNote(
              Symbols.info_rounded,
              "Each button sends its command to the bridge's Matrix bot and "
              "opens the chat on the answer. “Show all commands” asks the "
              "bot what else it can do, and its answer fills this list.",
            ),
            // No button can supply these, and the chat is the row above.
            // The note opens with the list the same help reply fills.
            AnimatedSize(
              duration: c.motion,
              curve: Curves.easeInOutCubicEmphasized,
              alignment: Alignment.topCenter,
              child: typed.isEmpty
                  ? const SizedBox(width: double.infinity)
                  : SettingsNote(
                      Symbols.keyboard_rounded,
                      "These need something typed after them, so they are "
                      "sent from the bot chat: ${typed.join(", ")}.",
                    ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(StringProperty("roomId", roomId));
  }
}
