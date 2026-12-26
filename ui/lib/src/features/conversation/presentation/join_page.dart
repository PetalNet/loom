import "dart:async";

import "package:flutter/foundation.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../shared/untrusted_text.dart";
import "../../networks/registry.dart";
import "../../people/application/new_chat.dart";
import "../../people/domain/room_address.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "answer_view.dart";

/// A room's chat, as the inbox has it, and the room of it to show.
typedef RoomChat = ({Contact contact, String room});

/// The chat of the room a typed or tapped [link] leads to (#260). One this
/// account has, whether joined, invited to or asked to join, is the answer
/// at once; any other is asked about first on [JoinPage]. Null when the
/// person left it at that.
Future<RoomChat?> chatOfLink(
  BuildContext c,
  LoomSession session,
  RoomLink link,
) async {
  final ProviderContainer scope = ProviderScope.containerOf(c, listen: false);
  final RoomSummary? here = scope
      .read(roomMapProvider(session))
      .value?[link.address];
  if (here != null && !(here.isSpace && !here.invite)) {
    final Contact? contact = await contactOfRoom(
      scope,
      session,
      here.id,
      patience: const Duration(seconds: 2),
    );
    if (contact != null) return (contact: contact, room: here.id);
  }
  if (!c.mounted || !identical(scope.read(currentSessionProvider), session)) {
    return null;
  }
  return await c.openPage<RoomChat>(
    JoinPage(link: link),
    screen: Screen("join", {link.address}),
  );
}

/// Asks whether to join the room an address leads to, or to ask for a place
/// in it when that is how it lets people in (#242, #260).
///
/// The screen is headed by the address in full, exactly as it was typed or
/// linked: what the room calls itself is only quoted. Nothing is joined or
/// asked until the button is tapped, and what is joined then is the room the
/// address led to on this screen. A refusal is said here. Closes with the
/// room's chat once the inbox has it.
class JoinPage extends HookConsumerWidget {
  const new({required this.link, super.key});
  final RoomLink link;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    // The account the address was opened with is the one that joins.
    // ignore_keys: session
    final LoomSession opened = useMemoized(() => session, const []);
    final ValueNotifier<FoundRoom?> found = useState<FoundRoom?>(null);
    final ValueNotifier<bool> busy = useState(false);
    final ValueNotifier<String?> failed = useState<String?>(null);
    // Nothing more to try: there is no such room.
    final ValueNotifier<bool> over = useState(false);
    final TextEditingController reason = useTextEditingController();
    final RoomJoiner? joiner =
        opened is RoomJoiner && identical(opened, session)
        ? opened as RoomJoiner
        : null;

    /// Closes with the chat of [room], once the inbox has it.
    Future<bool> leaveFor(String room, {Duration? patience}) async {
      final ProviderContainer scope = ProviderScope.containerOf(
        c,
        listen: false,
      );
      final Contact? contact = await contactOfRoom(
        scope,
        opened,
        room,
        patience: patience ?? const Duration(seconds: 20),
      );
      if (contact == null || !c.mounted) return false;
      _close(c, (contact: contact, room: room));
      return true;
    }

    Future<void> look() async {
      if (joiner == null || busy.value) return;
      busy.value = true;
      failed.value = null;
      try {
        final FoundRoom room = await joiner.findRoom(
          address: link.address,
          via: link.via,
        );
        if (!c.mounted) return;
        final RoomSummary? here = ref
            .read(roomMapProvider(opened))
            .value?[room.roomId];
        // An alias can lead to a room this account already has.
        if (here != null && !(here.isSpace && !here.invite)) {
          if (await leaveFor(
            room.roomId,
            patience: const Duration(seconds: 2),
          )) {
            return;
          }
          if (!c.mounted) return;
        }
        if (here != null && here.isSpace && !here.invite) {
          over.value = true;
          failed.value = "You are already in this space.";
          return;
        }
        found.value = room;
      } on RoomRefused catch (e) {
        if (!c.mounted) return;
        over.value = e.why == JoinRefusal.notFound;
        failed.value = _whyNotFound(e.why);
      } on Object {
        if (!c.mounted) return;
        failed.value =
            "Couldn't look this up. Check the connection and try again.";
      } finally {
        if (c.mounted) busy.value = false;
      }
    }

    useEffect(() {
      unawaited(Future<void>.microtask(look));
      return null;
      // ignore_keys: look
    }, const []);

    final FoundRoom? room = found.value;
    final asks = room?.entry == RoomEntry.ask;
    final place = (room?.isSpace ?? false) ? "space" : "chat";

    Future<void> answer() async {
      if (room == null || joiner == null || busy.value) return;
      FocusScope.of(c).unfocus();
      busy.value = true;
      failed.value = null;
      try {
        if (asks) {
          final String why = reason.text.trim();
          await joiner.askToJoin(
            roomId: room.roomId,
            via: room.via,
            reason: why.isEmpty ? null : why,
          );
        } else {
          await joiner.joinRoom(roomId: room.roomId, via: room.via);
          // A space is no chat to open.
          if (room.isSpace) {
            if (c.mounted) _close(c, null);
            return;
          }
        }
        if (!c.mounted) return;
        if (!await leaveFor(room.roomId) && c.mounted) {
          over.value = true;
          failed.value = asks
              ? "Asked to join. The request will appear in Invites soon."
              : "Joined. The $place will appear in your chats soon.";
        }
      } on RoomRefused catch (e) {
        if (c.mounted) failed.value = _whyRefused(e.why, asks: asks);
      } on Object {
        if (c.mounted) {
          failed.value = asks
              ? "Couldn't ask. Check the connection and try again."
              : "Couldn't join. Check the connection and try again.";
        }
      } finally {
        if (c.mounted) busy.value = false;
      }
    }

    return AnswerView(
      heading: switch (room) {
        null => "Join by address",
        _ when asks => "Ask to join",
        _ => "Join $place",
      },
      icon: Symbols.tag_rounded,
      title: link.address,
      line: room != null
          ? _about(room, place)
          : busy.value
          ? "Looking for this chat."
          : "Nothing was joined.",
      field: asks && !over.value
          ? Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 12),
              child: TextField(
                controller: reason,
                maxLength: 200,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: "Reason (optional)",
                  helperText: "Everyone in the chat can read this.",
                  counterText: "",
                ),
              ),
            )
          : null,
      failed: failed.value,
      buttons: [
        if (joiner != null && !over.value)
          if (room == null)
            FilledButton.tonalIcon(
              onPressed: () => unawaited(look()),
              icon: AnswerView.busyMark(
                Symbols.search_rounded,
                busy: busy.value,
              ),
              label: Text(busy.value ? "Looking" : "Try again"),
              style: AnswerView.buttonStyle,
            )
          else if (room.entry != RoomEntry.inviteOnly)
            FilledButton.icon(
              onPressed: () => unawaited(answer()),
              icon: AnswerView.busyMark(
                asks ? Symbols.front_hand_rounded : Symbols.login_rounded,
                busy: busy.value,
              ),
              label: Text(asks ? "Ask to join" : "Join"),
              style: AnswerView.buttonStyle,
            ),
      ],
    );
  }

  /// Leaves this page and whatever was opened over it.
  static void _close(BuildContext c, RoomChat? to) {
    final ModalRoute<Object?>? page = ModalRoute.of(c);
    if (page == null || !page.isActive) return;
    Navigator.of(c)
      ..popUntil((r) => r == page)
      ..pop(to);
  }

  String _about(FoundRoom room, String place) {
    final String name = _quoted(room.name, 60);
    final String topic = _quoted(room.topic, 200);
    final asks = room.entry == RoomEntry.ask;
    return [
      if (name.isNotEmpty) "It calls itself $name.",
      if (topic.isNotEmpty) "It says it is about $topic.",
      if (link.via.isNotEmpty)
        "The link looks for it through ${link.via.join(", ")}.",
      switch (room.entry) {
        RoomEntry.inviteOnly => "It only takes people by invite.",
        RoomEntry.ask => "Someone in it has to let you in.",
        RoomEntry.join =>
          "Nothing is joined until you tap Join."
              "${room.isSpace ? " Joining it joins none of its chats." : ""}",
      },
      if (asks) "Nothing is sent until you tap Ask to join.",
    ].join("\n");
  }

  /// What a room says of itself, on one line and in quotation marks it can't
  /// close early.
  static String _quoted(String? text, int max) {
    final String plain = plainName(text ?? "", max: max);
    return plain.isEmpty
        ? ""
        : "“${plain.replaceAll(RegExp('["“”„‟«»]'), "'")}”";
  }

  static String _whyNotFound(JoinRefusal why) => switch (why) {
    JoinRefusal.notFound => "No chat was found at this address.",
    JoinRefusal.tooMany => "Too many tries. Wait a moment and try again.",
    JoinRefusal.forbidden ||
    JoinRefusal.unsupported => "Your server won't look up this address.",
  };

  static String _whyRefused(JoinRefusal why, {required bool asks}) =>
      switch (why) {
        JoinRefusal.notFound => "This chat can't be reached from your server.",
        JoinRefusal.forbidden =>
          asks
              ? "This chat doesn't take a request from you."
              : "This chat doesn't let you in without an invite.",
        JoinRefusal.tooMany => "Too many tries. Wait a moment and try again.",
        JoinRefusal.unsupported => "Your server can't join this kind of chat.",
      };

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<RoomLink>("link", link));
  }
}
