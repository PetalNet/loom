import "dart:async";
import "dart:math" as math;

import "package:flutter/foundation.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/unfold.dart";
import "../../../shared/shown_id.dart";
import "../../session/domain/session.dart";
import "../application/pins.dart";
import "pinned_banner.dart" as prefix0;

/// A pinned message and the room it is pinned in.
typedef RoomPin = ({String room, PinnedMessage message});

/// Who a pinned message is from, as the banner names them.
String pinSender(PinnedMessage m) =>
    m.isOwn ? "You" : m.senderName ?? shownLocalpart(m.sender);

/// The pinned messages of the rooms a chat shows, oldest message first.
List<RoomPin> pinsOf(WidgetRef ref, LoomSession session, List<String> rooms) =>
    [
      for (final room in rooms)
        for (final message
            in ref.watch(roomPinsProvider((session, room))).value?.messages ??
                const <PinnedMessage>[])
          (room: room, message: message),
    ]..sort((a, b) => a.message.ts.compareTo(b.message.ts));

/// The strip under a chat's header that shows its pinned messages (#247),
/// one at a time and the newest first. A tap goes to the message shown and
/// brings up the one pinned before it. It unfolds when the first message is
/// pinned and folds away with the last.
class PinnedBanner extends HookConsumerWidget {
  const new({
    required this.session,
    required this.rooms,
    required this.onOpen,
    required this.seeking,
    super.key,
  });
  final LoomSession session;

  /// The rooms on screen, whose pins this shows.
  final List<String> rooms;

  /// Brings the message into view.
  final Future<void> Function(RoomPin pin) onOpen;

  /// The message tapped is being loaded from further back in the chat.
  final bool seeking;

  static const double height = 56;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final List<prefix0.RoomPin> now = pinsOf(ref, session, rooms);
    // What it showed stays drawn while it folds away.
    final ObjectRef<List<prefix0.RoomPin>> kept = useRef(const <RoomPin>[]);
    if (now.isNotEmpty) kept.value = now;
    final List<prefix0.RoomPin> pins = kept.value;
    // The message shown, by ID: pinning or unpinning another keeps it.
    final ValueNotifier<String?> shown = useState<String?>(null);
    final int found = pins.indexWhere((p) => p.message.eventId == shown.value);
    final int at = found < 0 ? pins.length - 1 : found;
    // Cycling goes to older messages, which come in from above.
    final ObjectRef<bool> older = useRef(true);
    return Unfold(
      open: now.isNotEmpty,
      child: pins.isEmpty
          ? const SizedBox(height: height)
          : _Strip(
              pin: pins[at],
              at: at,
              count: pins.length,
              older: older.value,
              seeking: seeking,
              onTap: () {
                final prefix0.RoomPin pin = pins[at];
                older.value = at > 0;
                shown.value =
                    pins[(at - 1 + pins.length) % pins.length].message.eventId;
                unawaited(onOpen(pin));
              },
            ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(IterableProperty<String>("rooms", rooms))
      ..add(
        ObjectFlagProperty<Future<void> Function(RoomPin)>.has(
          "onOpen",
          onOpen,
        ),
      )
      ..add(FlagProperty("seeking", value: seeking, ifTrue: "seeking"));
  }
}

class _Strip extends StatelessWidget {
  const new({
    required this.pin,
    required this.at,
    required this.count,
    required this.older,
    required this.seeking,
    required this.onTap,
  });
  final RoomPin pin;
  final int at;
  final int count;
  final bool older;
  final bool seeking;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext c) {
    final ColorScheme s = Theme.of(c).colorScheme;
    final PinnedMessage m = pin.message;
    final title = count > 1
        ? "Pinned message ${at + 1} of $count"
        : "Pinned message";
    final line = "${pinSender(m)}: ${m.body}";
    return Semantics(
      container: true,
      button: true,
      label: "$title. $line",
      hint: "Go to message",
      excludeSemantics: true,
      child: Material(
        color: s.surfaceContainer,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            height: PinnedBanner.height,
            child: Padding(
              padding: const EdgeInsetsDirectional.only(start: 16, end: 16),
              child: Row(
                children: [
                  _Ticks(at: at, count: count),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ClipRect(
                      child: AnimatedSwitcher(
                        duration: c.motion,
                        switchInCurve: Unfold.curve,
                        switchOutCurve: Unfold.curve.flipped,
                        layoutBuilder: (current, previous) => Stack(
                          alignment: AlignmentDirectional.centerStart,
                          children: [...previous, ?current],
                        ),
                        // The one leaving goes the way the one arriving
                        // came from, so the pair moves as one.
                        transitionBuilder: (child, a) {
                          final arriving = child.key == ValueKey(m.eventId);
                          final from = Offset(
                            0,
                            (older ? -1 : 1) * (arriving ? .5 : -.5),
                          );
                          return FadeTransition(
                            opacity: a,
                            child: SlideTransition(
                              position: Tween(
                                begin: from,
                                end: Offset.zero,
                              ).animate(a),
                              child: child,
                            ),
                          );
                        },
                        child: Column(
                          key: ValueKey(m.eventId),
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: type(12, FontWeight.w600, s.primary),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              line,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: type(14, FontWeight.w400, s.onSurface),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox.square(
                    dimension: 24,
                    child: AnimatedSwitcher(
                      duration: c.motion,
                      child: seeking
                          ? Padding(
                              key: const ValueKey("seeking"),
                              padding: const EdgeInsets.all(3),
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: s.onSurfaceVariant,
                              ),
                            )
                          : Icon(
                              Symbols.keep_rounded,
                              key: const ValueKey("pin"),
                              size: 20,
                              color: s.onSurfaceVariant,
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<RoomPin>("pin", pin))
      ..add(IntProperty("at", at))
      ..add(IntProperty("count", count))
      ..add(FlagProperty("older", value: older, ifTrue: "older"))
      ..add(FlagProperty("seeking", value: seeking, ifTrue: "seeking"))
      ..add(ObjectFlagProperty<VoidCallback>.has("onTap", onTap));
  }
}

/// One mark per pinned message, oldest at the top, with the one shown lit.
/// Past [_most] messages the marks stand for stretches of the list.
class _Ticks extends StatelessWidget {
  const new({required this.at, required this.count});
  final int at;
  final int count;

  static const _most = 5;

  @override
  Widget build(BuildContext c) {
    final ColorScheme s = Theme.of(c).colorScheme;
    final int marks = math.min(count, _most);
    final int lit = count <= _most
        ? at
        : (at * (_most - 1) / (count - 1)).round();
    return SizedBox(
      width: 3,
      height: 36,
      child: Column(
        children: [
          for (var i = 0; i < marks; i++) ...[
            if (i > 0) const SizedBox(height: 2),
            Expanded(
              child: AnimatedContainer(
                duration: c.motion,
                curve: Unfold.curve,
                decoration: BoxDecoration(
                  color: i == lit ? s.primary : s.outlineVariant,
                  borderRadius: BorderRadius.circular(1.5),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(IntProperty("at", at))
      ..add(IntProperty("count", count));
  }
}
