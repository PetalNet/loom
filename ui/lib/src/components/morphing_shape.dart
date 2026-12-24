import "dart:math" as math;

import "package:flutter/foundation.dart";
import "package:material_ui/material_ui.dart";

/// M3 Expressive's loading indicator in small: one shape turning into the
/// next. Still while not [moving] or with animations off.
class MorphingShape extends StatefulWidget {
  const new({
    required this.color,
    required this.moving,
    this.size = 20,
    super.key,
  });
  final Color color;
  final bool moving;
  final double size;

  @override
  State<MorphingShape> createState() => _MorphingShapeState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(ColorProperty("color", color))
      ..add(FlagProperty("moving", value: moving, ifTrue: "moving"))
      ..add(DoubleProperty("size", size));
  }
}

class _MorphingShapeState extends State<MorphingShape>
    with SingleTickerProviderStateMixin {
  late final _turn = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3200),
  );

  void _sync() {
    if (widget.moving && !MediaQuery.disableAnimationsOf(context)) {
      if (!_turn.isAnimating) _turn.repeat();
    } else {
      _turn.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(MorphingShape old) {
    super.didUpdateWidget(old);
    if (old.moving != widget.moving) _sync();
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: RepaintBoundary(
      child: CustomPaint(
        size: Size.square(widget.size),
        painter: _ShapePainter(_turn, widget.color),
      ),
    ),
  );
}

class _ShapePainter extends CustomPainter {
  const new(this.turn, this.color) : super(repaint: turn);
  final Animation<double> turn;
  final Color color;

  /// How many bumps each shape has, and how deep they are.
  static const _shapes = [(4, .12), (8, .1), (2, .2), (5, .13)];

  @override
  void paint(Canvas canvas, Size size) {
    final double at = turn.value * _shapes.length;
    final (int, double) from = _shapes[at.floor() % _shapes.length];
    final (int, double) to = _shapes[(at.floor() + 1) % _shapes.length];
    // Rests on each shape, then hurries to the next.
    final double t = Curves.easeInOutCubicEmphasized.transform(at - at.floor());
    final path = Path();
    const points = 72;
    for (var i = 0; i < points; i++) {
      final double angle = i * 2 * math.pi / points;
      final double wave =
          from.$2 * (1 - t) * math.cos(from.$1 * angle) +
          to.$2 * t * math.cos(to.$1 * angle);
      final double r = size.shortestSide / 2 * .86 * (1 + wave);
      final double spin = angle + turn.value * 2 * math.pi;
      final double x = size.width / 2 + r * math.cos(spin);
      final double y = size.height / 2 + r * math.sin(spin);
      i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
    }
    canvas.drawPath(path..close(), Paint()..color = color);
  }

  @override
  bool shouldRepaint(_ShapePainter old) =>
      old.turn != turn || old.color != color;
}
