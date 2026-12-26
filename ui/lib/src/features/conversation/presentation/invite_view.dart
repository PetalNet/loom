import "dart:async";

import "package:flutter/foundation.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../components/rounded_menu_item.dart";
import "../../../shared/shown_id.dart";
import "../../../shared/untrusted_text.dart";
import "../../people/application/ignored.dart";
import "../../people/domain/people_book.dart" show invitedTo, inviterName;
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "answer_view.dart";

/// What the chat screen shows for an invite nobody has answered (#242).
///
/// The room's name is the inviter's word, so the screen is headed by who
/// sent it, by full Matrix ID, and the name is only quoted. Nothing of the
/// room is loaded, not even a photo, and there is nothing to send, pin, mute
/// or archive: only Accept and Decline,
/// where the message bar would be, and Ignore in the menu. Loom never
/// accepts by itself, and an invite that does not say who sent it can only be
/// declined. Accepting turns this same screen into the chat.
///
/// A request to join that this account made and nobody has answered is shown
/// the same way, by the room's full ID, and can only be cancelled.
class InviteView extends HookConsumerWidget {
  const new({
    required this.tag,
    required this.room,
    required this.onGone,
    this.open = true,
    super.key,
  });

  /// The hero tag the invite's row in the list has too.
  final String tag;

  /// The invite, as the room list has it.
  final RoomSummary room;

  /// Whether it still waits for an answer. A request to join that was turned
  /// down stays on screen and says so.
  final bool open;

  /// The invite was declined, or was to a space, which is no chat: there is
  /// no screen to stay on.
  final VoidCallback onGone;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    // The answer on its way, and the one that failed last.
    final ValueNotifier<_Answer?> sending = useState<_Answer?>(null);
    final ValueNotifier<_Answer?> failed = useState<_Answer?>(null);
    final RoomInvites? invites = session is RoomInvites
        ? session as RoomInvites
        : null;
    final RoomSummary(id: String roomId, :String? inviter, :bool isSpace) =
        room;
    final place = isSpace ? "space" : "chat";

    Future<void> answer(_Answer a) async {
      if (sending.value != null) return;
      sending.value = a;
      failed.value = null;
      try {
        switch (a) {
          case _Answer.accept:
            // The screen becomes the chat when the room list says so.
            await invites!.acceptInvite(roomId: roomId);
            if (isSpace) onGone();
          case _Answer.decline:
            await invites!.declineInvite(roomId: roomId);
            onGone();
          case _Answer.ignore:
            await session.setIgnored(userId: inviter!, on: true);
            await invites!.declineInvite(roomId: roomId);
            onGone();
          case _Answer.withdraw:
            await (session as RoomJoiner).withdrawRequest(roomId: roomId);
            onGone();
        }
      } on Object {
        if (!c.mounted) return;
        sending.value = null;
        failed.value = a;
      }
    }

    final Widget mark = Hero(tag: tag, child: const InviteMark(size: 44));
    if (room.asked) {
      final String name = plainName(room.name);
      final called = name.isEmpty ? "" : " called “$name”";
      return AnswerView(
        heading: "Request to join",
        mark: mark,
        icon: Symbols.hourglass_empty_rounded,
        // By its ID: what it is called is its own word.
        title: shownId(roomId),
        line: open || sending.value != null
            ? "You asked to join a $place$called.\n"
                  "Waiting for someone there to answer. Nothing from it is "
                  "loaded until you are in."
            : "You asked to join a $place$called.\n"
                  "This request is no longer open.",
        failed: failed.value == null
            ? null
            : "Couldn't cancel. Check the connection and try again.",
        buttons: [
          if (open && session is RoomJoiner)
            FilledButton.tonalIcon(
              onPressed: () => unawaited(answer(_Answer.withdraw)),
              icon: AnswerView.busyMark(
                Symbols.close_rounded,
                busy: sending.value == _Answer.withdraw,
              ),
              label: const Text("Cancel request"),
              style: AnswerView.buttonStyle,
            ),
        ],
      );
    }
    return AnswerView(
      heading: isSpace ? "Space invite" : "Chat invite",
      mark: mark,
      // Only what an invite can take: ignoring whoever sent it.
      menu: invites == null || inviter == null
          ? null
          : PopupMenuButton<_Answer>(
              tooltip: "More options",
              icon: const Icon(Symbols.more_vert_rounded),
              onSelected: (_) async {
                if (!await c.confirmIgnore(inviterName(room))) return;
                await answer(_Answer.ignore);
              },
              itemBuilder: (_) => [
                RoundedMenuItem.icon(
                  Symbols.block_rounded,
                  "Ignore sender",
                  value: _Answer.ignore,
                  danger: true,
                  first: true,
                  last: true,
                ),
              ],
            ),
      icon: Symbols.mail_rounded,
      // In full and never cut short: the server part is what tells one
      // sender from another.
      title: inviterName(room),
      line: inviter == null
          ? "${invitedTo(room)}.\n"
                "Loom can't tell who sent this, so it can "
                "only be declined."
          : "${invitedTo(room)}.\n"
                "Whoever sent it chose what it is called. "
                "Nothing from this $place is loaded until "
                "you accept."
                "${isSpace ? " Accepting joins none of its chats." : ""}",
      failed: switch (failed.value) {
        null => null,
        _Answer.accept =>
          "Couldn't accept. Check the connection and try again.",
        _ => "Couldn't decline. Check the connection and try again.",
      },
      buttons: [
        if (invites != null)
          FilledButton.tonalIcon(
            onPressed: () => unawaited(answer(_Answer.decline)),
            icon: AnswerView.busyMark(
              Symbols.close_rounded,
              busy:
                  sending.value == _Answer.decline ||
                  sending.value == _Answer.ignore,
            ),
            label: const Text("Decline"),
            style: AnswerView.buttonStyle,
          ),
        // Never blind: only an invite that says who sent it.
        if (invites != null && inviter != null)
          FilledButton.icon(
            onPressed: () => unawaited(answer(_Answer.accept)),
            icon: AnswerView.busyMark(
              Symbols.check_rounded,
              busy: sending.value == _Answer.accept,
            ),
            label: const Text("Accept"),
            style: AnswerView.buttonStyle,
          ),
      ],
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("tag", tag))
      ..add(DiagnosticsProperty<RoomSummary>("room", room))
      ..add(FlagProperty("open", value: open, ifFalse: "no longer open"))
      ..add(ObjectFlagProperty<VoidCallback>.has("onGone", onGone));
  }
}

enum _Answer { accept, decline, ignore, withdraw }

/// Stands where a chat's photo would be for an invite: never a photo, a
/// letter or a network's mark, which would all be the inviter's to choose.
class InviteMark extends StatelessWidget {
  const new({required this.size, super.key});
  final double size;

  @override
  Widget build(BuildContext c) {
    final ColorScheme cs = Theme.of(c).colorScheme;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        shape: BoxShape.circle,
      ),
      child: Icon(
        Symbols.mail_rounded,
        size: size * .5,
        color: cs.onSurfaceVariant,
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DoubleProperty("size", size));
  }
}
