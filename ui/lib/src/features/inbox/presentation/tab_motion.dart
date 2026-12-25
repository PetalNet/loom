part of "inbox_page.dart";

/// Moves the bar's marker between the tabs, and the page with it (#386).
///
/// [position] is the one driver: the marker, the slots and the page are all
/// worked out from it, under a finger, on a spring and behind a pull. One page
/// is ever on screen. It fades out along the way to the next tab, the tab
/// changes while nothing shows, and the new page fades in from the other side
/// (M3 shared axis). docs/motion.md has the whole of it.
class _TabMotion {
  new(this.position, this.reveal) {
    position.addListener(_follow);
    reveal.addListener(_swapHeld);
  }

  /// Where the marker is, in tabs. A finger or a spring takes it past the
  /// ends; [at] is where it is drawn.
  final AnimationController position;

  /// How much of the page shows apart from the marker: it changes a view of
  /// Chats, and brings in a page the marker was passing over or a still finger
  /// holds.
  final AnimationController reveal;

  /// The tab whose page shows, and what shows another. Only ever called
  /// while nothing shows, or under reduced motion.
  late int Function() shown;
  late ValueChanged<int> onChange;

  /// Where the marker goes once no finger has it.
  late ValueChanged<int> onHead;

  /// Reduced motion: tabs change at once, and only a finger moves the marker.
  late bool still;

  /// The finger's travel for one tab, in dp.
  static const double reach = 64;

  /// How fast a finger goes on to the next tab, however far it has come, in dp
  /// a second.
  static const double flick = 300;

  /// How far a page moves while it fades, in dp.
  static const double _shift = 30;

  /// The most the marker shows of a finger or a spring past the end, in tabs:
  /// less than the bar's 7 dp edge.
  static const double _give = 0.1;

  /// How long a finger is still before the page under it comes in, and how far
  /// it may tremble meanwhile, in dp.
  static const _pauseTime = Duration(milliseconds: 80);
  static const double _tremble = 4;

  /// How far from its tab, in tabs, the marker takes a page that a finger
  /// holds: past halfway, so that a finger there does not flick between two.
  static const double _clear = 0.6;

  static final int _last = _Toolbar.tabs.length - 1;

  /// Where a spring is taking the marker, and which way.
  int? _to;
  double _way = 0;

  /// It has been there: a spring that goes past moves the marker only.
  bool _landed = false;

  /// On the way from Search to Channels or back, over a Chats that never
  /// shows.
  bool _passing = false;

  /// Keeps a page as bright as it was when a finger or another tab took hold
  /// of the marker on its way.
  double _lift = 1;

  /// A pull is changing the page, and has the marker.
  bool _pulled = false;
  bool _dragging = false;

  /// A finger has the marker, and may yet take it to another tab.
  bool get dragging => _dragging;

  /// A still finger has brought its page in, on [reveal]. The page stays until
  /// the marker comes to a tab, or is [_clear] of it and [_leaving] is over.
  bool _held = false;
  bool _leaving = false;
  Timer? _pause;
  double _pausedAt = 0;

  /// Where the marker was drawn last, for [release].
  double _drawn = 0;
  Duration? _frame;

  /// Nothing is moving, and the page shows.
  bool get resting =>
      !position.isAnimating &&
      !_dragging &&
      !_pulled &&
      !_held &&
      reveal.value == 1;

  /// The tab the marker is at or on its way to.
  int get heading => _to ?? near;

  /// Where the marker is drawn. Past the tab it is going to, or past either
  /// end, it slows down smoothly rather than stop dead.
  double get at {
    final double x = position.value;
    final double low = _way < 0 ? _to!.toDouble() : 0;
    final double high = _way > 0 ? _to!.toDouble() : _last.toDouble();
    return x < low
        ? low - _soft(low - x)
        : x > high
        ? high + _soft(x - high)
        : x;
  }

  static double _soft(double past) => _give * (1 - math.exp(-past / _give));

  /// The tab under the marker.
  int get near => at.round().clamp(0, _last);

  /// The tab the page belongs to, and how far the marker is from it.
  int get _page => _held ? shown() : near;
  double get _away => at.clamp(0.0, _last.toDouble()) - _page;

  /// How much of the page the marker shows: all of it on a tab, and nothing
  /// halfway to the next.
  double get _bright {
    if (_pulled || still || _landed && _page == _to) return 1;
    if (_passing && near == 1) return 0;
    return ((1 - 2 * _away.abs()) * _lift).clamp(0, 1);
  }

  /// How much of the page shows, and how far to its side it is.
  double get opacity => (_held ? 1 : _bright) * reveal.value;
  double get shift => -_away.sign * _shift * (1 - _bright);

  void _follow() {
    if (_pulled || still) return;
    final int? to = _to;
    if (to != null) {
      if ((position.value - to) * _way >= 0) _landed = true;
      if (!position.isAnimating) {
        _rest();
        if (near == shown()) _held = false;
      }
    }
    if (_held) return _keep();
    final int tab = near;
    if (_passing && tab == 1) return;
    if (tab == to) _passing = false;
    if (tab == shown()) return;
    _lift = 1;
    onChange(tab);
  }

  /// Sends the held page away once the marker is clear of it, and fetches it
  /// back if the marker returns first.
  void _keep() {
    final bool leaving = _away.abs() > _clear;
    if (leaving == _leaving) return;
    _leaving = leaving;
    _fade(leaving ? 0 : 1);
  }

  /// The held page has gone: the one under the marker comes in.
  void _swapHeld() {
    if (!_held || !_leaving || reveal.value > 0) return;
    _held = _leaving = false;
    _follow();
    _fade(1);
    if (_dragging) _wait();
  }

  void _fade(double to) => reveal.animateWith(
    springTo(fadeSpring, reveal.value, to, speed: reveal.velocity),
  );

  /// Brings the page in once the finger has been still for [_pauseTime].
  void _wait() {
    _pause?.cancel();
    _pausedAt = position.value;
    _pause = Timer(_pauseTime, () {
      if (!_dragging || still || _held || position.isAnimating) return;
      // It is coming in already, or its view is changing.
      if (reveal.isAnimating) return _wait();
      if (_bright == 1) return;
      final double seen = opacity;
      _held = true;
      _leaving = false;
      reveal.value = seen;
      _fade(1);
    });
  }

  void dispose() => _pause?.cancel();

  void _rest() {
    _to = null;
    _way = 0;
    _landed = false;
    _lift = 1;
  }

  /// Stops the marker where it is seen, the page as bright as it is, and
  /// returns the speed the marker had.
  double _hold() {
    if (!position.isAnimating) return 0;
    double speed = position.velocity;
    final double seen = at;
    final double bright = _bright;
    final double past = (seen - _to!).abs();
    position.stop();
    _rest();
    // Past an end, [at] is the same for a finger as for the spring.
    if (seen != position.value && seen >= 0 && seen <= _last) {
      speed *= 1 - past / _give;
      position.value = seen;
    }
    final double bare = 1 - 2 * _away.abs();
    if (!_passing && bare > 0) _lift = math.max(1, bright / bare);
    return speed;
  }

  /// Brings in Chats, which the marker was passing over, in its own time.
  void _bringIn() {
    _passing = false;
    // A page that was held goes first, and then Chats comes in by itself.
    if (_held) return;
    onChange(1);
    reveal.value = 0;
    _fade(1);
  }

  /// Springs to [to], at the speed the marker has.
  void go(int to) => _spring(to, _hold());

  void _spring(int to, double speed, {double ahead = 0}) {
    if (still) {
      place(to);
      if (shown() != to) onChange(to);
      return onHead(to);
    }
    final int from = near;
    if (to == 1 && _passing && from == 1) _bringIn();
    _passing = (from - to).abs() == 2 || _passing && from == 1;
    final double way = to - position.value;
    _to = to;
    _way = way == 0 ? speed.sign : way.sign;
    _landed = false;
    final SpringSimulation spring = springTo(
      moveSpring,
      position.value,
      to.toDouble(),
      speed: speed,
    );
    position.animateWith(
      speed == 0 ? spring : _Carried(spring, ahead: ahead / speed),
    );
    onHead(to);
  }

  /// Puts the marker on [to] with no motion. The page is the caller's.
  void place(int to) {
    position.stop();
    _rest();
    _passing = _held = _leaving = false;
    reveal.value = 1;
    position.value = to.toDouble();
  }

  /// A finger takes hold of the bar.
  void grab() {
    _dragging = true;
    _hold();
    if (_passing && near == 1) _bringIn();
    _passing = false;
    _frame = null;
    _wait();
  }

  /// The finger has moved by [tabs]. The tab under the marker shows, as bright
  /// as the marker is near, until the finger is still: then it shows fully.
  void drag(double tabs) {
    // This finger never took hold: a pull or Back had the page.
    if (!_dragging) return;
    // Something else changed the tab meanwhile, such as Back.
    if (position.isAnimating) grab();
    _seen();
    // Coming back from past an end takes no longer than going there showed.
    position.value = (position.value + tabs).clamp(
      -3 * _give,
      _last + 3 * _give,
    );
    if ((position.value - _pausedAt).abs() * reach > _tremble) _wait();
  }

  /// The finger lets go at [speed], in dp a second.
  void release(double speed) {
    if (!_dragging) return;
    _dragging = false;
    _pause?.cancel();
    if (position.isAnimating) return;
    _seen();
    final double from = position.value.clamp(0, _last.toDouble());
    _spring(
      speed.abs() < flick
          ? from.round()
          : speed > 0
          ? from.ceil()
          : from.floor(),
      speed / reach,
      ahead: position.value - _drawn,
    );
  }

  /// Keeps where the last frame drew the marker.
  void _seen() {
    final Duration frame =
        SchedulerBinding.instance.currentSystemFrameTimeStamp;
    if (frame == _frame) return;
    _frame = frame;
    _drawn = position.value;
  }

  /// A pull changes the page, and takes the marker to [to] with it. Returns
  /// what moves the marker, from 0 to 1. Until [pulled], nothing else may take
  /// it: a tab picked or a finger on the bar meanwhile is ignored.
  ValueChanged<double> pull(int to) {
    final double from = at;
    _pulled = true;
    return (part) =>
        position.value = part == 1 ? to.toDouble() : from + (to - from) * part;
  }

  void pulled() => _pulled = false;
}

/// A spring that goes on from a moving finger. A spring's first frame shows
/// where it starts, which is where the finger's last frame already was, so the
/// marker would stand still for one frame. This one is a frame further on.
class _Carried extends Simulation {
  new(this.spring, {required this.ahead}) : super(tolerance: spring.tolerance);
  final SpringSimulation spring;

  /// How long the finger went on after the last frame, in seconds.
  final double ahead;

  final Duration _start = SchedulerBinding.instance.currentSystemFrameTimeStamp;
  double? _lead;

  double _time(double time) {
    final Duration frame =
        SchedulerBinding.instance.currentSystemFrameTimeStamp;
    if (_lead == null && frame == _start) return time;
    final double since =
        (frame - _start).inMicroseconds / Duration.microsecondsPerSecond - time;
    // Never more than a frame at 30 Hz, as after a stall.
    return time +
        (_lead ??= math.max(0, math.min(since, 1 / 30) - math.max(0, ahead)));
  }

  @override
  double x(double time) => spring.x(_time(time));
  @override
  double dx(double time) => spring.dx(_time(time));
  @override
  bool isDone(double time) => spring.isDone(_time(time));
}
