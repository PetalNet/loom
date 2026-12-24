import "dart:async";

import "package:flutter/foundation.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/empty_state.dart";
import "../../../components/rounded_menu_item.dart";
import "../../../components/unfold.dart";
import "../../people/application/ignored.dart";
import "../../people/domain/people_book.dart" show invitedTo, inviterName;
import "../../session/domain/session.dart";

/// What the chat screen shows for an invite nobody has answered (#242).
///
/// The room's name is the inviter's word, so the screen is headed by who
/// sent it, by full Matrix ID, and the name is only quoted. Nothing of the
/// room is loaded, not even a photo, and there is nothing to send, pin, mute
/// or archive: only Accept and Decline,
/// where the message bar would be, and Ignore in the menu. Loom never
/// accepts by itself, and an invite that does not say who sent it can only be
/// declined. Accepting turns this same screen into the chat.
class InviteView extends HookConsumerWidget {
  const new({
    required this.session,
    required this.tag,
    required this.room,
    required this.onGone,
    super.key,
  });
  final LoomSession session;

  /// The hero tag the invite's row in the list has too.
  final String tag;

  /// The invite, as the room list has it.
  final RoomSummary room;

  /// The invite was declined, or was to a space, which is no chat: there is
  /// no screen to stay on.
  final VoidCallback onGone;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    // The answer on its way, and the one that failed last.
    final ValueNotifier<_Answer?> sending = useState<_Answer?>(null);
    final ValueNotifier<_Answer?> failed = useState<_Answer?>(null);
    final RoomInvites? invites = session is RoomInvites
        ? session as RoomInvites
        : null;
    final ColorScheme colors = Theme.of(c).colorScheme;
    final RoomSummary(id: String roomId, :String? inviter, :bool isSpace) =
        room;
    final place = isSpace ? "space" : "chat";

    Future<void> answer(_Answer a) async {
      if (invites == null || sending.value != null) return;
      sending.value = a;
      failed.value = null;
      try {
        switch (a) {
          case _Answer.accept:
            // The screen becomes the chat when the room list says so.
            await invites.acceptInvite(roomId: roomId);
            if (isSpace) onGone();
          case _Answer.decline:
            await invites.declineInvite(roomId: roomId);
            onGone();
          case _Answer.ignore:
            await session.setIgnored(userId: inviter!, on: true);
            await invites.declineInvite(roomId: roomId);
            onGone();
        }
      } on Object {
        if (!c.mounted) return;
        sending.value = null;
        failed.value = a;
      }
    }

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 64,
        titleSpacing: 0,
        actions: [
          // Only what an invite can take: ignoring whoever sent it.
          if (invites != null && inviter != null)
            PopupMenuButton<_Answer>(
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
          const SizedBox(width: 4),
        ],
        title: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
          child: Row(
            children: [
              Hero(tag: tag, child: const InviteMark(size: 44)),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  isSpace ? "Space invite" : "Chat invite",
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: type(20),
                ),
              ),
            ],
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: LayoutBuilder(
                builder: (_, box) => SingleChildScrollView(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: box.maxHeight),
                    child: EmptyState(
                      Symbols.mail_rounded,
                      // In full and never cut short: the server part is
                      // what tells one sender from another.
                      inviterName(room),
                      inviter == null
                          ? "${invitedTo(room)}.\n"
                                "Loom can't tell who sent this, so it can "
                                "only be declined."
                          : "${invitedTo(room)}.\n"
                                "Whoever sent it chose what it is called. "
                                "Nothing from this $place is loaded until "
                                "you accept."
                                "${isSpace ? " Accepting joins none of its chats." : ""}",
                    ),
                  ),
                ),
              ),
            ),
            if (invites != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Unfold(
                      open: failed.value != null,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          failed.value == _Answer.accept
                              ? "Couldn't accept. Check the connection and "
                                    "try again."
                              : "Couldn't decline. Check the connection and "
                                    "try again.",
                          textAlign: TextAlign.center,
                          style: type(13, FontWeight.w400, colors.error),
                        ),
                      ),
                    ),
                    Row(
                      spacing: 8,
                      children: [
                        Expanded(
                          child: FilledButton.tonalIcon(
                            onPressed: () => unawaited(answer(_Answer.decline)),
                            icon: _mark(
                              Symbols.close_rounded,
                              busy:
                                  sending.value == _Answer.decline ||
                                  sending.value == _Answer.ignore,
                            ),
                            label: const Text("Decline"),
                            style: FilledButton.styleFrom(
                              minimumSize: const Size.fromHeight(48),
                            ),
                          ),
                        ),
                        // Never blind: only an invite that says who sent it.
                        if (inviter != null)
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: () =>
                                  unawaited(answer(_Answer.accept)),
                              icon: _mark(
                                Symbols.check_rounded,
                                busy: sending.value == _Answer.accept,
                              ),
                              label: const Text("Accept"),
                              style: FilledButton.styleFrom(
                                minimumSize: const Size.fromHeight(48),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// A button's icon, or its progress ring in the same 18 dp while its
  /// answer is on the way, so the label never moves.
  static Widget _mark(IconData icon, {required bool busy}) => SizedBox.square(
    dimension: 18,
    child: busy
        ? Builder(
            builder: (c) => CircularProgressIndicator(
              strokeWidth: 2,
              color: IconTheme.of(c).color,
            ),
          )
        : Icon(icon, size: 18),
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(StringProperty("tag", tag))
      ..add(DiagnosticsProperty<RoomSummary>("room", room))
      ..add(ObjectFlagProperty<VoidCallback>.has("onGone", onGone));
  }
}

enum _Answer { accept, decline, ignore }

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
