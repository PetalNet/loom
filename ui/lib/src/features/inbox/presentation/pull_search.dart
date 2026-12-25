part of "inbox_page.dart";

/// Pulling or flicking the inbox down from its top opens Search, and the same
/// pull closes it. [at] is 0 on the inbox and 1 on Search: the finger drives
/// it part of the way and a spring takes it the rest.
class _SearchPull {
  new(this.at);
  final AnimationController at;

  /// How far a slow pull goes before it opens on release, in dp.
  static const double distance = 130;

  /// How fast a flick opens whatever its length, in dp a second.
  static const double flick = 1100;

  /// Where a pull of [distance] has brought [at], and the most a finger can.
  static const double armedAt = 0.36;
  static const double held = 0.46;

  /// The fastest a finger sends it on, in whole changes a second.
  static const double _fastest = 7;

  /// Where the page changes, while neither page shows.
  static const double swap = 0.6;

  /// Letting go now changes the page.
  final ValueNotifier<bool> armed = ValueNotifier(false);

  /// The spring that has the page. One that was cut short is over too, but
  /// whatever cut it has the page by then.
  TickerFuture? _spring;
  bool get settling => _spring != null;

  /// A finger has the page. Whatever else moves it takes it from the finger,
  /// which has to start again.
  bool inHand = false;

  bool get resting => at.value == 0 || at.value == 1;

  /// Lets go at once, on Search or not.
  void drop({required bool searching}) {
    _spring = null;
    inHand = false;
    armed.value = false;
    at.value = searching ? 1 : 0;
  }

  /// Follows a pull [pulled] times [distance] long, stiffer once it is armed.
  void follow(double pulled, {required bool closing}) {
    final double p = pulled <= 1
        ? armedAt * pulled
        : armedAt + (held - armedAt) * (1 - math.exp(1 - pulled));
    // Closing stays short of [swap], so the page never changes in the hand.
    at.value = closing ? 1 - p * 0.8 : p;
  }

  /// Springs to [target], calling [onSwap] once as the page changes, and
  /// [onMove] on every frame with how much of the way it has come. It ends
  /// however the spring does: there, cut short, or with the inbox gone.
  Future<void> settle(
    double target, {
    double speed = 0,
    VoidCallback? onSwap,
    ValueChanged<double>? onMove,
  }) async {
    inHand = false;
    var swapped = false;
    final double from = at.value;
    void watch() {
      onMove?.call((at.value - from) / (target - from));
      if (swapped || (target == 1 ? at.value < swap : at.value > swap)) return;
      swapped = true;
      onSwap?.call();
    }

    at.addListener(watch);
    final TickerFuture spring = at.animateWith(
      springTo(
        pageSpring,
        from,
        target,
        speed: speed.clamp(-_fastest, _fastest),
      ),
    );
    _spring = spring;
    try {
      await spring.orCancel;
      at.value = target;
    } on TickerCanceled {
      // Whatever cut it short puts the page where it goes.
    } finally {
      at.removeListener(watch);
      if (_spring == spring) {
        _spring = null;
        armed.value = false;
      }
    }
  }

  void dispose() {
    _spring = null;
    armed.dispose();
  }
}

/// How far [x] is between [from] and [to], eased.
double _eased(double from, double to, double x) =>
    Curves.easeInOut.transform(((x - from) / (to - from)).clamp(0, 1));

/// Reads the finger over the page, and paints the droplet that stretches into
/// the search bar.
class _PullStage extends HookWidget {
  const new({
    required this.pull,
    required this.scroll,
    required this.searching,
    required this.enabled,
    required this.haptics,
    required this.onRelease,
    required this.child,
  });
  final _SearchPull pull;
  final ScrollController scroll;
  final bool searching;
  final bool Function() enabled;
  final bool Function() haptics;

  /// Changes the page, at the speed the finger left with.
  final ValueChanged<double> onRelease;
  final Widget child;

  @override
  Widget build(BuildContext c) {
    final ObjectRef<PointerDownEvent?> down = useRef(null);
    final ObjectRef<VelocityTracker?> tracker = useRef(null);
    // Whether this touch has become a pull.
    final ObjectRef<bool> pulling = useRef(false);
    final ObjectRef<int> notch = useRef(0);
    // Runs out as a held finger opens a menu or lifts a pin.
    final ObjectRef<Timer?> hold = useRef(null);
    useEffect(
      () =>
          () => hold.value?.cancel(),
      const [],
    );
    final still = c.motion == Duration.zero;

    void buzz(Future<void> Function() kind) {
      if (haptics()) unawaited(kind());
    }

    void reset() {
      hold.value?.cancel();
      down.value = null;
      tracker.value = null;
      pulling.value = false;
      notch.value = 0;
    }

    void letGo({required bool cancelled}) {
      final double speed = tracker.value?.getVelocity().pixelsPerSecond.dy ?? 0;
      final bool wasPulling = pulling.value && pull.inHand;
      final bool armed = pull.armed.value;
      reset();
      if (!wasPulling) return;
      // Pushing back up while letting go is a change of mind.
      final bool change =
          !cancelled && (speed > _SearchPull.flick || armed && speed > -300);
      if (change) {
        if (!armed) buzz(HapticFeedback.heavyImpact);
        onRelease(speed / _SearchPull.distance * _SearchPull.armedAt);
      } else if (still) {
        pull.drop(searching: searching);
      } else {
        unawaited(pull.settle(searching ? 1 : 0));
      }
    }

    void move(PointerMoveEvent e) {
      final PointerDownEvent? start = down.value;
      if (start == null || e.pointer != start.pointer) return;
      tracker.value?.addPosition(e.timeStamp, e.localPosition);
      final Offset d = e.localPosition - start.localPosition;
      if (!pulling.value) {
        if (d.distance < kTouchSlop) return;
        // Sideways swipes a row, and upward scrolls.
        if (d.dx.abs() * 1.3 > d.dy) return reset();
        // Something else started to change the page meanwhile, such as Back.
        if (pull.settling || !enabled()) return reset();
        hold.value?.cancel();
        pulling.value = pull.inHand = true;
        // The list lets go of this finger, so it can't scroll under the pull.
        if (scroll.hasClients) scroll.jumpTo(0);
      }
      if (!pull.inHand) return reset();
      final double pulled =
          math.max(0, d.dy - kTouchSlop) / _SearchPull.distance;
      pull.follow(pulled, closing: searching);
      final bool armed = pulled >= 1;
      if (armed != pull.armed.value) {
        pull.armed.value = armed;
        buzz(armed ? HapticFeedback.heavyImpact : HapticFeedback.lightImpact);
      } else if (!armed) {
        // The pull clicks as it winds up to the thud.
        final int next = (pulled * 4).floor();
        if (next > notch.value) buzz(HapticFeedback.selectionClick);
        notch.value = next;
      }
    }

    return Listener(
      // Gaps between rows and around the bar count too.
      behavior: HitTestBehavior.opaque,
      onPointerDown: (e) {
        // A second finger lets the pull go.
        if (down.value != null) return letGo(cancelled: true);
        if (e.kind != PointerDeviceKind.touch ||
            pull.settling ||
            !enabled() ||
            !scroll.hasClients ||
            // Only from the very top: anywhere else the finger scrolls.
            scroll.offset > 0.5) {
          return;
        }
        down.value = e;
        hold.value = Timer(kLongPressTimeout, reset);
        tracker.value = VelocityTracker.withKind(e.kind)
          ..addPosition(e.timeStamp, e.localPosition);
      },
      onPointerMove: move,
      onPointerUp: (e) {
        if (e.pointer == down.value?.pointer) letGo(cancelled: false);
      },
      onPointerCancel: (e) {
        if (e.pointer == down.value?.pointer) letGo(cancelled: true);
      },
      // Android's stretch would fight the pull.
      child: NotificationListener<OverscrollIndicatorNotification>(
        onNotification: (n) {
          if (n.leading) n.disallowIndicator();
          return false;
        },
        child: ClipRect(
          child: Stack(
            fit: StackFit.expand,
            children: [
              child,
              IgnorePointer(child: _Droplet(pull: pull)),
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
      ..add(DiagnosticsProperty<_SearchPull>("pull", pull))
      ..add(DiagnosticsProperty<ScrollController>("scroll", scroll))
      ..add(DiagnosticsProperty<bool>("searching", searching))
      ..add(ObjectFlagProperty<bool Function()>.has("enabled", enabled))
      ..add(ObjectFlagProperty<bool Function()>.has("haptics", haptics))
      ..add(
        ObjectFlagProperty<ValueChanged<double>>.has("onRelease", onRelease),
      );
  }
}

/// Falls in from the top under the finger, lights up once letting go will
/// open Search, and stretches into the search bar's shape.
class _Droplet extends StatelessWidget {
  const new({required this.pull});
  final _SearchPull pull;

  @override
  Widget build(BuildContext c) {
    final ColorScheme cs = Theme.of(c).colorScheme;
    // It still follows the finger with reduced motion, but nothing in it
    // moves by itself.
    final bool still = MediaQuery.disableAnimationsOf(c);
    return AnimatedBuilder(
      animation: Listenable.merge([pull.at, pull.armed]),
      builder: (c, _) {
        if (pull.resting) return const SizedBox.shrink();
        final double p = pull.at.value;
        final double inset = MediaQuery.paddingOf(c).top;
        final bool lit = pull.armed.value && p < _SearchPull.swap;
        final double fall = _eased(0, 0.26, p);
        final double stretch = Curves.easeOutCubic.transform(
          ((p - _SearchPull.armedAt * 0.8) / 0.6).clamp(0, 1),
        );
        return LayoutBuilder(
          builder: (c, box) {
            final double width = 48 + (box.maxWidth - 24 - 48) * stretch;
            return Stack(
              children: [
                Positioned(
                  top: inset + 10 - (inset + 64) * (1 - fall),
                  left: (box.maxWidth - width) / 2,
                  width: width,
                  height: 48,
                  child: Opacity(
                    // The real bar is under it by now.
                    opacity: 1 - _eased(0.88, 1, p),
                    child: AnimatedScale(
                      key: const ValueKey("pull droplet"),
                      scale: lit && p < _SearchPull.held ? 1.14 : 1,
                      duration: still
                          ? Duration.zero
                          : const Duration(milliseconds: 260),
                      curve: Curves.easeOutBack,
                      child: AnimatedContainer(
                        duration: still
                            ? Duration.zero
                            : const Duration(milliseconds: 160),
                        clipBehavior: Clip.hardEdge,
                        decoration: BoxDecoration(
                          color: lit ? cs.primary : cs.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(24),
                        ),
                        child: Stack(
                          children: [
                            // Centred in the droplet, and where Back is in
                            // the bar.
                            Positioned(
                              left: 13,
                              top: 13,
                              child: Transform.rotate(
                                angle: (1 - fall) * -1.4,
                                child: Icon(
                                  Symbols.search_rounded,
                                  size: 22,
                                  color: lit ? cs.onPrimary : cs.onSurface,
                                ),
                              ),
                            ),
                            Positioned(
                              left: 48,
                              top: 0,
                              bottom: 0,
                              child: Center(
                                child: Opacity(
                                  opacity: _eased(0.55, 0.85, p),
                                  child: ExcludeSemantics(
                                    child: Text(
                                      _searchHint,
                                      maxLines: 1,
                                      softWrap: false,
                                      style: type(
                                        16,
                                        FontWeight.w400,
                                        cs.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<_SearchPull>("pull", pull));
  }
}

/// The search bar, hidden until the droplet has its shape.
class _PullBar extends StatelessWidget {
  const new({required this.pull, required this.child});
  final _SearchPull pull;
  final Widget child;

  @override
  Widget build(BuildContext c) => AnimatedBuilder(
    animation: pull.at,
    builder: (_, child) => Opacity(
      opacity: pull.resting || pull.at.value > 0.87 ? 1 : 0,
      child: child,
    ),
    child: child,
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<_SearchPull>("pull", pull));
  }
}

/// The list: it sinks and fades out of the droplet's way, and the next page's
/// rises into its place.
class _PullBody extends StatelessWidget {
  const new({required this.pull, required this.child});
  final _SearchPull pull;
  final Widget child;

  @override
  Widget build(BuildContext c) => AnimatedBuilder(
    animation: pull.at,
    child: child,
    builder: (_, child) {
      final double p = pull.at.value;
      final double out = (p / _SearchPull.swap).clamp(0, 1);
      final double into = ((p - _SearchPull.swap) / (1 - _SearchPull.swap))
          .clamp(0, 1);
      final (double opacity, double dy) = pull.resting
          ? (1, 0)
          : p < _SearchPull.swap
          ? (1 - out * out * out, 110 * out)
          : (into, 32 * (1 - into));
      // The same widgets at rest and in motion, so the list keeps its state.
      return IgnorePointer(
        ignoring: !pull.resting,
        child: Opacity(
          opacity: opacity,
          child: Transform.translate(offset: Offset(0, dy), child: child),
        ),
      );
    },
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<_SearchPull>("pull", pull));
  }
}
