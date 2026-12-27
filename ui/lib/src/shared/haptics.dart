import "dart:async";

import "package:flutter/foundation.dart";
import "package:flutter/services.dart";

/// What the network switcher feels like in the hand.
enum Feel {
  /// It is taken up.
  take,

  /// The marker holds on while it is pulled.
  strain,

  /// Onto the next network.
  cross,

  /// The marker springs home.
  land,

  /// Pulled past the last one.
  end,
}

const _motor = MethodChannel("dev.petalnet.loom/haptics");

// The motor's own shapes, as in Android's VibrationEffect.Composition.
const _click = 1;
const _thud = 2;
const _tick = 7;
const _low = 8;

/// Shapes in a row: which one, how strong, and how many ms after the last.
List<List<num>> _shapes(Feel what, double strength) => switch (what) {
  Feel.take => const [
    [_low, .5, 0],
    [_tick, .6, 25],
  ],
  Feel.strain => [
    [_low, .15 + .45 * strength, 0],
  ],
  Feel.cross => const [
    [_click, 1, 0],
  ],
  Feel.land => const [
    [_tick, .7, 0],
    [_low, .35, 65],
  ],
  Feel.end => const [
    [_thud, .9, 0],
  ],
};

/// Plays [what] on the phone's motor. A [strength] from 0 to 1 is how close a
/// [Feel.strain] is to letting go. A motor without these shapes plays the
/// platform's nearest one. The caller asks the haptics setting first.
void play(Feel what, [double strength = 1]) => unawaited(_play(what, strength));

Future<void> _play(Feel what, double strength) async {
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    try {
      if (await _motor.invokeMethod<bool>("play", _shapes(what, strength)) ??
          false) {
        return;
      }
    } on Exception {
      // The platform's own do.
    }
  }
  await switch (what) {
    Feel.take || Feel.land => HapticFeedback.selectionClick(),
    Feel.strain => Future<void>.value(),
    Feel.cross => HapticFeedback.mediumImpact(),
    Feel.end => HapticFeedback.heavyImpact(),
  };
}
