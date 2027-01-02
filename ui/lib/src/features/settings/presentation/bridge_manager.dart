import "dart:async";

import "package:clock/clock.dart";
import "package:flutter/foundation.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/avatar.dart";
import "../../../components/chats_pending.dart";
import "../../../components/confirm_dialog.dart";
import "../../../components/loom_dialog.dart";
import "../../../components/settings_rows.dart";
import "../../../shared/shown_id.dart";
import "../../composer/application/send.dart";
import "../../conversation/application/timeline.dart";
import "../../conversation/presentation/open_chat.dart";
import "../../people/application/new_chat.dart";
import "../../people/application/room_admin.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../application/bridge_bots.dart";
import "../application/control.dart";
import "../domain/bridge_commands.dart";

/// Settings > Bridges, the mautrix bot manager (#437): every bridge bot this
/// account talks to, each one tap from what it can do and from its chat.
class BridgeManager extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final AsyncValue<BridgeBotList> found = watchBridgeBots(ref, session);
    final BridgeBotList? bots = found.value;
    return Scaffold(
      appBar: AppBar(title: const Text("Bridges")),
      body: SafeArea(
        child: bots == null
            ? ChatsPending(found)
            : ListView(
                padding: const EdgeInsets.only(bottom: 32),
                children: [
                  if (bots.managed.isNotEmpty || bots.held.isNotEmpty)
                    SettingsGroup("mautrix bot manager", [
                      for (final bot in bots.managed)
                        SettingsRow(
                          key: ValueKey(bot.room.id),
                          bot.chat.name,
                          detail: [
                            ?hostLabel(bot.room.bridgeHost),
                            if (bot.room.name != bot.chat.name) bot.room.name,
                            shownId(bot.id),
                            if (bots.managed.any(
                              (b) => b.id == bot.id && b.room.id != bot.room.id,
                            ))
                              if (bot.room.encrypted)
                                "Encrypted"
                              else
                                "Not encrypted",
                          ].join(" · "),
                          leading: Avatar(bot.chat, size: 40),
                          onTap: () =>
                              c.openPage<void>(BridgePage(bot.room.id)),
                        ),
                      for (final MapEntry(key: room, value: id)
                          in bots.held.entries)
                        SettingsRow(
                          key: ValueKey(room),
                          shownId(id),
                          detail:
                              "No longer a chat with this bot alone, so it "
                              "has no buttons. ${c.tap} to remove it.",
                          leading: const Icon(Symbols.link_off_rounded),
                          onTap: () => unawaited(_remove(c, ref, room, id)),
                        ),
                    ]),
                  if (bots.other.isNotEmpty)
                    SettingsGroup("Other bridge chats", [
                      for (final item in bots.other)
                        SettingsRow(
                          key: ValueKey(item.room.id),
                          item.room.name,
                          detail:
                              "Open chat · Commands unavailable\n${shownId(item.room.id)}",
                          leading: const Icon(
                            Symbols.chat_bubble_outline_rounded,
                          ),
                          onTap: () =>
                              openChat(c, item.chat, room: item.room.id),
                        ),
                    ]),
                  if (bots.unstarted.isNotEmpty)
                    SettingsGroup("Without a verified bot chat", [
                      for (final bot in bots.unstarted)
                        BridgeStartRow(key: ValueKey(bot.userId), bot),
                    ]),
                  SettingsGroup(null, [
                    SettingsRow(
                      "Add a bridge bot",
                      detail: "From a chat you have, or by its Matrix ID",
                      leading: const Icon(Symbols.add_rounded),
                      onTap: () => unawaited(c.openPage<void>(const _AddBot())),
                    ),
                  ]),
                  SettingsNote(
                    Symbols.info_rounded,
                    bots.managed.isEmpty &&
                            bots.held.isEmpty &&
                            bots.other.isNotEmpty
                        ? "Open an existing chat to read or reply. Commands need a verified private chat with a bot. If you trust a bridge, add its bot here using its Matrix ID."
                        : bots.managed.isEmpty &&
                              bots.held.isEmpty &&
                              bots.unstarted.isEmpty
                        ? "No bridge bots yet. A bridge connects another "
                              "network to Matrix, and is set up by messaging "
                              "its Matrix bot. If you run a bridge or use "
                              "someone’s, add its bot here: pick the chat you "
                              "have with it, or type its Matrix ID, which is "
                              "in the bridge’s settings."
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

/// Stops managing the bot [id], once agreed to. True when it was removed.
Future<bool> _remove(
  BuildContext c,
  WidgetRef ref,
  String room,
  String id,
) async {
  final Control control = ref.read(
    controlProvider(ref.read(currentSessionProvider)),
  );
  final bool agreed = await c.confirm(
    title: "Remove this bot?",
    action: "Remove",
    subject: _MatrixId(id),
    note: "Its buttons go away. The chat and the bridge stay as they are.",
  );
  if (agreed) await control.setAddedBot(room, null);
  return agreed;
}

/// A full Matrix ID in a dialog, all of it.
class _MatrixId extends StatelessWidget {
  const new(this.id);
  final String id;

  @override
  Widget build(BuildContext c) => Text(
    shownId(id),
    style: type(16, FontWeight.w600, Theme.of(c).colorScheme.onSurface),
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(StringProperty("id", id));
  }
}

/// One of this account's own bridges that it has no bot chat with. A tap
/// starts that chat; nothing is made before it.
class BridgeStartRow extends HookConsumerWidget {
  const new(this.bot, {super.key});
  final OwnBridgeBot bot;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final ValueNotifier<bool> busy = useState(false);
    final ValueNotifier<String?> notice = useState<String?>(null);
    final Network network = networkOf(bot.network);
    final bool possible =
        watchBridgeBots(ref, session).value?.other.any((item) {
          final Network service = networkOf(item.room.network);
          return service == network || service.generic || network.generic;
        }) ??
        false;
    Future<void> start() async {
      if (busy.value) return;
      busy.value = true;
      notice.value = null;
      final ProviderContainer scope = ProviderScope.containerOf(
        c,
        listen: false,
      );
      try {
        if (possible) {
          final bool proceed = await c.confirm(
            title: "Check existing chats first",
            subject: _MatrixId(bot.userId),
            action: "Continue",
            destructive: false,
            note: "A chat in Other bridge chats may already be the one you need. Continuing could create a duplicate.",
          );
          if (!proceed || !c.mounted) return;
        }
        final String room = await session.bridgeBots.botChat(
          userId: bot.userId,
        );
        final Contact? chat = await contactOfRoom(scope, session, room);
        if (!c.mounted) return;
        if (chat == null) {
          notice.value = "Chat started. It will appear here soon.";
        } else {
          openChat(c, chat, room: room);
        }
      } on Object {
        if (c.mounted) notice.value = "Couldn’t verify a private chat with this bot. Check your existing chats before trying again.";
      } finally {
        if (c.mounted) busy.value = false;
      }
    }

    return SettingsRow(
      hostedLabel(
        network.generic ? shownId(bot.network) : "${network.label} bridge",
        bot.host,
      ),
      detail:
          notice.value ??
          (busy.value
              ? "Starting the chat…"
              : possible
              ? "Check existing chats before starting one with ${shownId(bot.userId)}"
              : "Start bot chat with ${shownId(bot.userId)}"),
      leading: const Icon(Symbols.chat_add_on_rounded),
      onTap: () => unawaited(start()),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<OwnBridgeBot>("bot", bot));
  }
}

/// Adds a bot by hand: one of the chats of two, or a Matrix ID typed in full.
/// Loom can't tell whose bot it is, so the person says so with the whole ID
/// in view.
class _AddBot extends HookConsumerWidget {
  const new();

  /// More chats than this are found by typing.
  static const _shown = 50;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final AsyncValue<BridgeBotList> found = watchBridgeBots(ref, session);
    final BridgeBotList? bots = found.value;
    final ValueNotifier<String> query = useState("");
    final ValueNotifier<bool> busy = useState(false);
    final ValueNotifier<String?> notice = useState<String?>(null);
    final String term = query.value.trim();
    final String needle = term.toLowerCase();
    final String? typed = switch (matrixId(term)) {
      final String id when id != session.userId() => id,
      _ => null,
    };
    final List<BridgeBot> matching = [
      for (final p in bots?.candidates ?? const <BridgeBot>[])
        if (needle.isEmpty ||
            p.chat.name.toLowerCase().contains(needle) ||
            p.id.toLowerCase().contains(needle))
          p,
    ];
    final List<BridgeBot> chats = matching.take(_shown).toList();

    /// Adds the bot [id], whose chat is [room] or is found or started.
    Future<void> add(String id, {String? room}) async {
      if (busy.value) return;
      FocusScope.of(c).unfocus();
      notice.value = null;
      if (bots!.managed.any((b) => b.id == id)) {
        notice.value = "That bot is on your list already.";
        return;
      }
      if (!await c.confirm(
        title: "Add this bridge bot?",
        action: "Add",
        destructive: false,
        subject: _MatrixId(id),
        note:
            "Its buttons send it commands, and what you type into them, such "
            "as sign-in codes. Only add the bot of a bridge you run or trust, "
            "and check every letter of the ID.",
      )) {
        return;
      }
      if (!c.mounted) return;
      busy.value = true;
      final ProviderContainer scope = ProviderScope.containerOf(
        c,
        listen: false,
      );
      final Control control = ref.read(controlProvider(session));
      try {
        final String at = room ?? await session.bridgeBots.botChat(userId: id);
        if (room != null &&
            !await session.bridgeBots.onlyBotIn(roomId: room, userId: id)) {
          if (c.mounted) {
            notice.value =
                "Someone else is in that chat, so the bot can’t be added "
                "from it.";
          }
          return;
        }
        await control.setAddedBot(at, id);
        if (room == null) await contactOfRoom(scope, session, at);
        if (c.mounted) Navigator.pop(c);
      } on Object {
        if (c.mounted) {
          notice.value = "Couldn’t verify a private chat with this bot. Check your existing chats before trying again.";
        }
      } finally {
        if (c.mounted) busy.value = false;
      }
    }

    SettingsRow row(BridgeBot p) => SettingsRow(
      key: ValueKey(p.room.id),
      p.chat.name,
      detail: shownId(p.id),
      leading: Avatar(p.chat, size: 40),
      onTap: () => unawaited(add(p.id, room: p.room.id)),
    );
    final List<BridgeBot> hinted = [
      for (final p in chats)
        if (p.room.isBridgeBot) p,
    ];
    final List<BridgeBot> others = [
      for (final p in chats)
        if (!p.room.isBridgeBot) p,
    ];
    return Scaffold(
      appBar: AppBar(title: const Text("Add a bridge bot")),
      body: SafeArea(
        child: bots == null
            ? ChatsPending(found)
            : ListView(
                padding: const EdgeInsets.only(bottom: 32),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                    child: TextField(
                      autofocus: c.canHover,
                      autocorrect: false,
                      enableSuggestions: false,
                      onChanged: (v) {
                        query.value = v;
                        notice.value = null;
                      },
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Symbols.search_rounded),
                        hintText: "Chat, or a Matrix ID like @bot:server",
                      ),
                    ),
                  ),
                  AnimatedSize(
                    duration: c.motion,
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topCenter,
                    child: switch (notice.value) {
                      final String said => SettingsNote(
                        Symbols.error_rounded,
                        said,
                      ),
                      null when busy.value => const SettingsNote(
                        Symbols.hourglass_rounded,
                        "Checking who is in the chat…",
                      ),
                      null => const SizedBox(width: double.infinity),
                    },
                  ),
                  if (typed != null)
                    SettingsGroup("By Matrix ID", [
                      SettingsRow(
                        shownId(typed),
                        detail:
                            "Uses the chat you have with it, or starts an "
                            "encrypted one",
                        leading: const Icon(Symbols.alternate_email_rounded),
                        onTap: () => unawaited(add(typed)),
                      ),
                    ]),
                  if (hinted.isNotEmpty)
                    SettingsGroup("Call themselves bridge bots", [
                      ...hinted.map(row),
                    ]),
                  if (others.isNotEmpty)
                    SettingsGroup("Chats with one other", [...others.map(row)]),
                  SettingsNote(
                    Symbols.info_rounded,
                    "${matching.length > _shown ? "Type a name or an ID to find "
                              "more chats. " : ""}"
                    "Anyone can call themselves a bridge bot, so go by the "
                    "Matrix ID. A chat that has someone else in it "
                    "isn’t offered: they would see what you send.",
                  ),
                ],
              ),
      ),
    );
  }
}

/// Sends [command] to [bot] and says what went wrong, or null once the server
/// has it. The words never hold the command.
Future<String?> sendToBot(
  WidgetRef ref,
  LoomSession session,
  BridgeBot bot,
  String command,
) async {
  final String roomId = bot.room.id;
  BotCommand? result;
  var begun = false;
  await submitText(
    ref,
    session,
    roomId,
    command,
    via: () async {
      begun = true;
      result = await session.bridgeBots.sendBotCommand(
        roomId: roomId,
        userId: bot.id,
        command: command,
        encrypted: bot.room.encrypted,
      );
    },
  );
  if (!begun) {
    return "Not sent: another message to this chat is still being sent. "
        "Try again once it is there.";
  }
  return switch (result) {
    BotCommand.sent => null,
    BotCommand.notAlone =>
      "Not sent: this isn’t a chat with the bot alone, so others could "
          "see it.",
    BotCommand.notEncrypted => "Not sent: this chat isn’t encrypted.",
    BotCommand.open =>
      "Not sent: this chat isn’t encrypted, and people outside it may be "
          "able to join or read it. Make it invite-only and hide its "
          "history from outsiders in the chat’s settings, or use an "
          "encrypted chat with the bot.",
    BotCommand.notChecked =>
      "Not sent: Loom couldn’t check in time who can read this chat. Try "
          "again.",
    null =>
      "Loom can’t tell if this was sent. Look in the chat before trying "
          "again.",
  };
}

/// How long a bot has to answer before the page says why it may not.
const _patience = Duration(seconds: 20);

/// One bridge: its bot's chat, and a button for each thing the bot can be
/// asked.
class BridgePage extends HookConsumerWidget {
  const new(this.roomId, {super.key});
  final String roomId;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final BridgeBotList? bots = watchBridgeBots(ref, session).value;
    final BridgeBot? bot = bots?.managed
        .where((b) => b.room.id == roomId)
        .firstOrNull;
    final List<Event> said = [
      for (final e
          in ref.watch(timelineProvider(session, roomId)).value ??
              const <Event>[])
        if (e.delivery != Delivery.system) e,
    ];
    // Who may join comes with the chat's other events.
    final (LoomSession, String) room = (session, roomId);
    ref.listen(
      timelineProvider(session, roomId),
      (_, _) => ref.invalidate(roomPowersProvider(room)),
    );
    // The command that just failed, and why: said on its own row.
    final ValueNotifier<({String command, String why})?> failed =
        useState<({String command, String why})?>(null);
    final ValueNotifier<String?> sending = useState<String?>(null);
    final DateTime? asked = switch (said.lastOrNull) {
      final Event e when e.delivery != Delivery.received => e.time,
      _ => null,
    };
    // The question that has waited too long for its answer.
    final ValueNotifier<DateTime?> waited = useState<DateTime?>(null);
    useEffect(() {
      if (asked == null) return null;
      final Duration left = _patience - clock.now().difference(asked);
      final timer = Timer(
        left.isNegative ? Duration.zero : left,
        () => waited.value = asked,
      );
      return timer.cancel;
    }, [asked]);

    // The chat was left, or someone else came into it, while this page was
    // open: nothing is offered.
    if (bot == null) {
      return Scaffold(
        appBar: AppBar(title: const Text("Bridges")),
        body: const SettingsNote(
          Symbols.link_off_rounded,
          "This is no longer a chat with the bot alone, so there is nothing "
          "to send it from here.",
        ),
      );
    }
    final Contact chat = bot.chat;
    final (
      :List<BridgeAction> actions,
      :List<String> bridged,
      :List<String> typed,
      :List<BridgeLogin>? logins,
      :bool more,
    ) = bridgeMenu([
      for (final e in said)
        // What anyone else wrote while they were in the chat is not the
        // bot's word.
        if (e.delivery != Delivery.received || e.sender == bot.id)
          (own: e.delivery != Delivery.received, body: e.body),
    ]);
    void open() => openChat(c, chat, room: roomId);

    Future<String?> send(String command) =>
        sendToBot(ref, session, bot, command);

    Future<bool> agreed(BridgeAction action, String command) async =>
        !action.confirm ||
        await c.confirm(
          title: "${action.title}?",
          action: "Send",
          subject: Text(
            // The bot may have chosen the chat's name, never its own ID.
            "Sends “$command” to ${chat.name}, ${shownId(bot.id)}. It may "
            "take effect at once.",
          ),
        );
    Future<void> run(BridgeAction action) async {
      if (sending.value != null) return;
      failed.value = null;
      if (action.parameters.isNotEmpty) {
        final bool? sent = await showLoomDialog<bool>(
          context: c,
          builder: (_) => _CommandForm(
            action: action,
            bot: bot.id,
            encrypted: bot.room.encrypted,
            logins: logins ?? const [],
            send: (command) async =>
                await agreed(action, command) ? await send(command) : "",
          ),
        );
        if ((sent ?? false) && c.mounted) open();
        return;
      }
      if (!await agreed(action, action.command) || !c.mounted) return;
      sending.value = action.command;
      final String? why = await send(action.command);
      if (!c.mounted) return;
      sending.value = null;
      if (why != null) {
        failed.value = (command: action.command, why: why);
        return;
      }
      // The chat opens on the message, so the bot's answer, a QR code or a
      // question, is read and answered there.
      open();
    }

    String detail(BridgeAction a) {
      if (sending.value == a.command) return "Sending…";
      if (failed.value case final f? when f.command == a.command) return f.why;
      final does = a.parameters.isEmpty
          ? "Sends “${a.command}”."
          : "Asks for ${_named(a.parameters)}, then sends “${a.command}” "
                "with it.";
      return [does, ?a.note].join(" ");
    }

    Widget grows(Widget? child) => AnimatedSize(
      duration: c.motion,
      curve: Curves.easeInOutCubicEmphasized,
      alignment: Alignment.topCenter,
      child: child ?? const SizedBox(width: double.infinity),
    );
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
                    "${shownId(bot.id)}, in the "
                    "${bot.room.encrypted ? "encrypted" : "unencrypted"} chat "
                    "“${bot.room.name}”. Everything sent from here shows "
                    "there. Any other command can be typed in the chat.",
                leading: Avatar(chat, size: 40),
                onTap: open,
              ),
            ]),
            if (!bot.room.encrypted)
              const SettingsNote(
                Symbols.no_encryption_rounded,
                "This chat isn’t encrypted. The servers it passes through "
                "can read what you send the bot, sign-in codes included.",
              ),
            grows(
              opensToOthers(ref.watch(roomPowersProvider(room)).value)
                  ? const SettingsNote(
                      Symbols.lock_open_rounded,
                      "People can join this chat without an invite. Whoever "
                      "does can read what you type there and what the bot "
                      "answers from then on.",
                    )
                  : null,
            ),
            grows(
              asked != null && waited.value == asked && bot.room.encrypted
                  ? const SettingsNote(
                      Symbols.hourglass_disabled_rounded,
                      "No answer yet. This chat is encrypted, and the bridge "
                      "may not support encryption. Loom keeps it encrypted: "
                      "turn encryption on in the bridge’s own settings, or "
                      "check that the bridge is running.",
                    )
                  : null,
            ),
            // The list follows the bot's own help reply. It arrives while
            // the chat is open on top; when it does not, the rows trade
            // places in one move.
            grows(
              SettingsGroup("Ask the bot", [
                for (final action in actions)
                  SettingsRow(
                    key: ValueKey(action.command),
                    action.title,
                    detail: detail(action),
                    onTap: () => unawaited(run(action)),
                  ),
              ]),
            ),
            if (more)
              SettingsGroup(null, [
                SettingsRow(
                  "More commands in the chat",
                  detail: "The bot lists more than fits here.",
                  leading: const Icon(Symbols.more_horiz_rounded),
                  onTap: open,
                ),
              ]),
            const SettingsNote(
              Symbols.info_rounded,
              "Each button sends its command to the bridge's Matrix bot and "
              "opens the chat on the answer. “Show all commands” asks the "
              "bot what else it can do, and its answer fills this list.",
            ),
            // The notes open with the list the same help reply fills.
            grows(
              bridged.isEmpty
                  ? null
                  : SettingsNote(
                      Symbols.forum_rounded,
                      "These act on the chat they are sent in, so type them "
                      "in the bridged chat you mean: ${bridged.join(", ")}.",
                    ),
            ),
            grows(
              typed.isEmpty
                  ? null
                  : SettingsNote(
                      Symbols.keyboard_rounded,
                      "These have no button and are typed in the bot chat: "
                      "${typed.join(", ")}.",
                    ),
            ),
            if (bot.added)
              SettingsGroup(null, [
                SettingsRow(
                  "Remove from Bridges",
                  detail: "You added this bot yourself. Its chat stays.",
                  leading: const Icon(Symbols.link_off_rounded),
                  onTap: () async {
                    if (await _remove(c, ref, roomId, bot.id) && c.mounted) {
                      Navigator.pop(c);
                    }
                  },
                ),
              ]),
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

/// What a command's form asks for: "identifier, and login ID if you like".
String _named(List<BridgeParameter> parameters) {
  final String needed = [
    for (final p in parameters)
      if (p.required) p.name,
  ].join(" and ");
  final String free = [
    for (final p in parameters)
      if (!p.required) p.name,
  ].join(" and ");
  return free.isEmpty ? needed : "$needed, and $free if you like";
}

/// Asks for what a command needs typed after it, and shows the whole message
/// before it is sent. What is typed lives in this form alone: it is no draft,
/// the keyboard is told not to learn it, and it is gone when the form closes.
class _CommandForm extends HookWidget {
  const new({
    required this.action,
    required this.bot,
    required this.encrypted,
    required this.logins,
    required this.send,
  });
  final BridgeAction action;

  /// The Matrix ID everything typed here goes to.
  final String bot;

  /// Whether the chat it goes to is.
  final bool encrypted;

  /// What the bot listed, offered for a login's ID.
  final List<BridgeLogin> logins;

  /// Sends the message; null once sent, else what to say. Nothing to say
  /// means the person changed their mind.
  final Future<String?> Function(String command) send;

  @override
  Widget build(BuildContext c) {
    final List<TextEditingController> fields = useMemoized(
      () => [for (final _ in action.parameters) TextEditingController()],
      [action],
    );
    useEffect(
      () => () {
        for (final f in fields) {
          f.dispose();
        }
      },
      [fields],
    );
    final Listenable all = useMemoized(() => Listenable.merge(fields), [
      fields,
    ]);
    ({String? message, BridgeInputProblem? problem}) read() =>
        commandLine(action, [for (final f in fields) f.text]);
    final ({String? message, BridgeInputProblem? problem}) line =
        useListenableSelector(all, read);
    final ValueNotifier<bool> busy = useState(false);
    final ValueNotifier<String?> failed = useState<String?>(null);
    final String? message = line.message;
    Future<void> submit() async {
      // Enter can come before what was just pasted is drawn.
      final String? message = read().message;
      if (message == null || busy.value) return;
      busy.value = true;
      failed.value = null;
      final String? why = await send(message);
      if (!c.mounted) return;
      busy.value = false;
      if (why == null) {
        Navigator.pop(c, true);
      } else if (why.isNotEmpty) {
        failed.value = why;
      }
    }

    bool picks(BridgeParameter p) => p.login && logins.isNotEmpty;
    final int first = action.parameters.indexWhere((p) => !picks(p));
    Widget field(int i, BridgeParameter p) {
      if (picks(p)) {
        return ListenableBuilder(
          listenable: fields[i],
          builder: (_, _) => RadioGroup<String>(
            groupValue: fields[i].text,
            onChanged: (v) => fields[i].text = v ?? "",
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(p.name, style: Theme.of(c).textTheme.labelLarge),
                if (!p.required)
                  const RadioListTile<String>(
                    value: "",
                    contentPadding: EdgeInsets.zero,
                    title: Text("Leave it to the bridge"),
                  ),
                for (final login in logins)
                  RadioListTile<String>(
                    value: login.id,
                    contentPadding: EdgeInsets.zero,
                    title: Text(login.name),
                    subtitle: Text(login.id),
                  ),
              ],
            ),
          ),
        );
      }
      return TextField(
        key: ValueKey(i),
        controller: fields[i],
        autofocus: i == first,
        autocorrect: false,
        enableSuggestions: false,
        enableIMEPersonalizedLearning: false,
        smartDashesType: SmartDashesType.disabled,
        smartQuotesType: SmartQuotesType.disabled,
        textInputAction: i == action.parameters.length - 1
            ? TextInputAction.send
            : TextInputAction.next,
        onSubmitted: i == action.parameters.length - 1
            ? (_) => unawaited(submit())
            : null,
        decoration: InputDecoration(
          labelText: p.required ? p.name : "${p.name} (optional)",
        ),
      );
    }

    final ColorScheme s = Theme.of(c).colorScheme;
    final form = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LoomDialogHeader(title: action.title),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 16,
              children: [
                // The title and the fields are the bot's words, so who is
                // asking is said beside them.
                Text(
                  "Goes to ${shownId(bot)}, which named these fields.",
                  style: type(13.5, FontWeight.w400, s.onSurfaceVariant),
                ),
                if (!encrypted)
                  Text(
                    "This chat isn’t encrypted.",
                    style: type(13.5, FontWeight.w600, s.onSurface),
                  ),
                Text(
                  "What you type stays in the chat’s history.",
                  style: type(13.5, FontWeight.w400, s.onSurfaceVariant),
                ),
                for (final (i, p) in action.parameters.indexed) field(i, p),
                Text(
                  failed.value ??
                      switch (line.problem) {
                        BridgeInputProblem.missing =>
                          "Sends “${action.command}” with what you type here.",
                        BridgeInputProblem.unseen =>
                          "Take out line breaks and hidden characters.",
                        BridgeInputProblem.spaces =>
                          "Only the last field can have spaces in it.",
                        BridgeInputProblem.order =>
                          "Fill in the fields in order: the bot goes by "
                              "their place.",
                        null => "Sends “$message”.",
                      },
                  style: type(
                    13.5,
                    FontWeight.w400,
                    failed.value == null ? s.onSurfaceVariant : s.error,
                  ),
                ),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: FilledButton(
                    onPressed: message == null || busy.value
                        ? null
                        : () => unawaited(submit()),
                    child: Text(busy.value ? "Sending…" : "Send"),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
    // Closed while sending, it would take the answer with it.
    return PopScope(canPop: !busy.value, child: form);
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<BridgeAction>("action", action))
      ..add(StringProperty("bot", bot))
      ..add(FlagProperty("encrypted", value: encrypted, ifTrue: "encrypted"))
      ..add(IterableProperty<BridgeLogin>("logins", logins))
      ..add(
        ObjectFlagProperty<Future<String?> Function(String)>.has("send", send),
      );
  }
}
