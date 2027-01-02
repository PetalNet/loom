import "dart:async";

import "package:clock/clock.dart";
import "package:flutter/widgets.dart"
    show AppLifecycleListener, AppLifecycleState, WidgetsBinding;
import "package:riverpod_annotation/riverpod_annotation.dart";

part "clock.g.dart";

/// How often a relative time label has to change. Labels share these
/// wall-clock-aligned ticks, so every "5s", "3m" or "Yesterday" on screen
/// changes at the same moment.
enum Tick {
  agent(Duration(milliseconds: 240)),
  second(Duration(seconds: 1)),
  minute(Duration(minutes: 1)),
  hour(Duration(hours: 1)),

  /// Local midnight: "Yesterday", weekdays and dates only change then.
  day(null);

  new(this.period);
  final Duration? period;
}

/// Routes can stay mounted while the whole app is out of sight. Keep clocks
/// and speculative loads alive in split screen, including when unfocused.
@riverpod
class ScreenVisible extends _$ScreenVisible {
  @override
  bool build() {
    bool visible(AppLifecycleState? mode) =>
        mode != AppLifecycleState.hidden &&
        mode != AppLifecycleState.paused &&
        mode != AppLifecycleState.detached;
    // Publish the transition immediately. A paused Flutter engine may never
    // paint another frame where pending prefetch timers could be cancelled.
    final listener = AppLifecycleListener(
      onStateChange: (mode) => state = visible(mode),
    );
    ref.onDispose(listener.dispose);
    return visible(WidgetsBinding.instance.lifecycleState);
  }
}

/// The current time, refreshed on [tick]'s next boundary. Auto-dispose and
/// Riverpod pausing hidden consumers stop the timer for labels off screen.
@riverpod
DateTime now(Ref ref, Tick tick) {
  final DateTime now = clock.now();
  if (!ref.watch(screenVisibleProvider)) return now;
  final DateTime next;
  if (tick.period case final p?) {
    final int us = p.inMicroseconds;
    next = DateTime.fromMicrosecondsSinceEpoch(
      (now.microsecondsSinceEpoch ~/ us + 1) * us,
    );
  } else {
    next = DateTime(now.year, now.month, now.day + 1);
  }
  final timer = Timer(next.difference(now), ref.invalidateSelf);
  ref.onDispose(timer.cancel);
  return now;
}
