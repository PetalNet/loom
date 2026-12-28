import "dart:math" as math;

import "package:flutter/physics.dart";
import "package:flutter/scheduler.dart" show SchedulerBinding;

/// A spring that goes on from a moving finger. A spring's first frame shows
/// where it starts, which is where the finger's last frame already was, so the
/// thing would stand still for one frame. This one is a frame further on.
class Carried extends Simulation {
  new(this.spring, {this.ahead = 0}) : super(tolerance: spring.tolerance);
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
