import "dart:math" as math;
import "dart:ui" as ui;

import "package:flutter/foundation.dart";
import "package:material_ui/material_ui.dart";

import "formation.dart";

/// The Loom knot mark: the motion lab's formed knot at rest ([formedKnot]),
/// cropped to the knot and scaled to fit [size].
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

  /// The knot is tessellated once, in a 200 square, where its tube spans
  /// these bounds: an extent of 132 centred at (100, 95).
  static const _canvas = Size.square(200);
  static const _bounds = Rect.fromLTRB(35, 35, 165, 149);

  static final ui.Picture _picture = () {
    final recorder = ui.PictureRecorder();
    formedKnot(const Color(0x00000000)).paint(Canvas(recorder), _canvas);
    return recorder.endRecording();
  }();

  @override
  void paint(Canvas canvas, Size size) {
    final double scale = math.min(
      size.width / _bounds.width,
      size.height / _bounds.height,
    );
    canvas
      ..save()
      ..translate(size.width / 2, size.height / 2)
      ..scale(scale)
      ..translate(-_bounds.center.dx, -_bounds.center.dy)
      ..drawPicture(_picture)
      ..restore();
  }

  @override
  bool shouldRepaint(_Knot oldDelegate) => false;
}
