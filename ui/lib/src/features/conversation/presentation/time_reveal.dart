import "package:clock/clock.dart";
import "package:flutter/foundation.dart";
import "package:flutter/gestures.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/ago.dart";
import "../../session/domain/session.dart";

/// What became of a message you sent, for beside its time: "Sent",
/// "Delivered", or "Read" with when it was read, if the network says.
/// Null for a received message, and for one still sending or failed, which
/// says so under its bubble.
String? sentStatus(Event e, DateTime? read) => switch (e.delivery) {
  Delivery.received ||
  Delivery.queued ||
  Delivery.failed ||
  Delivery.system => null,
  _ when read != null => "Read ${clockTime(read)}",
  Delivery.read => "Read",
  Delivery.delivered => "Delivered",
  _ => "Sent",
};

/// Message times by swiping, as Beeper and Messages do (#400): a sideways
/// drag towards the start of the line slides every row over together and
/// brings each message's time in from the end edge; letting go slides them
/// back. A tap never shows a time, so a tap never moves the chat.
///
/// Touch drags it; a mouse reads the time beside the hover actions. A drag
/// that starts on one of your own bubbles is still the swipe to reply.
class TimeReveal extends StatefulWidget {
  const new({required this.child, this.onHeld, super.key});
  final Widget child;

  /// Told true when a finger lands on the timeline, and false once it lifts
  /// or another gesture (a scroll, a tap, the swipe to reply) takes it.
  final ValueChanged<bool>? onHeld;

  /// How far the rows slide, and how wide the column of times is.
  static const width = 64.0;

  /// How far the rows have slid: 0 at rest, [width] fully open. A fixed 0
  /// outside a chat.
  static ValueListenable<double> of(BuildContext c) =>
      c.dependOnInheritedWidgetOfExactType<_TimeRevealScope>()?.pull ?? _closed;

  static final _closed = ValueNotifier<double>(0);

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(
      ObjectFlagProperty<ValueChanged<bool>?>.has("onHeld", onHeld),
    );
  }

  @override
  State<TimeReveal> createState() => _TimeRevealState();
}

class _TimeRevealState extends State<TimeReveal>
    with SingleTickerProviderStateMixin {
  final _pull = ValueNotifier<double>(0);
  late final _back = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
  )..addListener(_tick);
  var _from = 0.0;

  void _tick() => _pull.value = _from * (1 - easeEnter.transform(_back.value));

  void _release() {
    widget.onHeld?.call(false);
    if (_pull.value == 0) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _pull.value = 0;
      return;
    }
    _from = _pull.value;
    _back.forward(from: 0);
  }

  @override
  void dispose() {
    _back.dispose();
    _pull.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) {
    // Towards the start of the line: leftwards, or rightwards in RTL.
    final sign = Directionality.of(c) == TextDirection.rtl ? 1.0 : -1.0;
    return _TimeRevealScope(
      pull: _pull,
      child: RawGestureDetector(
        behavior: HitTestBehavior.translucent,
        gestures: {
          _RevealDrag: GestureRecognizerFactoryWithHandlers<_RevealDrag>(
            _RevealDrag.new,
            (drag) {
              drag
                .._sign = sign
                ..gestureSettings = MediaQuery.gestureSettingsOf(c)
                ..supportedDevices = const {
                  PointerDeviceKind.touch,
                  PointerDeviceKind.stylus,
                  PointerDeviceKind.invertedStylus,
                }
                ..onlyAcceptDragOnThreshold = true
                ..onDown = (_) {
                  widget.onHeld?.call(true);
                }
                ..onStart = (_) {
                  _back.stop();
                }
                ..onUpdate = (d) {
                  _pull.value = (_pull.value + d.delta.dx * sign).clamp(
                    0.0,
                    TimeReveal.width,
                  );
                }
                ..onEnd = (_) {
                  _release();
                }
                ..onCancel = _release;
            },
          ),
        },
        child: widget.child,
      ),
    );
  }
}

class _TimeRevealScope extends InheritedWidget {
  const new({required this.pull, required super.child});
  final ValueListenable<double> pull;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<ValueListenable<double>>("pull", pull));
  }

  @override
  bool updateShouldNotify(_TimeRevealScope old) => pull != old.pull;
}

/// Only a drag towards the start of the line; the other way stays the swipe
/// to reply's and the page's.
class _RevealDrag extends HorizontalDragGestureRecognizer {
  late double _sign;

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind kind,
    double? slop,
  ) {
    if (!super.hasSufficientGlobalDistanceToAccept(kind, slop)) return false;
    if (globalDistanceMoved * _sign > 0) return true;
    resolve(GestureDisposition.rejected);
    return false;
  }
}

/// Slides one timeline row with the swipe. Every row listens to the same
/// value, so they move as one sheet; only the paint moves, never the layout.
class TimeShift extends StatelessWidget {
  const new({required this.child, super.key});
  final Widget child;

  @override
  Widget build(BuildContext c) {
    final ValueListenable<double> pull = TimeReveal.of(c);
    final sign = Directionality.of(c) == TextDirection.rtl ? 1.0 : -1.0;
    return AnimatedBuilder(
      animation: pull,
      child: child,
      builder: (_, child) => Transform.translate(
        offset: Offset(pull.value * sign, 0),
        child: child,
      ),
    );
  }
}

/// The time on [e]'s bubble: when it was written, with the day if that isn't
/// the day it was sent, which the divider above names (#461).
String writtenClock(Event e) => switch (e.written) {
  null => clockTime(e.time),
  final DateTime t when DateUtils.isSameDay(t, e.time) => clockTime(t),
  final DateTime t => "${dayLabel(t, clock.now())} ${clockTime(t)}",
};

/// A message's bubble with its time, and what became of one you sent,
/// waiting past the end edge of the chat, level with the bubble, where [TimeShift] brings it into view. Works the
/// same for text, photos and stacks: it only needs the row.
class TimeSlot extends StatelessWidget {
  const new({
    required this.time,
    required this.own,
    required this.child,
    this.status,
    this.edge = 16,
    super.key,
  });

  /// The clock time to show.
  final String time;

  /// What became of a message you sent ([sentStatus]), under its time.
  final String? status;
  final bool own;
  final Widget child;

  /// The timeline's side padding, which the time sits beyond.
  final double edge;

  /// Finds the time text in tests.
  static const Key label = ValueKey("message-time");

  /// Finds the status under the time in tests.
  static const Key statusLabel = ValueKey("message-status");

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("time", time))
      ..add(StringProperty("status", status))
      ..add(DiagnosticsProperty<bool>("own", own))
      ..add(DoubleProperty("edge", edge));
  }

  @override
  Widget build(BuildContext c) => SizedBox(
    width: double.infinity,
    child: Stack(
      clipBehavior: Clip.none,
      alignment: own
          ? AlignmentDirectional.centerEnd
          : AlignmentDirectional.centerStart,
      children: [
        child,
        PositionedDirectional(
          end: -(edge + TimeReveal.width),
          width: TimeReveal.width,
          top: 0,
          bottom: 0,
          // Scaled down to stay inside the column and a one-line bubble's
          // height at any text size.
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  time,
                  key: label,
                  maxLines: 1,
                  softWrap: false,
                  style: type(12, FontWeight.w500, c.muted).merge(figures),
                ),
                if (status case final status?)
                  Text(
                    status,
                    key: statusLabel,
                    maxLines: 1,
                    softWrap: false,
                    style: type(11, FontWeight.w400, c.muted).merge(figures),
                  ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}
