import "dart:io";
import "dart:math" as math;
import "dart:typed_data";
import "dart:ui" as ui;

import "package:checks/checks.dart";
import "package:flutter/painting.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/components/knot/knot_weight.dart";

import "render_icons.dart" as icons;

// flutter test tool/check_icons.dart
//
// The icons as committed, against the numbers their generator uses: a change
// to the thread or the generator needs the icons rendered again.

const _res = "android/app/src/main/res";

/// The thread's width over a canvas's, for a knot spanning [fill] of it.
double _thread(double width, double fill) =>
    width * icons.pathScale(1, fill, width);

double _knotThread(double fill, double dp) =>
    _thread(knotThread(fill * dp), fill);

/// The contours of an Android vector, and its viewport's side.
(List<List<Offset>>, double) _vector(String name) {
  final String xml = File("$_res/drawable/$name.xml").readAsStringSync();
  final String path = RegExp('pathData="([^"]*)"').firstMatch(xml)![1]!;
  // Longer, and aapt2 drops it.
  check(path.length).isLessThan(32768);
  return (
    [
      for (final contour in path.split("Z").where((c) => c.isNotEmpty))
        [
          for (final point
              in contour.split(RegExp("[ML]")).where((p) => p.isNotEmpty))
            if (point.split(" ") case [final x, final y])
              Offset(double.parse(x), double.parse(y)),
        ],
    ],
    double.parse(RegExp('viewportWidth="([^"]*)"').firstMatch(xml)![1]!),
  );
}

Rect _bounds(Iterable<Offset> points) => Rect.fromLTRB(
  points.map((p) => p.dx).reduce(math.min),
  points.map((p) => p.dy).reduce(math.min),
  points.map((p) => p.dx).reduce(math.max),
  points.map((p) => p.dy).reduce(math.max),
);

void main() {
  for (final (name, fill, thread) in [
    ("loom_icon", icons.notificationFill, icons.silhouetteNotification),
    ("ic_launcher_monochrome", icons.launcherFill, icons.silhouetteThemed),
  ]) {
    test("$name is cut at all ten crossings, at its size and thread", () {
      final (List<List<Offset>> pieces, double side) = _vector(name);
      check(pieces).length.equals(10);
      final Rect knot = _bounds(pieces.expand((p) => p));
      check(knot.width / side).isCloseTo(fill, .002);
      check(knot.center.dx / side).isCloseTo(.5, .002);
      check(knot.center.dy / side).isCloseTo(.5, .002);
      // The top of the knot is level at its middle: the thread there, from
      // the outer edge to the inner.
      final double middle = side / 2;
      final List<double> edges = [
        for (final piece in pieces)
          for (final (i, a) in piece.indexed)
            if (piece[(i + 1) % piece.length] case final b
                when (a.dx < middle) != (b.dx < middle))
              a.dy + (b.dy - a.dy) * (middle - a.dx) / (b.dx - a.dx),
      ]..sort();
      check((edges[1] - edges[0]) / side)
          .isCloseTo(_thread(thread.width, fill), .001);
    });
  }

  for (final (path, fill, dp) in [
    (
      "$_res/mipmap-xxxhdpi/ic_launcher_foreground.png",
      icons.launcherFill,
      icons.launcherDp,
    ),
    ("$_res/mipmap-xxxhdpi/ic_launcher.png", .78, 48.0),
    ("$_res/drawable-xxxhdpi/launch_knot.png", icons.launchFill, 288.0),
    ("$_res/drawable-xxxhdpi/launch_knot_legacy.png", icons.launchFill, 144.0),
    ("web/icons/Icon-512.png", .92, 48.0),
    ("web/icons/Icon-maskable-512.png", .72, 60.0),
    ("web/icons/Icon-maskable-dark-512.png", .72, 60.0),
    ("web/icons/apple-touch-icon.png", .8, 60.0),
    ("web/icons/apple-touch-icon-dark.png", .8, 60.0),
    ("web/favicon-48.png", 1.0, 16.0),
  ]) {
    testWidgets("$path has the thread for its size", (t) async {
      await t.runAsync(() async {
        final ui.Codec codec = await ui.instantiateImageCodec(
          File(path).readAsBytesSync(),
        );
        final ui.Image image = (await codec.getNextFrame()).image;
        final int side = image.width;
        final Uint8List rgba = (await image.toByteData())!.buffer.asUint8List();
        image.dispose();
        codec.dispose();
        // Down the middle from the top: what differs from the background is
        // the thread, until the background is back.
        List<int> pixel(int y) {
          final int at = (y * side + side ~/ 2) * 4;
          return rgba.sublist(at, at + 4);
        }

        final List<int> background = pixel(1);
        bool thread(int y) =>
            [for (final (i, v) in pixel(y).indexed) (v - background[i]).abs()]
                .any((d) => d > 60);
        var top = 0;
        while (!thread(top)) {
          top++;
        }
        var bottom = top;
        while (thread(bottom)) {
          bottom++;
        }
        check(
          because: "$path: $top to $bottom of $side",
          (bottom - top).toDouble(),
        ).isCloseTo(_knotThread(fill, dp) * side, 1.5);
      });
    });
  }

  test("favicon.svg has the thread of a 16 dp knot", () {
    final String svg = File("web/favicon.svg").readAsStringSync();
    check(double.parse(RegExp('stroke-width="([^"]*)"').firstMatch(svg)![1]!))
        .isCloseTo(_knotThread(1, 16) * 100, .01);
  });

  test("the launch screens draw their own knot, not the launcher's", () {
    for (final (path, drawable) in [
      ("values-v31/styles.xml", "launch_knot"),
      ("values-night-v31/styles.xml", "launch_knot"),
      ("drawable/launch_background.xml", "launch_knot_legacy"),
      ("drawable-v21/launch_background.xml", "launch_knot_legacy"),
    ]) {
      final String xml = File("$_res/$path").readAsStringSync();
      check(because: path, xml).matchesPattern(
        RegExp('(AnimatedIcon">|android:drawable=")@drawable/$drawable[<"]'),
      );
      check(because: path, xml).not((x) => x.contains("ic_launcher"));
    }
  });
}
