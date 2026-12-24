import "package:flutter/foundation.dart";
import "package:material_ui/material_ui.dart";

/// How long a new message takes to ease in.
const arrivalMotion = Duration(milliseconds: 280);

/// More rows than this at once is a catch-up (a sync after a gap), not a
/// conversation: it shows at once.
const _arrivalLimit = 3;

/// The rows of [next] that arrived at the newest end since [prev]: what a
/// chat that is already open eases in (#25).
///
/// Nothing arrives into an empty timeline (the first load), and older
/// history paged in above is not an arrival. A row that only took the place
/// of one that left the end (a send's local row swapped for the server's)
/// is not new either.
Set<K> arrivedKeys<K>(List<K> prev, List<K> next) {
  if (prev.isEmpty || next.isEmpty) return const {};
  final Set<K> now = next.toSet();
  final int anchor = prev.lastIndexWhere(now.contains);
  if (anchor < 0) return const {};
  final int replaced = prev.length - 1 - anchor;
  final int from = next.lastIndexOf(prev[anchor]) + 1 + replaced;
  if (from >= next.length || next.length - from > _arrivalLimit) {
    return const {};
  }
  return next.sublist(from).toSet();
}

/// One arrival, handed to the row that shows it. A row plays it once: the
/// row scrolled away and built again later, or first built after the frame
/// the message came in on, appears settled.
class Arrival {
  new({this.joined = 0});

  /// For a stack of photos (#399): how many of its newest photos came in
  /// just now and join the ones already on screen. The stack plays that;
  /// its row does not open from nothing.
  final int joined;
  bool _spent = false;

  /// The frame the message came in on is over: a row built from now on is
  /// history, not an arrival.
  void expire() => _spent = true;

  /// True once, for the widget that plays this arrival; false from then on
  /// and after [expire].
  bool take() {
    if (_spent) return false;
    return _spent = true;
  }
}

/// Eases a newly arrived message row in: the row opens from nothing while
/// its content rises and fades in, so the messages above move up with it as
/// one motion instead of jumping by a whole row.
///
/// Rows without an [arrival] (every row there when the chat opened) are
/// returned as they are. Reduced motion shows the row at once.
class MessageArrival extends StatefulWidget {
  const new({required this.arrival, required this.child, super.key});
  final Arrival? arrival;
  final Widget child;

  @override
  State<MessageArrival> createState() => _MessageArrivalState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(
      FlagProperty("arrival", value: arrival != null, ifTrue: "arriving"),
    );
  }
}

class _MessageArrivalState extends State<MessageArrival>
    with SingleTickerProviderStateMixin {
  AnimationController? _open;
  late final Animation<double> _size;
  late final Animation<double> _fade;

  @override
  void initState() {
    super.initState();
    final Arrival? arrival = widget.arrival;
    if (arrival == null || !arrival.take()) return;
    final AnimationController open = _open = AnimationController(
      vsync: this,
      duration: arrivalMotion,
    );
    // What is above starts from rest, so the row opens slowly, then fast,
    // then settles; a curve that starts at speed would read as a jump.
    _size = CurvedAnimation(parent: open, curve: Easing.standard);
    // The content is opaque by the time most of it is in view, so the
    // clipped edge it rises out of never shows as a line.
    _fade = CurvedAnimation(
      parent: open,
      curve: const Interval(0, .7, curve: Easing.standardDecelerate),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final AnimationController? open = _open;
    if (open == null || open.isCompleted) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      open.value = 1;
    } else if (!open.isAnimating) {
      open.forward();
    }
  }

  @override
  void dispose() {
    _open?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AnimationController? open = _open;
    if (open == null) return widget.child;
    // The same three widgets while opening and once open, so the row under
    // them keeps its state when the motion ends; settled, they neither clip
    // nor size, and what a row draws past its edge (reactions, the reply
    // line) shows again.
    return AnimatedBuilder(
      animation: open,
      builder: (_, child) {
        final bool done = open.isCompleted;
        return ClipRect(
          clipBehavior: done ? Clip.none : Clip.hardEdge,
          child: Align(
            alignment: Alignment.topCenter,
            heightFactor: done ? null : _size.value,
            // Align lets its child be narrower; a row places its own side.
            child: SizedBox(width: double.infinity, child: child),
          ),
        );
      },
      child: FadeTransition(opacity: _fade, child: widget.child),
    );
  }
}

/// Something that comes and goes at the newest end of the chat, such as the
/// typing bubble: it opens and closes on the same curve and over the same
/// time as a [MessageArrival], so when a message lands as the typing bubble
/// leaves, the two are one motion and the chat never drops by the bubble's
/// height first (#25).
///
/// What is there when the chat opens shows at once, as does everything
/// under reduced motion.
class ArrivalSlot extends StatefulWidget {
  const new({required this.child, super.key});

  /// Null for nothing.
  final Widget? child;

  @override
  State<ArrivalSlot> createState() => _ArrivalSlotState();
}

class _ArrivalSlotState extends State<ArrivalSlot>
    with SingleTickerProviderStateMixin {
  late final _move = AnimationController(
    vsync: this,
    duration: arrivalMotion,
    value: 1,
  );
  late final Animation<double> _eased = CurvedAnimation(
    parent: _move,
    curve: Easing.standard,
  );

  /// What is shown: the last child, kept while it closes.
  late Widget? _shown = widget.child;
  late bool _closing = widget.child == null;

  @override
  void didUpdateWidget(ArrivalSlot old) {
    super.didUpdateWidget(old);
    final Widget? child = widget.child;
    if (child != null) _shown = child;
    final closing = child == null;
    if (closing == _closing) return;
    _closing = closing;
    if (MediaQuery.disableAnimationsOf(context)) {
      _move.value = 1;
      if (closing) _shown = null;
      return;
    }
    // Turned round part-way, it goes back from where it is.
    _move.forward(from: 1 - _move.value).whenCompleteOrCancel(() {
      if (mounted && _closing && _move.isCompleted) {
        setState(() => _shown = null);
      }
    });
  }

  @override
  void dispose() {
    _move.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Widget? shown = _shown;
    if (shown == null) return const SizedBox.shrink();
    return AnimatedBuilder(
      animation: _move,
      builder: (_, child) {
        // The same widgets moving and at rest, so the child keeps its state.
        final bool rest = _move.isCompleted && !_closing;
        final double open = _closing ? 1 - _eased.value : _eased.value;
        return ClipRect(
          clipBehavior: rest ? Clip.none : Clip.hardEdge,
          child: Align(
            alignment: Alignment.topCenter,
            heightFactor: rest ? null : open,
            child: SizedBox(
              width: double.infinity,
              child: Opacity(opacity: rest ? 1 : open, child: child),
            ),
          ),
        );
      },
      // Leaving, it is no longer there to a screen reader.
      child: ExcludeSemantics(excluding: _closing, child: shown),
    );
  }
}
