import "dart:math" as math;

import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DiagnosticsProperty;
import "package:material_ui/material_ui.dart";

import "../../../app/loom_theme.dart";

/// Renders the active theme's subtle conversation background behind [child].
///
/// Solid themes and high-contrast accessibility mode paint nothing extra.
class ChatBackground extends StatelessWidget {
  const new({required this.child, this.spec, super.key});

  final Widget child;

  /// Optional override used by theme swatch previews.
  final ChatBackgroundSpec? spec;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<ChatBackgroundSpec?>("spec", spec));
  }

  @override
  Widget build(BuildContext context) {
    final LoomChatStyle style = LoomChatStyle.of(context);
    final ChatBackgroundSpec bg = spec ?? style.background;
    if (bg.kind == ChatBackgroundKind.solid ||
        bg.intensity <= 0.005 ||
        MediaQuery.highContrastOf(context)) {
      return child;
    }
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final night = scheme.brightness == Brightness.dark;
    final Color tint = bg.tintFor(night: night) ?? scheme.primary;
    final Color accent = scheme.tertiary;
    return RepaintBoundary(
      child: CustomPaint(
        painter: _ChatBackgroundPainter(
          kind: bg.kind,
          surface: scheme.surface,
          tint: tint,
          secondaryTint: accent,
          intensity: bg.intensity.clamp(0, 1),
          night: night,
        ),
        child: child,
      ),
    );
  }
}

class _ChatBackgroundPainter extends CustomPainter {
  const new({
    required this.kind,
    required this.surface,
    required this.tint,
    required this.secondaryTint,
    required this.intensity,
    required this.night,
  });

  final ChatBackgroundKind kind;
  final Color surface;
  final Color tint;
  final Color secondaryTint;
  final double intensity;
  final bool night;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final Rect bounds = Offset.zero & size;
    switch (kind) {
      case ChatBackgroundKind.solid:
        return;
      case ChatBackgroundKind.gradient:
        // Blend smoothly from plain surface at the top so the chat header never
        // meets a harsh seam.
        final double peak = (night ? 0.24 : 0.18) * intensity;
        final double mid = peak * 0.45;
        canvas.drawRect(
          bounds,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomRight,
              stops: const [0, 0.36, 1],
              colors: [
                surface.withValues(alpha: 0),
                tint.withValues(alpha: mid),
                tint.withValues(alpha: peak),
              ],
            ).createShader(bounds),
        );
      case ChatBackgroundKind.mesh:
        final double a = (night ? 0.22 : 0.17) * intensity;
        final double b = (night ? 0.16 : 0.12) * intensity;
        final double r1 = math.max(size.width, size.height) * 0.72;
        final double r2 = math.max(size.width, size.height) * 0.65;
        final c1 = Offset(size.width * 0.85, size.height * 0.26);
        final c2 = Offset(size.width * 0.14, size.height * 0.78);
        canvas
          ..drawRect(
            bounds,
            Paint()
              ..shader = RadialGradient(
                colors: [
                  tint.withValues(alpha: a),
                  tint.withValues(alpha: 0),
                ],
              ).createShader(Rect.fromCircle(center: c1, radius: r1)),
          )
          ..drawRect(
            bounds,
            Paint()
              ..shader = RadialGradient(
                colors: [
                  secondaryTint.withValues(alpha: b),
                  secondaryTint.withValues(alpha: 0),
                ],
              ).createShader(Rect.fromCircle(center: c2, radius: r2)),
          );
      case ChatBackgroundKind.dots:
        final double alpha = (night ? 0.16 : 0.14) * intensity;
        const step = 20.0;
        const radius = 1.15;
        final paint = Paint()
          ..color = tint.withValues(alpha: alpha)
          ..style = PaintingStyle.fill;
        for (double y = step / 2; y < size.height; y += step) {
          final double rowFade = (y / 48).clamp(0.15, 1.0);
          paint.color = tint.withValues(alpha: alpha * rowFade);
          for (double x = step / 2; x < size.width; x += step) {
            canvas.drawCircle(Offset(x, y), radius, paint);
          }
        }
      case ChatBackgroundKind.diagonal:
        final double alpha = (night ? 0.13 : 0.11) * intensity;
        const spacing = 18.0;
        final paint = Paint()
          ..color = tint.withValues(alpha: alpha)
          ..strokeWidth = 1
          ..style = PaintingStyle.stroke;
        final double span = size.width + size.height;
        canvas
          ..save()
          ..clipRect(bounds);
        for (double offset = -size.height; offset < span; offset += spacing) {
          canvas.drawLine(
            Offset(offset, size.height),
            Offset(offset + size.height, 0),
            paint,
          );
        }
        canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_ChatBackgroundPainter old) =>
      old.kind != kind ||
      old.surface != surface ||
      old.tint != tint ||
      old.secondaryTint != secondaryTint ||
      old.intensity != intensity ||
      old.night != night;
}

/// Speech-bubble shape with a subtle curved OpenBubbles / iOS bottom tail on
/// the sender's side.
@immutable
class TailedBubbleBorder extends OutlinedBorder {
  const new({
    required this.own,
    required this.radius,
    required this.topCorner,
    this.tailWidth = 6,
    super.side = BorderSide.none,
  });

  final bool own;
  final double radius;
  final double topCorner;
  final double tailWidth;

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.all(side.width);

  @override
  TailedBubbleBorder copyWith({BorderSide? side}) => TailedBubbleBorder(
    own: own,
    radius: radius,
    topCorner: topCorner,
    tailWidth: tailWidth,
    side: side ?? this.side,
  );

  @override
  ShapeBorder scale(double t) => TailedBubbleBorder(
    own: own,
    radius: radius * t,
    topCorner: topCorner * t,
    tailWidth: tailWidth * t,
    side: side.scale(t),
  );

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) => _path(rect);

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      _path(rect.deflate(side.width));

  Path _path(Rect rect) {
    final double tw = math.min(tailWidth, rect.width * 0.25);
    final double bodyW = math.max(1, rect.width - tw);
    final double maxR = math.min(bodyW / 2, rect.height / 2);
    final double r = radius.clamp(4, maxR);
    final double tr = topCorner.clamp(2, maxR);

    final double l = rect.left;
    final double t = rect.top;
    final double right = rect.right;
    final double b = rect.bottom;

    if (own) {
      final double bx = right - tw;
      final double bottomReturn = math.min(bodyW - r, math.max(r, 13));
      final double tailRise = math.min(11, rect.height * 0.45);
      return Path()
        ..moveTo(l + r, t)
        ..lineTo(bx - tr, t)
        ..quadraticBezierTo(bx, t, bx, t + tr)
        ..lineTo(bx, b - tailRise)
        ..cubicTo(
          bx,
          b - tailRise * 0.45,
          bx + tw * 0.38,
          b - 1.2,
          right,
          b - 0.5,
        )
        ..quadraticBezierTo(right + 0.2, b, right - 1.2, b)
        ..cubicTo(bx + tw * 0.2, b, bx - 2.4, b - 0.9, bx - 5.2, b - 3.2)
        ..cubicTo(bx - 7.6, b - 0.9, bx - 10.2, b, bx - bottomReturn, b)
        ..lineTo(l + r, b)
        ..quadraticBezierTo(l, b, l, b - r)
        ..lineTo(l, t + r)
        ..quadraticBezierTo(l, t, l + r, t)
        ..close();
    } else {
      final double bx = l + tw;
      final double bottomReturn = math.min(bodyW - r, math.max(r, 13));
      final double tailRise = math.min(11, rect.height * 0.45);
      return Path()
        ..moveTo(bx + tr, t)
        ..lineTo(right - r, t)
        ..quadraticBezierTo(right, t, right, t + r)
        ..lineTo(right, b - r)
        ..quadraticBezierTo(right, b, right - r, b)
        ..lineTo(bx + bottomReturn, b)
        ..cubicTo(bx + 10.2, b, bx + 7.6, b - 0.9, bx + 5.2, b - 3.2)
        ..cubicTo(bx + 2.4, b - 0.9, bx - tw * 0.2, b, l + 1.2, b)
        ..quadraticBezierTo(l - 0.2, b, l, b - 0.5)
        ..cubicTo(
          bx - tw * 0.38,
          b - 1.2,
          bx,
          b - tailRise * 0.45,
          bx,
          b - tailRise,
        )
        ..lineTo(bx, t + tr)
        ..quadraticBezierTo(bx, t, bx + tr, t)
        ..close();
    }
  }

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    if (side.style == BorderStyle.none || side.width == 0) return;
    canvas.drawPath(_path(rect.deflate(side.width / 2)), side.toPaint());
  }

  @override
  bool operator ==(Object other) =>
      other is TailedBubbleBorder &&
      other.own == own &&
      other.radius == radius &&
      other.topCorner == topCorner &&
      other.tailWidth == tailWidth &&
      other.side == side;

  @override
  int get hashCode => Object.hash(own, radius, topCorner, tailWidth, side);

  @override
  String toString() =>
      "TailedBubbleBorder(own: $own, radius: $radius, topCorner: $topCorner)";
}
