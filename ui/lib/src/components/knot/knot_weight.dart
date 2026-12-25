import "dart:math" as math;

import "knot_model.dart";

/// How large the splash draws the knot, in dp along its longer side, and the
/// thread it is drawn with there, as a share of the knot's extent.
const splashKnotSize = 145.0;
const double _splashThread = 2 * LoomKnot.tubeRadius;

/// The smallest the knot is drawn, a browser tab's icon, and its thread.
const _smallestKnotSize = 16.0;
const _smallestThread = .09;

/// How thick the thread is, as a share of the knot's extent, where the knot
/// is [size] dp along its longer side on screen.
///
/// A small knot needs a heavier thread to look like the animated one (#450),
/// so every mark and icon takes its thread from here. From the splash up it
/// is the splash's own, and it grows evenly each time the size halves.
double knotThread(double size) {
  if (size >= splashKnotSize) return _splashThread;
  if (size <= _smallestKnotSize) return _smallestThread;
  final double smaller =
      math.log(splashKnotSize / size) /
      math.log(splashKnotSize / _smallestKnotSize);
  return _splashThread + (_smallestThread - _splashThread) * smaller;
}
