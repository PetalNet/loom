// Renders Loom's app and browser icons from the formed knot
// (lib/src/components/knot/), into web/ and android/:
//
//   LOOM_ICONS=. flutter test tool/render_icons.dart
//
// LOOM_ICONS is the ui/ directory to write into. The launcher, launch
// screen, PWA and touch icons draw the knot as the app does (WeavePainter).
// The favicons draw it as a flat thread, so it still reads at 16 px. The
// Android silhouettes (notifications, themed icons) are one colour, so the
// strand below is cut where another passes over it.
//
// Every one but the notification icon takes its thread's width from
// knotThread, for the size the knot has on screen: in dp, so all densities of
// an icon share one drawing. The notification icon has a lighter thread of its
// own, for the reason given at silhouetteNotification.
//
// test/icons_test.dart checks the files committed against these numbers.
import "dart:io";
import "dart:math" as math;
import "dart:typed_data";
import "dart:ui" as ui;

import "package:checks/checks.dart";
import "package:flutter/painting.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/components/knot/knot_mesh.dart";
import "package:loom_ui_shell/src/components/knot/knot_model.dart";
import "package:loom_ui_shell/src/components/knot/knot_weight.dart";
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

/// The knot as the app paints it, for a canvas that is [dp] across on screen
/// however many pixels it is rendered at.
void paintKnot(Canvas canvas, double size, double fill, {required double dp}) {
  // WeavePainter's guide in a 1000 square: an extent of 660, centred 5 above
  // the middle.
  const square = 1000.0;
  const extent = 660.0;
  final double tubeRadius = knotThread(fill * dp) / 2;
  final ui.Rect knot = bounds(tubeRadius);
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
    tubeRadius: tubeRadius,
  ).paint(canvas, const Size.square(square));
  canvas.restore();
}

/// How far the thread reaches from the middle of the knot, over the knot's
/// longer side, for a knot [size] dp across.
double reach(double size) {
  final double radius = knotThread(size) / 2;
  final ui.Rect knot = bounds(radius);
  final double farthest = centreline
      .map((p) => (p.xy - knot.center).distance)
      .reduce(math.max);
  return (farthest + radius) / math.max(knot.width, knot.height);
}

/// The width of the flat thread in the favicons, in knot units. A tab shows
/// every one of them 16 dp across; the 32 and 48 px files and the SVG are the
/// same icon for denser screens, so they do not get a lighter thread.
final double flatWidth = knotThread(16);

/// The notification icon: 24 dp, the knot 22 of them. A cut is its
/// `clearance` wide either side of the strand on top.
///
/// The thread is about 1.5 dp, lighter than knotThread's .085 for this size:
/// the cuts take their room from the openings, and at 24 px a wider thread
/// fills the small ones in.
const double notificationFill = 22 / 24;
const ({double clearance, double width}) silhouetteNotification = (
  width: .07,
  clearance: .026,
);

/// The launcher icon's canvas: 108 units, of which a 48 dp icon shows the
/// middle 72, so the whole canvas is 72 dp across.
const launcherFill = .56;
const launcherDp = 72.0;

/// The knot's share of the launch screen's icon.
const launchFill = .56;

/// The themed icon: the colour launcher knot's size, place and thread.
final ({double clearance, double width}) silhouetteThemed = (
  width: knotThread(launcherDp * launcherFill),
  clearance: .022,
);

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

/// How far along a strand from index [i], back and on, a band [width] wide
/// still touches a band [across] wide along another about index [j], in
/// indices. Measured on the strands themselves, since they curve.
(int, int) overlap(int i, double width, int j, double across) {
  final int n = centreline.length - 1;
  Offset xy(int i) => centreline[i % n].xy;
  // Well past the longest crossing, short of the strand's next one round.
  const near = 48;
  bool touches(int k) {
    final ui.Offset tangent = xy(k + 1) - xy(k - 1);
    final ui.Offset side =
        Offset(-tangent.dy, tangent.dx) / tangent.distance * (width / 2);
    return [-1.0, -.5, 0.0, .5, 1.0].any((s) {
      final ui.Offset p = xy(k) + side * s;
      for (int m = j - near; m <= j + near; m++) {
        if ((xy(m) - p).distance < across / 2) return true;
      }
      return false;
    });
  }

  var back = 1;
  while (touches(i - back)) {
    back++;
  }
  var on = 1;
  while (touches(i + on)) {
    on++;
  }
  // The distance is to the other strand's points, not the line between them.
  return (back + 1, on + 1);
}

/// The knot as one colour: the thread [width] wide, the strand below cut
/// [clearance] either side of another that passes over it, along edges
/// parallel to the strand on top.
Path silhouette({required double width, required double clearance}) {
  final int n = centreline.length - 1;
  Offset xy(int i) => centreline[i % n].xy;
  // Per crossing: the indices of the lower strand the cut covers, from and
  // to, and the band around the top strand to cut away.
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
      // The band goes as far as it covers the lower strand and no further, or
      // it would bite into a neighbour.
      final double band = width + 2 * clearance;
      final (int back, int on) = overlap(top, band, under, width);
      final (int from, int to) = overlap(under, width, top, band);
      cuts.add((under - from, under + to, ribbon(top - back, top + on, band)));
    }
  }
  // The thread in short pieces, each cut only where it is the lower strand.
  const piece = 20;
  var shape = Path();
  for (var k = 0; k < n; k += piece) {
    ui.Path part = ribbon(k, k + piece + 1, width);
    for (final (from, to, band) in cuts) {
      // Whether k..k + piece + 1 meets from..to, on the closed thread.
      if ((k + piece + 1 - from) % n <= to - from + piece + 1) {
        part = Path.combine(PathOperation.difference, part, band);
      }
    }
    shape = Path.combine(PathOperation.union, shape, part);
  }
  return shape;
}

/// [path]'s contours as closed polygons within [tolerance] knot units of it.
List<List<Offset>> polygons(Path path, double tolerance) => [
  for (final contour in path.computeMetrics())
    simplify([
      for (var d = 0.0; d < contour.length; d += .001)
        contour.getTangentForOffset(d)!.position,
    ], tolerance),
];

/// The fewest of [points] that stay within [tolerance] of the rest
/// (Douglas-Peucker), so corners are kept and straight runs cost nothing.
List<Offset> simplify(List<Offset> points, double tolerance) {
  final ui.Offset from = points.first;
  final ui.Offset line = points.last - from;
  var farthest = 0;
  var most = tolerance;
  for (var i = 1; i < points.length - 1; i++) {
    final ui.Offset p = points[i] - from;
    final double along = line.distanceSquared == 0
        ? 0
        : ((p.dx * line.dx + p.dy * line.dy) / line.distanceSquared).clamp(
            0,
            1,
          );
    final double off = (p - line * along).distance;
    if (off > most) {
      most = off;
      farthest = i;
    }
  }
  if (farthest == 0) return [from, points.last];
  return [
    ...simplify(points.sublist(0, farthest + 1), tolerance),
    ...simplify(points.sublist(farthest), tolerance).skip(1),
  ];
}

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

/// An Android vector [dp] across of the knot as a white silhouette.
String vector(
  String comment,
  double dp,
  double fill,
  ({double width, double clearance}) thread,
) {
  final String size = number(dp);
  final List<List<Offset>> parts = polygons(
    silhouette(width: thread.width, clearance: thread.clearance),
    .0002,
  );
  // Ten crossings cut the thread into ten pieces. Fewer is a cut bridged,
  // more a sliver left in one.
  check(because: comment, parts).length.equals(10);
  final String path = pathData(dp, fill, thread.width, parts, closed: true);
  // aapt2 replaces a longer string with "STRING_TOO_LARGE".
  check(because: comment, path.length).isLessThan(32768);
  return """
<?xml version="1.0" encoding="utf-8"?>
<!-- $comment
     Rendered by tool/render_icons.dart. -->
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="${size}dp" android:height="${size}dp"
    android:viewportWidth="$size" android:viewportHeight="$size">
    <path
        android:fillColor="#FFFFFFFF"
        android:fillType="evenOdd"
        android:pathData="$path" />
</vector>
""";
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

      // Android, per density: the adaptive foreground, inside the 66 dp safe
      // circle of its 108 dp canvas; the legacy icon, a rounded white tile;
      // and the launch screens. From Android 12 the system draws that one
      // 288 dp across and shows a circle of 192 dp; before, launch_background
      // draws it at 144 dp. Both are clear behind, on splash_background,
      // which has a light and a dark value.
      check(108 * launcherFill * reach(launcherDp * launcherFill))
          .isLessThan(66 / 2);
      check(288 * launchFill * reach(288 * launchFill)).isLessThan(192 / 2);
      for (final (density, scale) in [
        ("mdpi", 1.0),
        ("hdpi", 1.5),
        ("xhdpi", 2.0),
        ("xxhdpi", 3.0),
        ("xxxhdpi", 4.0),
      ]) {
        const main = "android/app/src/main/res";
        final res = "$main/mipmap-$density";
        write(
          "$res/ic_launcher_foreground.png",
          await png(
            (108 * scale).round(),
            (c, s) => paintKnot(c, s, launcherFill, dp: launcherDp),
          ),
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
            paintKnot(c, s, .78, dp: 48);
          }),
        );
        for (final (name, dp) in [
          ("launch_knot", 288.0),
          ("launch_knot_legacy", 144.0),
        ]) {
          write(
            "$main/drawable-$density/$name.png",
            await png(
              (dp * scale).round(),
              (c, s) => paintKnot(c, s, launchFill, dp: dp),
            ),
          );
        }
      }

      // Web: the PWA icons, the maskable ones inside the safe zone (a circle
      // 80% across), and the touch icon. A home screen shows the first 48 dp
      // across whatever the file's size, the middle 48 of a maskable one's
      // 60, and the touch icon at 60. Those two have a dark tile, and a
      // white one for browsers that prefer light (web/index.html).
      check(.72 * reach(60 * .72)).isLessThan(.8 / 2);
      for (final size in [192, 512]) {
        write(
          "web/icons/Icon-$size.png",
          await png(size, (c, s) => paintKnot(c, s, .92, dp: 48)),
        );
      }
      for (final (suffix, color) in [("", white), ("-dark", dark)]) {
        for (final size in [192, 512]) {
          write(
            "web/icons/Icon-maskable$suffix-$size.png",
            await png(size, (c, s) {
              tile(c, s, color);
              paintKnot(c, s, .72, dp: 60);
            }),
          );
        }
        write(
          "web/icons/apple-touch-icon$suffix.png",
          await png(180, (c, s) {
            tile(c, s, color);
            paintKnot(c, s, .8, dp: 60);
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

      // Android: the white silhouettes for notifications and themed icons.
      write(
        "android/app/src/main/res/drawable/loom_icon.xml",
        vector(
          "The Loom knot as a white silhouette, for notifications.",
          24,
          notificationFill,
          silhouetteNotification,
        ).codeUnits,
      );
      write(
        "android/app/src/main/res/drawable/ic_launcher_monochrome.xml",
        vector(
          "The launcher's knot as a silhouette, for Android 13 themed icons: "
          "the\n     colour knot's size, place and thread.",
          108,
          launcherFill,
          silhouetteThemed,
        ).codeUnits,
      );
    });
  });
}
