import "dart:async";

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/confirm_dialog.dart";
import "../../../components/unfold.dart";
import "../../people/application/people.dart";
import "../../session/domain/session.dart";
import "../application/room_move.dart";
import "open_chat.dart";

/// The strip under a chat's header that says its room was upgraded (#246):
/// the chat carries on in a new room, which a tap opens, joining it first if
/// this account has not. Nothing is joined until that tap.
///
/// Where a chat went is the word of whoever upgraded it. The tap goes
/// straight there only when the new room, which this account is already in,
/// says it replaced this one; otherwise it first says that this is another
/// room, and which. What is joined is the room that was agreed to: when the
/// chat has been pointed at another since, that one is named and asked about
/// in turn. The old chat keeps its place in the list with its
/// history, so this strip stays as the way on from it.
class MovedBanner extends HookConsumerWidget {
  const new({required this.session, required this.rooms, super.key});
  final LoomSession session;

  /// The rooms on screen. The first that has moved is the one shown.
  final List<String> rooms;

  static const double height = 56;

  /// How long a tap waits for the new room to show up among the chats.
  static const _arrival = Duration(seconds: 15);

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    ({String room, RoomMove to})? now;
    for (final String room in rooms) {
      final RoomMove? to = ref.watch(roomMoveProvider((session, room))).value;
      if (to != null) {
        now = (room: room, to: to);
        break;
      }
    }
    // What it showed stays drawn while it folds away.
    final ObjectRef<({String room, RoomMove to})?> kept =
        useRef<({String room, RoomMove to})?>(null);
    if (now != null) kept.value = now;
    final ({String room, RoomMove to})? shown = kept.value;
    final ValueNotifier<bool> busy = useState(false);
    final ValueNotifier<bool> failed = useState(false);

    /// The new room's chat, once the chat list has it.
    Future<Contact?> arrived(String roomId) {
      Contact? find(Iterable<Contact> all) =>
          all.where((p) => p.routes.any((r) => r.roomId == roomId)).firstOrNull;
      final found = Completer<Contact?>();
      final ProviderSubscription<IList<Contact>> sub = ref.listenManual(
        contactsProvider(session),
        (_, all) {
          final Contact? p = find(all);
          if (p != null && !found.isCompleted) found.complete(p);
        },
        fireImmediately: true,
      );
      return found.future
          .timeout(_arrival, onTimeout: () => null)
          .whenComplete(sub.close);
    }

    /// Names the room [to] and asks whether to go there. [changed] says that
    /// it is not the one the user was asked about before.
    Future<bool> agreed(RoomMove to, {bool changed = false}) => c.confirm(
      title: to.joined ? "Open the other chat?" : "Join the new chat?",
      action: to.joined ? "Open" : "Join",
      destructive: false,
      subject: Text(
        to.successor,
        style: type(15, FontWeight.w600, Theme.of(c).colorScheme.onSurface),
      ),
      network: Network.matrix,
      note: changed
          ? "This chat now points to this room, not the one you agreed to. "
                "Nothing was joined."
          : "This is a different room, and it may have other people in it. "
                "This chat's settings and history stay here.",
    );

    Future<void> follow() async {
      final from = shown;
      final Object control = session;
      if (from == null || busy.value || control is! RoomControl) return;
      if (!from.to.linked && !await agreed(from.to)) return;
      if (!c.mounted || busy.value) return;
      busy.value = true;
      failed.value = false;
      try {
        RoomMove at = from.to;
        while (!at.joined) {
          try {
            await control.joinSuccessor(
              roomId: from.room,
              confirmed: at.successor,
            );
            break;
          } on SuccessorChanged catch (e) {
            // Not the room just agreed to, so asked about even when it says
            // that it replaced this one.
            if (!c.mounted) return;
            busy.value = false;
            if (!await agreed(e.to, changed: true) || !c.mounted) return;
            busy.value = true;
            at = e.to;
          }
        }
        final String to = at.successor;
        final Contact? chat = await arrived(to);
        if (!c.mounted) return;
        if (chat == null) {
          failed.value = true;
        } else {
          openChat(c, session, chat, room: to, replace: true);
        }
      } on Object {
        if (c.mounted) failed.value = true;
      } finally {
        if (c.mounted) busy.value = false;
      }
    }

    return Unfold(
      open: now != null,
      child: shown == null
          ? const SizedBox(height: height)
          : _Strip(
              joined: shown.to.joined,
              linked: shown.to.linked,
              busy: busy.value,
              failed: failed.value,
              onTap: follow,
            ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(IterableProperty<String>("rooms", rooms));
  }
}

class _Strip extends StatelessWidget {
  const new({
    required this.joined,
    required this.linked,
    required this.busy,
    required this.failed,
    required this.onTap,
  });
  final bool joined;

  /// The new room says that it replaced this one.
  final bool linked;
  final bool busy;
  final bool failed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext c) {
    final ColorScheme s = Theme.of(c).colorScheme;
    final line = failed
        ? (joined
              ? "Could not open the new chat. Try again."
              : "Could not join the new chat. Try again.")
        : linked
        ? "It carries on in a new chat."
        : joined
        ? "It points to another of your chats."
        : "Join the new chat to carry on.";
    final action = joined ? "Open" : "Join";
    return Material(
      color: s.surfaceContainer,
      child: SizedBox(
        height: MovedBanner.height,
        child: Padding(
          padding: const EdgeInsetsDirectional.only(start: 16, end: 12),
          child: Row(
            children: [
              Icon(Symbols.forward_rounded, size: 20, color: s.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      "This chat has moved",
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: type(12, FontWeight.w600, s.primary),
                    ),
                    const SizedBox(height: 2),
                    AnimatedSwitcher(
                      duration: c.motion,
                      switchInCurve: Unfold.curve,
                      switchOutCurve: Unfold.curve.flipped,
                      layoutBuilder: (current, previous) => Stack(
                        alignment: AlignmentDirectional.centerStart,
                        children: [...previous, ?current],
                      ),
                      child: Text(
                        line,
                        key: ValueKey(line),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: type(
                          14,
                          FontWeight.w400,
                          failed ? s.error : s.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Semantics(
                liveRegion: busy,
                label: busy ? (joined ? "Opening" : "Joining") : null,
                child: FilledButton.tonal(
                  // Taps while it works are dropped by the banner; the
                  // button keeps its look and its width.
                  onPressed: onTap,
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      AnimatedOpacity(
                        opacity: busy ? 0 : 1,
                        duration: c.motion,
                        curve: Unfold.curve,
                        child: Text(action),
                      ),
                      // Fades out before it goes, as the label fades in.
                      AnimatedSwitcher(
                        duration: c.motion,
                        switchInCurve: Unfold.curve,
                        switchOutCurve: Unfold.curve.flipped,
                        child: busy
                            ? SizedBox.square(
                                key: const ValueKey("working"),
                                dimension: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: s.onSecondaryContainer,
                                ),
                              )
                            : const SizedBox.shrink(key: ValueKey("idle")),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(FlagProperty("joined", value: joined, ifTrue: "joined"))
      ..add(FlagProperty("linked", value: linked, ifTrue: "linked"))
      ..add(FlagProperty("busy", value: busy, ifTrue: "busy"))
      ..add(FlagProperty("failed", value: failed, ifTrue: "failed"))
      ..add(ObjectFlagProperty<VoidCallback>.has("onTap", onTap));
  }
}
