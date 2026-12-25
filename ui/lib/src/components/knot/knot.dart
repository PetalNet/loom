import "dart:math" as math;
import "dart:ui" as ui;

import "package:flutter/foundation.dart";
import "package:material_ui/material_ui.dart";

import "knot_model.dart";
import "knot_weight.dart";
import "network_palette.dart";
import "weave_painter.dart";

/// The Loom knot mark: the motion lab's knot at rest, cropped to the knot and
/// scaled to fit [size], its thread as thick as that size needs
/// ([knotThread]).
class Knot extends StatelessWidget {
  const new({required this.size, super.key});
  final double size;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: const _Knot());

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DoubleProperty("size", size));
  }
}

class _Knot extends CustomPainter {
  const new();

  /// The knot is tessellated in a 200 square, where its centreline spans
  /// [_extent] about [_centre], once for each thickness of thread. Rounded, so
  /// a knot that changes size does not keep a picture for every frame.
  static const _canvas = Size.square(200);
  static const double _extent = 132;
  static const _centre = Offset(100, 95);
  static final _pictures = <double, ui.Picture>{};

  static ui.Picture _picture(double thread) =>
      _pictures.putIfAbsent(thread, () {
        final recorder = ui.PictureRecorder();
        WeavePainter(
          1,
          const Color(0x00000000),
          colors: loomThreadPalette,
          tubeRadius: thread / 2,
        ).paint(Canvas(recorder), _canvas);
        return recorder.endRecording();
      });

  /// The centreline's bounds in that square.
  static final Rect _centreline = () {
    double left = double.infinity;
    double top = double.infinity;
    double right = -double.infinity;
    double bottom = -double.infinity;
    for (var i = 0; i < 960; i++) {
      final Offset p = _centre + LoomKnot.point(i / 960).xy * _extent;
      left = math.min(left, p.dx);
      top = math.min(top, p.dy);
      right = math.max(right, p.dx);
      bottom = math.max(bottom, p.dy);
    }
    return Rect.fromLTRB(left, top, right, bottom);
  }();

  @override
  void paint(Canvas canvas, Size size) {
    final double thread =
        (knotThread(size.shortestSide) * 1000).roundToDouble() / 1000;
    final Rect knot = _centreline.inflate(_extent * thread / 2);
    final double scale = math.min(
      size.width / knot.width,
      size.height / knot.height,
    );
    canvas
      ..save()
      ..translate(size.width / 2, size.height / 2)
      ..scale(scale)
      ..translate(-knot.center.dx, -knot.center.dy)
      ..drawPicture(_picture(thread))
      ..restore();
  }

  @override
  bool shouldRepaint(_Knot oldDelegate) => false;
}
