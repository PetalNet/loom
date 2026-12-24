import "dart:ui" as ui;

import "package:material_ui/material_ui.dart";

/// How far into the message bar history is still visible (#392). The bar's
/// glass and the scaffold ramp behind it both finish here, well inside the
/// 48 dp bar, so a message is gone before the bar's bottom edge.
const barFadeDepth = 32.0;

/// The bar's fill at its top edge. Glassy, never transparent.
const _topAlpha = .62;
const _steps = 8;

/// The message bar's fill from its top edge down to [barFadeDepth]: [surface]
/// thinned at the top and easing to solid, with no step where it ends.
List<Color> barGlassColors(Color surface) => [
  for (var i = 0; i <= _steps; i++)
    surface.withValues(
      alpha:
          _topAlpha + (1 - _topAlpha) * Curves.easeInOut.transform(i / _steps),
    ),
];

/// The message bar's surface: Material 3's surfaceContainer, with a very
/// slight glass at its top edge so history reads as passing into the bar
/// (#392; Apple's Liquid Glass, applied only slightly). Below [barFadeDepth]
/// it is the plain solid surface.
///
/// The caller clips it to the bar's shape.
class BarGlass extends StatelessWidget {
  const new({required this.child, super.key});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ui.Color surface = Theme.of(context).colorScheme.surfaceContainer;
    // High contrast asks for solid surfaces.
    if (MediaQuery.highContrastOf(context)) {
      return ColoredBox(color: surface, child: child);
    }
    return BackdropFilter(
      filter: ui.ImageFilter.blur(sigmaX: 3, sigmaY: 3),
      child: CustomPaint(painter: _GlassFill(surface), child: child),
    );
  }
}

class _GlassFill extends CustomPainter {
  const new(this.surface);
  final Color surface;

  @override
  void paint(Canvas canvas, Size size) {
    // A fixed depth in pixels however tall the bar grows (reply bar, staged
    // photos, a long draft): the last colour, solid, runs on below it.
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: barGlassColors(surface),
        ).createShader(Rect.fromLTWH(0, 0, size.width, barFadeDepth)),
    );
  }

  @override
  bool shouldRepaint(_GlassFill old) => old.surface != surface;
}
