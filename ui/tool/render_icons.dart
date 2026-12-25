// Renders Loom's app and browser icons from the formed knot
// (lib/src/components/knot/), into web/ and android/:
//
//   LOOM_ICONS=. flutter test tool/render_icons.dart
//
// LOOM_ICONS is the ui/ directory to write into. The launcher, PWA and touch
// icons draw the knot as the app does (WeavePainter). The favicons draw it as
// a flat, thicker thread, so it still reads at 16 px. The Android silhouette
// (notifications, themed icons) is one colour, so the strand below is cut
// where another passes over it.
import "dart:io";
import "dart:math" as math;
import "dart:typed_data";
import "dart:ui" as ui;

import "package:flutter/painting.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/components/knot/knot_mesh.dart";
import "package:loom_ui_shell/src/components/knot/knot_model.dart";
import "package:loom_ui_shell/src/components/knot/network_palette.dart";
import "package:loom_ui_shell/src/components/knot/weave_painter.dart";

const white = Color(0xffffffff);

/// The splash's background, behind the dark icons.
const dark = Color(0xff0a0a0a);

/// The knot's centreline, in the units of its extent, closed: the last point
/// is the first.
final List<KnotPoint> centreline = List.generate(
  961,
  (i) => LoomKnot.point(i / 960),
);

/// The bounds of [centreline], inflated by [radius].
Rect bounds(double radius) => Rect.fromLTRB(
  centreline.map((p) => p.x).reduce(math.min),
  centreline.map((p) => p.y).reduce(math.min),
  centreline.map((p) => p.x).reduce(math.max),
  centreline.map((p) => p.y).reduce(math.max),
).inflate(radius);

/// Maps [knot] (bounds in knot units) to a square of [size], the knot's
/// longer side spanning [fill] of it, centred.
void fit(Canvas canvas, double size, double fill, Rect knot) {
  final double scale = size * fill / math.max(knot.width, knot.height);
  canvas
    ..translate(size / 2, size / 2)
    ..scale(scale)
    ..translate(-knot.center.dx, -knot.center.dy);
}

/// The knot as the app paints it.
void paintKnot(Canvas canvas, double size, double fill) {
  // WeavePainter's guide in a 1000 square: an extent of 660, centred 5 above
  // the middle.
  const square = 1000.0;
  const extent = 660.0;
  final ui.Rect knot = bounds(LoomKnot.tubeRadius);
  canvas.save();
  fit(canvas, size, fill, knot);
  canvas
    ..scale(1 / extent)
    ..translate(-square / 2, -(square / 2 - 5));
  WeavePainter(
    1,
    white,
    colors: loomThreadPalette,
    detail: 3,
  ).paint(canvas, const Size.square(square));
  canvas.restore();
}

/// The width of the flat thread in the favicons, in knot units.
const flatWidth = .09;

/// The width of the silhouette's thread, and the clearance either side of a
/// strand where it passes over another, in knot units.
const silhouetteWidth = .055;
const silhouetteClearance = .018;

/// A band [width] wide along [centreline] from index [from] to [to].
Path ribbon(int from, int to, double width) {
  final int n = centreline.length - 1;
  Offset xy(int i) => centreline[i % n].xy;
  final left = <Offset>[];
  final right = <Offset>[];
  for (var k = from; k <= to; k++) {
    final ui.Offset tangent = xy(k + 1) - xy(k - 1);
    final ui.Offset normal =
        Offset(-tangent.dy, tangent.dx) / tangent.distance * (width / 2);
    left.add(xy(k) + normal);
    right.add(xy(k) - normal);
  }
  return Path()..addPolygon([...left, ...right.reversed], true);
}

/// The knot as one colour: the thread [silhouetteWidth] wide, the strand
/// below cut where another passes over it, along edges parallel to the
/// strand on top.
Path silhouette() {
  final int n = centreline.length - 1;
  Offset xy(int i) => centreline[i % n].xy;
  const double width = silhouetteWidth;
  // Per crossing: the lower strand's index, how far along it the cut
  // reaches, in indices, and the band around the top strand to cut away.
  final cuts = <(int, int, Path)>[];
  for (var i = 0; i < n; i++) {
    for (int j = i + 2; j < n; j++) {
      if (i == 0 && j == n - 1) continue;
      final ui.Offset a = xy(i);
      final ui.Offset c = xy(j);
      final ui.Offset r = xy(i + 1) - a;
      final ui.Offset s = xy(j + 1) - c;
      final double denominator = r.dx * s.dy - r.dy * s.dx;
      if (denominator == 0) continue;
      final double t = ((c - a).dx * s.dy - (c - a).dy * s.dx) / denominator;
      final double u = ((c - a).dx * r.dy - (c - a).dy * r.dx) / denominator;
      if (t < 0 || t > 1 || u < 0 || u > 1) continue;
      final double zi =
          centreline[i].z + (centreline[i + 1].z - centreline[i].z) * t;
      final double zj =
          centreline[j].z + (centreline[j + 1].z - centreline[j].z) * u;
      final (top, under) = zi > zj ? (i, j) : (j, i);
      // Far enough along each strand to clear the other at this angle.
      final double sine = denominator.abs() / (r.distance * s.distance);
      final double reach = 1.5 * (width + silhouetteClearance) / sine;
      int span(int k) {
        var m = 1;
        while ((xy(k + m) - xy(k - m)).distance < 2 * reach) {
          m++;
        }
        return m;
      }

      final int m = span(top);
      cuts.add((
        under,
        span(under),
        ribbon(top - m, top + m, width + 2 * silhouetteClearance),
      ));
    }
  }
  // The thread in short pieces, each cut only where it is the lower strand.
  const piece = 20;
  var shape = Path();
  for (var k = 0; k < n; k += piece) {
    ui.Path part = ribbon(k, k + piece + 1, width);
    for (final (under, reach, band) in cuts) {
      final int apart = (under - k - piece ~/ 2) % n;
      if (math.min(apart, n - apart) <= piece ~/ 2 + reach) {
        part = Path.combine(PathOperation.difference, part, band);
      }
    }
    shape = Path.combine(PathOperation.union, shape, part);
  }
  return shape;
}

/// [path]'s contours as closed polygons, a point every [step] knot units.
List<List<Offset>> polygons(Path path, double step) => [
  for (final contour in path.computeMetrics())
    [
      for (var d = 0.0; d < contour.length; d += step)
        contour.getTangentForOffset(d)!.position,
    ],
];

/// The whole thread as short segments, each with its colour along the
/// thread, back to front.
List<(List<Offset>, Color)> threadSegments() {
  const step = 6;
  final int n = centreline.length - 1;
  final List<List<int>> segments = [
    for (var s = 0; s < n; s += step)
      [for (var i = s; i <= math.min(s + step, n); i++) i],
  ]..sort((a, b) => depth(a).compareTo(depth(b)));
  return [
    for (final part in segments)
      (
        [for (final i in part) centreline[i].xy],
        threadColor(loomThreadPalette, part[part.length ~/ 2] / n),
      ),
  ];
}

double depth(List<int> part) =>
    part.map((i) => centreline[i].z).reduce((a, b) => a + b) / part.length;

void paintFlat(Canvas canvas, double size, double fill) {
  canvas.save();
  fit(canvas, size, fill, bounds(flatWidth / 2));
  final paint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = flatWidth
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  for (final (points, color) in threadSegments()) {
    canvas.drawPath(Path()..addPolygon(points, false), paint..color = color);
  }
  canvas.restore();
}

String hex(Color color) =>
    (color.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, "0");

String number(double v) {
  final String s = v.toStringAsFixed(2);
  return s.contains(".") ? s.replaceFirst(RegExp(r"\.?0+$"), "") : s;
}

/// Units of [pathData] per knot unit, for the same arguments.
double pathScale(double size, double fill, double width) {
  final ui.Rect knot = bounds(width / 2);
  return size * fill / math.max(knot.width, knot.height);
}

/// [parts] as SVG path data, the knot (with a thread [width] wide) spanning
/// [fill] of a [size] square.
String pathData(
  double size,
  double fill,
  double width,
  Iterable<List<Offset>> parts, {
  bool closed = false,
}) {
  final ui.Rect knot = bounds(width / 2);
  final double scale = pathScale(size, fill, width);
  Offset map(Offset p) => (p - knot.center) * scale + Offset(size, size) / 2;
  return [
    for (final part in parts)
      [
        for (final (k, p) in part.map(map).indexed)
          "${k == 0 ? "M" : "L"}${number(p.dx)} ${number(p.dy)}",
        if (closed) "Z",
      ].join(),
  ].join();
}

/// Renders [draw] at [size] pixels, supersampled.
Future<Uint8List> png(
  int size,
  void Function(Canvas canvas, double size) draw,
) async {
  const supersample = 4;
  final big = ui.PictureRecorder();
  draw(Canvas(big)..scale(supersample.toDouble()), size.toDouble());
  final ui.Picture picture = big.endRecording();
  final ui.Image image = await picture.toImage(
    size * supersample,
    size * supersample,
  );
  picture.dispose();
  final small = ui.PictureRecorder();
  Canvas(small).drawImageRect(
    image,
    Rect.fromLTWH(
      0,
      0,
      size * supersample.toDouble(),
      size * supersample.toDouble(),
    ),
    Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
    Paint()..filterQuality = FilterQuality.medium,
  );
  image.dispose();
  final ui.Picture smallPicture = small.endRecording();
  final ui.Image out = await smallPicture.toImage(size, size);
  smallPicture.dispose();
  final ByteData? bytes = await out.toByteData(format: ui.ImageByteFormat.png);
  out.dispose();
  return bytes!.buffer.asUint8List();
}

/// An .ico of PNG frames.
Uint8List ico(List<(int, Uint8List)> frames) {
  final header = ByteData(6 + 16 * frames.length)
    ..setUint16(2, 1, Endian.little)
    ..setUint16(4, frames.length, Endian.little);
  int offset = header.lengthInBytes;
  for (final (i, (size, data)) in frames.indexed) {
    final int e = 6 + 16 * i;
    header
      ..setUint8(e, size % 256)
      ..setUint8(e + 1, size % 256)
      ..setUint16(e + 4, 1, Endian.little)
      ..setUint16(e + 6, 32, Endian.little)
      ..setUint32(e + 8, data.length, Endian.little)
      ..setUint32(e + 12, offset, Endian.little);
    offset += data.length;
  }
  return (BytesBuilder()
        ..add(header.buffer.asUint8List())
        ..add([for (final (_, data) in frames) ...data]))
      .takeBytes();
}

void main() {
  final String? out = Platform.environment["LOOM_ICONS"];

  testWidgets("render icons", skip: out == null, (tester) async {
    await tester.runAsync(() async {
      void write(String path, List<int> bytes) => (File(
        "$out/$path",
      )..createSync(recursive: true)).writeAsBytesSync(bytes);
      void tile(Canvas c, double size, Color color) =>
          c.drawRect(Rect.fromLTWH(0, 0, size, size), Paint()..color = color);

      // Android: the adaptive foreground, also the splash icon, and the
      // legacy icon (a rounded white tile), per density. The knot reaches
      // 0.53 of its longer side from its centre, so at 56% of the 108 dp
      // canvas it stays inside the 66 dp safe circle (and ic_launcher_monochrome's
      // inset matches it).
      for (final (density, scale) in [
        ("mdpi", 1.0),
        ("hdpi", 1.5),
        ("xhdpi", 2.0),
        ("xxhdpi", 3.0),
        ("xxxhdpi", 4.0),
      ]) {
        final res = "android/app/src/main/res/mipmap-$density";
        write(
          "$res/ic_launcher_foreground.png",
          await png((108 * scale).round(), (c, s) => paintKnot(c, s, .56)),
        );
        write(
          "$res/ic_launcher.png",
          await png((48 * scale).round(), (c, s) {
            c.drawRRect(
              RRect.fromRectAndRadius(
                Rect.fromLTWH(0, 0, s, s),
                Radius.circular(s * .176),
              ),
              Paint()..color = white,
            );
            paintKnot(c, s, .78);
          }),
        );
      }

      // Web: the PWA icons, the maskable ones inside the safe zone (a circle
      // 80% across), and the touch icon. Those two have a dark tile, and a
      // white one for browsers that prefer light (web/index.html).
      for (final size in [192, 512]) {
        write(
          "web/icons/Icon-$size.png",
          await png(size, (c, s) => paintKnot(c, s, .92)),
        );
      }
      for (final (suffix, color) in [("", white), ("-dark", dark)]) {
        for (final size in [192, 512]) {
          write(
            "web/icons/Icon-maskable$suffix-$size.png",
            await png(size, (c, s) {
              tile(c, s, color);
              paintKnot(c, s, .72);
            }),
          );
        }
        write(
          "web/icons/apple-touch-icon$suffix.png",
          await png(180, (c, s) {
            tile(c, s, color);
            paintKnot(c, s, .8);
          }),
        );
      }

      // Favicons: the flat thread, full bleed.
      final List<(int, Uint8List)> frames = [
        for (final size in [16, 32, 48])
          (size, await png(size, (c, s) => paintFlat(c, s, 1))),
      ];
      for (final (size, data) in frames) {
        write("web/favicon-$size.png", data);
      }
      write("web/favicon.png", frames[1].$2);
      write("web/favicon.ico", ico(frames));
      final List<String> strokes = [
        for (final (points, color) in threadSegments())
          '<path stroke="#${hex(color)}" d="${pathData(100, 1, flatWidth, [points])}"/>',
      ];
      write(
        "web/favicon.svg",
        """
<?xml version="1.0" encoding="UTF-8"?>
<!-- The Loom knot as a flat thread for the browser tab, rendered by tool/render_icons.dart. -->
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">
<g fill="none" stroke-width="${number(pathScale(100, 1, flatWidth) * flatWidth)}" stroke-linecap="round" stroke-linejoin="round">
${strokes.join("\n")}
</g>
</svg>
"""
            .codeUnits,
      );

      // Android: the white silhouette for notifications and, inset, themed
      // icons.
      write(
        "android/app/src/main/res/drawable/loom_icon.xml",
        """
<?xml version="1.0" encoding="utf-8"?>
<!-- The Loom knot as a white silhouette, for notifications. Rendered by
     tool/render_icons.dart. -->
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp" android:height="24dp"
    android:viewportWidth="24" android:viewportHeight="24">
    <path
        android:fillColor="#FFFFFFFF"
        android:fillType="evenOdd"
        android:pathData="${pathData(24, 22 / 24, silhouetteWidth, polygons(silhouette(), .004), closed: true)}" />
</vector>
"""
            .codeUnits,
      );
    });
  });
}
