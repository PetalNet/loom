import "dart:math" as math;
import "dart:typed_data";
import "dart:ui" as ui;

import "package:checks/checks.dart";
import "package:flutter/rendering.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/components/knot/formation.dart";
import "package:loom_ui_shell/src/components/knot/knot.dart";
import "package:loom_ui_shell/src/components/knot/knot_model.dart";
import "package:loom_ui_shell/src/components/knot/knot_weight.dart";
import "package:loom_ui_shell/src/components/knot/network_palette.dart";
import "package:loom_ui_shell/src/components/knot/weave_painter.dart";
import "package:material_ui/material_ui.dart";

const _ratio = 8;

/// Clear room around the knot, in dp, to see anything it paints outside.
const _room = 4.0;

/// What a widget painted: whether each pixel is covered.
class _Ink {
  new(this.side, Uint8List rgba)
    : covered = [for (var i = 3; i < rgba.length; i += 4) rgba[i] > 127];
  final int side;
  final List<bool> covered;

  int get area => covered.where((c) => c).length;

  /// The painted pixels' bounds.
  Rect get bounds {
    final List<int> at = [
      for (var i = 0; i < covered.length; i++)
        if (covered[i]) i,
    ];
    final Iterable<int> xs = at.map((i) => i % side);
    return Rect.fromLTRB(
      xs.reduce(math.min).toDouble(),
      (at.first ~/ side).toDouble(),
      xs.reduce(math.max) + 1,
      (at.last ~/ side) + 1,
    );
  }

  /// The openings of the knot: clear areas the outside does not reach.
  List<int> get openings {
    final List<bool> seen = [...covered];
    int flood(int from) {
      if (seen[from]) return 0;
      seen[from] = true;
      final stack = [from];
      var size = 0;
      while (stack.isNotEmpty) {
        final int i = stack.removeLast();
        size++;
        final int x = i % side;
        for (final int j in [
          if (x > 0) i - 1,
          if (x < side - 1) i + 1,
          if (i >= side) i - side,
          if (i < side * (side - 1)) i + side,
        ]) {
          if (seen[j]) continue;
          seen[j] = true;
          stack.add(j);
        }
      }
      return size;
    }

    flood(0);
    return [
      for (var i = 0; i < seen.length; i++)
        if (!seen[i]) flood(i),
    ];
  }
}

/// The knot with the splash's thread only scaled down, as every
/// small mark was before #450.
class _Scaled extends CustomPainter {
  const new();
  @override
  void paint(Canvas canvas, Size size) {
    // The painter's own extent in a square, .985 of it the knot's width.
    const square = 1000.0;
    final double scale = size.width / (660 * .985);
    canvas
      ..translate(size.width / 2, size.height / 2)
      ..scale(scale)
      ..translate(-square / 2, -square / 2);
    WeavePainter(
      1,
      const Color(0x00000000),
      colors: loomThreadPalette,
    ).paint(canvas, const Size.square(square));
  }

  @override
  bool shouldRepaint(_Scaled old) => false;
}

void main() {
  test("a smaller knot has a heavier thread", () {
    const double splash = 2 * LoomKnot.tubeRadius;
    check(knotThread(148)).equals(splash);
    check(knotThread(400)).equals(splash);
    check(knotThread(72)).isCloseTo(.066, .0005);
    check(knotThread(48)).isCloseTo(.0726, .0005);
    check(knotThread(24)).isCloseTo(.0836, .0005);
    check(knotThread(16)).equals(.09);
    check(knotThread(1)).equals(.09);
    for (var size = 8.0; size < 200; size += .5) {
      final double step = knotThread(size) - knotThread(size + .5);
      // Never lighter as it shrinks, and no jump anywhere.
      check(because: "$size", step)
        ..isGreaterOrEqual(0)
        ..isLessThan(.0006);
    }
  });

  test("the splash's own knot keeps its thread", () {
    const ground = Color(0xff0a0a0a);
    for (final WeavePainter painter in [
      formedKnot(ground),
      for (final double t in [0, 3, 6, 9]) formationAt(t, ground),
    ]) {
      check(painter.tubeRadius).equals(LoomKnot.tubeRadius);
    }
    // knotThread's largest size is the one the splash draws it at.
    final double extent = math.min(
      formationSize.width * .66,
      formationSize.height * .82,
    );
    check(extent * .985).isCloseTo(splashKnotSize, 1);
  });

  Future<_Ink> paint(WidgetTester t, double size, Widget knot) async {
    final GlobalKey key = GlobalKey();
    await t.pumpWidget(
      Center(
        child: RepaintBoundary(
          key: key,
          child: Padding(padding: const EdgeInsets.all(_room), child: knot),
        ),
      ),
    );
    return (await t.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final ui.Image image = await boundary.toImage(
        pixelRatio: _ratio.toDouble(),
      );
      final ByteData rgba = (await image.toByteData())!;
      final int side = image.width;
      image.dispose();
      return _Ink(side, rgba.buffer.asUint8List());
    }))!;
  }

  testWidgets("small marks draw the heavier thread, whole and open", (t) async {
    final heavier = <double, double>{};
    for (final double size in [72, 48]) {
      final _Ink knot = await paint(t, size, Knot(size: size));
      final _Ink scaled = await paint(
        t,
        size,
        CustomPaint(size: Size.square(size), painter: const _Scaled()),
      );
      heavier[size] = knot.area / scaled.area;
      // It fills its square and stays inside it, so nothing is clipped.
      final Rect square =
          const Offset(_room, _room) * _ratio.toDouble() &
          Size.square(size * _ratio);
      final Rect painted = knot.bounds;
      check(because: "$size: $painted", [
        painted.left - square.left,
        painted.top - square.top,
        square.right - painted.right,
        square.bottom - painted.bottom,
      ]).every((gap) => gap.isGreaterOrEqual(0));
      check(painted.width).isGreaterThan(square.width - 4);
      // Every opening in the knot is still there, none a mere speck.
      final List<int> openings = knot.openings;
      check(because: "$size", openings).length.equals(11);
      check(
        because: "$size",
        openings.reduce(math.min),
      ).isGreaterThan(_ratio * _ratio);
    }
    check(heavier[72]!).isGreaterThan(1.1);
    check(heavier[48]!).isGreaterThan(heavier[72]!);
  });
}
