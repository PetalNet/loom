import "dart:async";

import "package:flutter/foundation.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/unfold.dart";
import "../../people/application/people.dart";
import "../../session/domain/session.dart";
import "../application/room_move.dart";
import "open_chat.dart";

/// The strip under a chat's header that says its room was upgraded (#246):
/// the chat carries on in a new room, which a tap opens, joining it first if
/// this account has not. Nothing is joined until that tap.
///
/// Once this account is in the new room the old one leaves the chat list, so
/// this is mostly seen before following an upgrade someone else made.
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
    for (final room in rooms) {
      final to = ref.watch(roomMoveProvider((session, room))).value;
      if (to != null) {
        now = (room: room, to: to);
        break;
      }
    }
    // What it showed stays drawn while it folds away.
    final kept = useRef<({String room, RoomMove to})?>(null);
    if (now != null) kept.value = now;
    final shown = kept.value;
    final busy = useState(false);
    final failed = useState(false);

    /// The new room's chat, once the chat list has it.
    Future<Contact?> arrived(String roomId) {
      Contact? find(Iterable<Contact> all) =>
          all.where((p) => p.routes.any((r) => r.roomId == roomId)).firstOrNull;
      final found = Completer<Contact?>();
      final sub = ref.listenManual(contactsProvider(session), (_, all) {
        final p = find(all);
        if (p != null && !found.isCompleted) found.complete(p);
      }, fireImmediately: true);
      return found.future
          .timeout(_arrival, onTimeout: () => null)
          .whenComplete(sub.close);
    }

    Future<void> follow() async {
      final from = shown;
      final Object control = session;
      if (from == null || busy.value || control is! RoomControl) return;
      busy.value = true;
      failed.value = false;
      try {
        final to = from.to.joined
            ? from.to.successor
            : await control.joinSuccessor(roomId: from.room);
        final chat = await arrived(to);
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
    required this.busy,
    required this.failed,
    required this.onTap,
  });
  final bool joined;
  final bool busy;
  final bool failed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext c) {
    final s = Theme.of(c).colorScheme;
    final line = failed
        ? (joined
              ? "Could not open the new chat. Try again."
              : "Could not join the new chat. Try again.")
        : joined
        ? "It carries on in a new chat."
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
      ..add(FlagProperty("busy", value: busy, ifTrue: "busy"))
      ..add(FlagProperty("failed", value: failed, ifTrue: "failed"))
      ..add(ObjectFlagProperty<VoidCallback>.has("onTap", onTap));
  }
}
