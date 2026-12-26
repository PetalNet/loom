import "dart:async";
import "dart:ui" show lerpDouble;

import "package:flutter/foundation.dart";
import "package:flutter/gestures.dart";
import "package:flutter/rendering.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../session/domain/session.dart";
import "../../settings/application/preferences.dart";

/// The space kept between the label sliding out and the one sliding in.
const _gap = 16.0;

/// How far along its travel a swipe must be for letting go to switch.
const _commit = .5;

/// A flick this fast (px/s) switches from a shorter swipe.
const _flick = 400.0;

/// At the first or last network the label only leans this far, then springs
/// back: there is nothing to land on.
const _lean = 14.0;

/// How long the box counts as "being typed in" after its text last changed.
const typingPause = Duration(seconds: 1);

/// One sideways swipe between a person's networks, shared by everything that
/// can start it: the Send via label, the strip beside it and the message bar.
/// The label ([NetworkSwipeLabel]) draws it; the others only feed it.
class NetworkSwipe {
  new(this._draft) : _text = _draft.text {
    idle = ValueNotifier(_text.isEmpty);
    _draft.addListener(_changed);
  }

  final TextEditingController _draft;
  String _text;
  Timer? _pause;
  _NetworkSwipeLabelState? _label;

  /// True while the box is empty and nobody is typing in it. The widened
  /// swipe area exists only then; the label itself always swipes.
  late final ValueNotifier<bool> idle;

  void _changed() {
    if (_draft.text == _text) return;
    _text = _draft.text;
    _pause?.cancel();
    idle.value = false;
    if (_text.isEmpty) _pause = Timer(typingPause, () => idle.value = true);
  }

  void start() => _label?._start();
  void update(double delta) => _label?._update(delta);
  void end(double velocity) => _label?._end(velocity);
  void cancel() => _label?._end(0, cancelled: true);

  void dispose() {
    _pause?.cancel();
    _draft.removeListener(_changed);
    idle.dispose();
  }
}

/// The Send via label, drawn for whichever network is current. During a swipe
/// it follows the finger and the network being swiped to slides in beside it,
/// fading up as it nears; past half way a tick says letting go will switch.
/// The label's box never changes height, so nothing around it moves.
class NetworkSwipeLabel extends ConsumerStatefulWidget {
  const new({
    required this.swipe,
    required this.routes,
    required this.current,
    required this.onPick,
    required this.builder,
    this.locked = false,
    super.key,
  });

  final NetworkSwipe swipe;
  final List<Endpoint> routes;
  final Endpoint current;
  final ValueChanged<Endpoint> onPick;

  /// The label for one network.
  final Widget Function(Endpoint route) builder;

  /// The chat cannot change network right now (an edit, an upload), so a
  /// swipe does nothing.
  final bool locked;

  @override
  ConsumerState<NetworkSwipeLabel> createState() => _NetworkSwipeLabelState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<NetworkSwipe>("swipe", swipe))
      ..add(IterableProperty<Endpoint>("routes", routes))
      ..add(DiagnosticsProperty<Endpoint>("current", current))
      ..add(ObjectFlagProperty<ValueChanged<Endpoint>>.has("onPick", onPick))
      ..add(
        ObjectFlagProperty<Widget Function(Endpoint)>.has("builder", builder),
      )
      ..add(DiagnosticsProperty<bool>("locked", locked));
  }
}

class _NetworkSwipeLabelState extends ConsumerState<NetworkSwipeLabel>
    with SingleTickerProviderStateMixin {
  late final _settle = AnimationController(vsync: this);

  /// The finger's sideways travel since the swipe began; left is negative.
  final _dx = ValueNotifier<double>(0);

  /// The finger's own part of [_dx], without where a caught label already was.
  double _moved = 0;

  /// The network the swipe started on, while one is tracked or settling.
  Endpoint? _from;
  bool _dragging = false;
  bool _armed = false;

  // The settle after the finger lifts: from [_start] of the way to [_goal].
  double _dir = 0;
  double _p0 = 0;
  double _goal = 0;
  Endpoint? _to;
  bool _picked = false;

  final _keys = <String, GlobalKey>{};

  /// Each label's width, noted as it is laid out. The neighbours are laid
  /// out (unseen) before any swipe, so the widths are known when one starts.
  final _widths = <String, double>{};
  double? _width(Endpoint r) => _widths[r.roomId];

  @override
  void initState() {
    super.initState();
    widget.swipe._label = this;
  }

  @override
  void didUpdateWidget(NetworkSwipeLabel old) {
    super.didUpdateWidget(old);
    if (old.swipe != widget.swipe) {
      if (old.swipe._label == this) old.swipe._label = null;
      widget.swipe._label = this;
    }
  }

  @override
  void dispose() {
    if (widget.swipe._label == this) widget.swipe._label = null;
    _settle.dispose();
    _dx.dispose();
    super.dispose();
  }

  Endpoint? _next(Endpoint from, double dir) {
    final int i = widget.routes.indexWhere((r) => r.roomId == from.roomId);
    final int j = dir < 0 ? i + 1 : i - 1;
    return i < 0 || dir == 0 || j < 0 || j >= widget.routes.length
        ? null
        : widget.routes[j];
  }

  /// How far the labels move for a whole switch: the width of whichever one
  /// leads, so the two travel side by side and the new one lands exactly
  /// where the old one sat.
  double _travel(Endpoint from, Endpoint? to, double dir) =>
      ((dir < 0 ? _width(from) : (to == null ? null : _width(to))) ?? 120) +
      _gap;

  /// Where the swipe is: its direction, the network it leads to, and how far
  /// along (0 at rest, 1 switched, below 0 still on the other side).
  ({double dir, Endpoint? to, double p}) _pose(Endpoint from) {
    if (!_dragging) {
      return (
        dir: _dir,
        to: _to,
        p: lerpDouble(_p0, _goal, swift.transform(_settle.value))!,
      );
    }
    final double dir = _dx.value.sign;
    final Endpoint? to = _next(from, dir);
    return (
      dir: dir,
      to: to,
      p: (_dx.value.abs() / _travel(from, to, dir)).clamp(0, 1),
    );
  }

  void _start() {
    if (widget.locked || widget.routes.length < 2) return;
    if (_from case final from?) {
      // Caught while settling: carry on from where the labels are.
      final ({double dir, double p, Endpoint? to}) at = _pose(from);
      _settle.stop();
      if (_picked && at.to != null) {
        // The switch already happened, so the swipe now starts from the new
        // network, part of the way back toward the old one.
        _from = at.to;
        _dx.value = -at.dir * (1 - at.p) * _travel(at.to!, from, -at.dir);
      } else {
        _dx.value = at.dir * at.p * _travel(from, at.to, at.dir);
      }
    } else {
      _from = widget.current;
      _dx.value = 0;
    }
    _picked = false;
    _armed = false;
    _moved = 0;
    setState(() => _dragging = true);
  }

  void _update(double delta) {
    final Endpoint? from = _from;
    if (!_dragging || from == null) return;
    _dx.value += delta;
    _moved += delta;
    final ({double dir, double p, Endpoint? to}) at = _pose(from);
    final bool armed = at.to != null && at.p >= _commit;
    if (armed != _armed) {
      _armed = armed;
      ref.read(preferencesProvider.notifier).tick();
    }
  }

  void _end(double velocity, {bool cancelled = false}) {
    final Endpoint? from = _from;
    if (!_dragging || from == null) return;
    ({double dir, double p, Endpoint? to}) at = _pose(from);
    final bool flick = velocity.abs() > _flick;
    final double way = velocity.sign;
    // A flick goes its own way, unless it brings back a label the finger had
    // pulled out. The label may not be on that side yet: a quick flick can
    // end before it moves at all, and one that catches it settling starts
    // from the other side (a negative p).
    if (flick && way != at.dir && _moved * way >= 0) {
      if (_next(from, way) case final to?) {
        at = (dir: way, to: to, p: _dx.value * way / _travel(from, to, way));
      }
    }
    final along = way == at.dir;
    final bool go =
        !cancelled &&
        !widget.locked &&
        at.to != null &&
        (flick ? along : at.p >= _commit);
    _dir = at.dir;
    _to = at.to;
    _p0 = at.p;
    _goal = go ? 1 : 0;
    _picked = go;
    _settle.value = 0;
    setState(() => _dragging = false);
    if (go) widget.onPick(at.to!);
    final TickerFuture run = _settle.animateTo(
      1,
      duration: context.motion * 1.5,
    );
    unawaited(
      run.whenComplete(() {
        if (!mounted || _dragging) return;
        setState(() => _from = null);
      }),
    );
  }

  Widget _keyed(Endpoint r) => KeyedSubtree(
    key: _keys.putIfAbsent(r.roomId, GlobalKey.new),
    child: _Measure(
      onWidth: (w) => _widths[r.roomId] = w,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 28),
        child: widget.builder(r),
      ),
    ),
  );

  @override
  Widget build(BuildContext c) {
    final Endpoint from = _from ?? widget.current;
    final bool still = MediaQuery.disableAnimationsOf(c);
    final room = BoxConstraints(maxWidth: MediaQuery.sizeOf(c).width);
    return AnimatedBuilder(
      animation: Listenable.merge([_dx, _settle]),
      builder: (c, _) {
        final ({double dir, double p, Endpoint? to}) at = _from == null
            ? (dir: 0.0, to: null, p: 0.0)
            : _pose(from);
        // Reduced motion: no slide. The label swaps when letting go would
        // switch, and swaps back if the finger returns.
        final double p = still ? (at.p >= _commit ? 1.0 : 0.0) : at.p;
        final Endpoint? to = at.to;
        final double width = _width(from) ?? 0;
        final double x =
            at.dir *
            p *
            (to == null ? (still ? 0 : _lean) : _travel(from, to, at.dir));
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Transform.translate(
              offset: Offset(x, 0),
              child: Opacity(
                opacity: to == null ? 1 : (1 - p).clamp(0, 1),
                child: _keyed(from),
              ),
            ),
            // The networks either side wait here unseen, already laid out,
            // so the one swiped to slides in without a first-frame jump.
            for (final dir in const [-1.0, 1.0])
              if (_next(from, dir) case final side?)
                Positioned(
                  key: ValueKey(dir),
                  top: 0,
                  bottom: 0,
                  left: dir < 0 ? width + _gap : null,
                  right: dir < 0 ? null : width + _gap,
                  child: Offstage(
                    offstage: side != to,
                    child: Transform.translate(
                      offset: Offset(x, 0),
                      child: Opacity(
                        opacity: p.clamp(0, 1),
                        child: ExcludeSemantics(
                          child: ConstrainedBox(
                            constraints: room,
                            child: _keyed(side),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
          ],
        );
      },
    );
  }
}

class _Measure extends SingleChildRenderObjectWidget {
  const new({required this.onWidth, required super.child});
  final ValueChanged<double> onWidth;

  @override
  RenderObject createRenderObject(BuildContext c) => _RenderMeasure(onWidth);

  @override
  void updateRenderObject(BuildContext c, _RenderMeasure renderObject) =>
      renderObject.onWidth = onWidth;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(
      ObjectFlagProperty<ValueChanged<double>>.has("onWidth", onWidth),
    );
  }
}

class _RenderMeasure extends RenderProxyBox {
  new(this.onWidth);
  ValueChanged<double> onWidth;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(
      ObjectFlagProperty<ValueChanged<double>>.has("onWidth", onWidth),
    );
  }

  @override
  void performLayout() {
    super.performLayout();
    onWidth(size.width);
  }
}

/// Makes everything under it one target for the network swipe, while
/// [enabled] and the box is empty and idle. It sits over [child] without
/// taking its taps: only a sideways drag by a finger is claimed, and claimed
/// before the text field can take it, so the swipe behaves the same wherever
/// on the bar it starts. The [padding] around the child is part of it. A drag
/// that starts where the system takes its own gestures is left to it.
class NetworkSwipeArea extends StatelessWidget {
  const new({
    required this.swipe,
    required this.enabled,
    required this.child,
    this.padding = EdgeInsets.zero,
    super.key,
  });

  final NetworkSwipe? swipe;
  final bool enabled;
  final EdgeInsets padding;
  final Widget child;

  @override
  Widget build(BuildContext c) => Stack(
    fit: StackFit.passthrough,
    children: [
      Padding(padding: padding, child: child),
      Positioned.fill(
        child: switch (swipe) {
          final NetworkSwipe swipe? when enabled => ValueListenableBuilder(
            valueListenable: swipe.idle,
            builder: (c, idle, _) =>
                idle ? _Catcher(swipe) : const SizedBox.shrink(),
          ),
          _ => const SizedBox.shrink(),
        },
      ),
    ],
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<NetworkSwipe?>("swipe", swipe))
      ..add(DiagnosticsProperty<EdgeInsets>("padding", padding))
      ..add(DiagnosticsProperty<bool>("enabled", enabled));
  }
}

class _Catcher extends StatefulWidget {
  const new(this.swipe);
  final NetworkSwipe swipe;

  @override
  State<_Catcher> createState() => _CatcherState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<NetworkSwipe>("swipe", swipe));
  }
}

class _CatcherState extends State<_Catcher> {
  bool _dragging = false;

  @override
  void dispose() {
    // Typing began mid-swipe: let the label spring back, once this frame's
    // build is over.
    if (_dragging) {
      final NetworkSwipe swipe = widget.swipe;
      WidgetsBinding.instance.addPostFrameCallback((_) => swipe.cancel());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext c) {
    final Rect ours = MediaQuery.systemGestureInsetsOf(c)
        .deflateRect(Offset.zero & MediaQuery.sizeOf(c));
    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      excludeFromSemantics: true,
      gestures: {
        _SwipeDrag: GestureRecognizerFactoryWithHandlers<_SwipeDrag>(
          _SwipeDrag.new,
          (drag) => drag
            .._ours = ours
            ..gestureSettings = MediaQuery.gestureSettingsOf(c)
            ..supportedDevices = const {
              PointerDeviceKind.touch,
              PointerDeviceKind.stylus,
              PointerDeviceKind.invertedStylus,
            }
            ..onStart = (_) {
              _dragging = true;
              widget.swipe.start();
            }
            ..onUpdate = (d) {
              widget.swipe.update(d.delta.dx);
            }
            ..onEnd = (d) {
              _dragging = false;
              widget.swipe.end(d.primaryVelocity ?? 0);
            }
            ..onCancel = () {
              _dragging = false;
              widget.swipe.cancel();
            },
        ),
      },
    );
  }
}

class _SwipeDrag extends HorizontalDragGestureRecognizer {
  /// Where the system takes no gestures of its own.
  late Rect _ours;

  @override
  bool isPointerAllowed(PointerEvent event) =>
      _ours.contains(event.position) && super.isPointerAllowed(event);
}
