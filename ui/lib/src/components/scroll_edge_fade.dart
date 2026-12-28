import "package:flutter/foundation.dart";
import "package:material_ui/material_ui.dart";

import "../app/theme.dart";

/// Draws [controller]'s vertical scrollbar over [child], a stack of a
/// scroll view and its [HeaderShadow] and [ScrollEdgeFade]. The scroll view's
/// own scrollbar would be under them: turn that off with [none].
class UnfadedScrollbar extends StatelessWidget {
  const new({
    required this.controller,
    required this.child,
    this.overhang = 0,
    this.scrolls = true,
    super.key,
  });
  final ScrollController controller;
  final Widget child;

  /// How far the scroll view runs past the stack's bottom edge, where the
  /// scrollbar stops.
  final double overhang;

  /// Whether [child] has its scroll view now. A scrollbar left over one that
  /// is gone would have nothing to draw, and asserts as it fades.
  final bool scrolls;

  /// The scroll view's behavior, without the scrollbar.
  static ScrollBehavior none(BuildContext context) =>
      ScrollConfiguration.of(context).copyWith(scrollbars: false);

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<ScrollController>("controller", controller))
      ..add(DoubleProperty("overhang", overhang))
      ..add(FlagProperty("scrolls", value: scrolls, ifFalse: "no scroll view"));
  }

  @override
  Widget build(BuildContext context) {
    if (!scrolls) return child;
    final MediaQueryData media = MediaQuery.of(context);
    // The scrollbar takes its insets from the media padding.
    return MediaQuery(
      data: media.copyWith(
        padding: media.padding + EdgeInsets.only(bottom: overhang),
      ),
      child: Builder(
        builder: (c) => ScrollConfiguration.of(c).buildScrollbar(
          c,
          MediaQuery(data: media, child: child),
          ScrollableDetails.vertical(controller: controller),
        ),
      ),
    );
  }
}

/// The shadow of a header over the list that scrolls under it, at the top of a
/// stack: Material 3's elevation level 2, where an app bar is on scroll. It
/// shows as far as the list has gone [behind], and takes no input.
class HeaderShadow extends StatelessWidget {
  const new({required this.behind, super.key});

  /// How far the list has gone under the header, from 0 to 1.
  final ValueListenable<double> behind;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(
      DiagnosticsProperty<ValueListenable<double>>("behind", behind),
    );
  }

  @override
  Widget build(BuildContext context) => Positioned(
    top: 0,
    left: 0,
    right: 0,
    height: 16,
    child: IgnorePointer(
      child: CustomPaint(
        painter: _HeaderShadowPainter(behind, context.elevation(2)),
      ),
    ),
  );
}

class _HeaderShadowPainter extends CustomPainter {
  const new(this.behind, this.shadows) : super(repaint: behind);
  final ValueListenable<double> behind;
  final List<BoxShadow> shadows;

  @override
  void paint(Canvas canvas, Size size) {
    if (behind.value == 0) return;
    // Not smoothed, as the list's own clip is not: an edge between two device
    // pixels would otherwise leave a line of the list out of the shadow. The
    // header runs past both sides, so the shadow has no corners.
    canvas.clipRect(Offset.zero & size, doAntiAlias: false);
    final header = Rect.fromLTRB(-32, -64, size.width + 32, 0);
    for (final BoxShadow s in shadows) {
      canvas.drawRect(
        header.shift(s.offset).inflate(s.spreadRadius),
        s.toPaint()
          ..color = s.color.withValues(alpha: s.color.a * behind.value),
      );
    }
  }

  @override
  bool shouldRepaint(_HeaderShadowPainter oldDelegate) =>
      oldDelegate.behind != behind || !listEquals(oldDelegate.shadows, shadows);
}

/// Dims scrolling content toward the bottom edge, so that it reads as sliding
/// under what is there. It takes no input.
///
/// Content is still visible at the edge itself: it goes under, and does not
/// dissolve. Only behind a [clearance] is it gone.
///
/// The blend eases in and out rather than ramping linearly, so
/// the content has no visible edge where the fade starts or ends (Eli 12-05:
/// a linear fade "ramps slowly and then cuts off hard").
class ScrollEdgeFade extends StatelessWidget {
  const new({
    required this.extent,
    this.clearance = 0,
    this.overhang = 0,
    super.key,
  });
  final double extent;
  // A nonzero clearance adds a solid band for floating controls. The extent
  // includes that band.
  final double clearance;

  /// How far the fade reaches past the stack's bottom edge, under controls
  /// painted after the stack.
  final double overhang;

  static const _steps = 8;

  /// How much of the scaffold covers content at an edge it slides under.
  static const _depth = .6;

  /// How far the covered end runs past the scroll view's edge. An edge between
  /// two device pixels only partly covers the pixel it crosses, while the
  /// scroll view's clip fills it, so content would show there as a line.
  static const _bleed = 1.0;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DoubleProperty("extent", extent))
      ..add(DoubleProperty("clearance", clearance))
      ..add(DoubleProperty("overhang", overhang));
  }

  @override
  Widget build(BuildContext context) {
    final Color surface = Theme.of(context).scaffoldBackgroundColor;
    final double most = clearance > 0 ? 1 : _depth;
    final double height = extent + _bleed;
    final double solid = (clearance + _bleed) / height;
    return Positioned(
      bottom: -overhang - _bleed,
      left: 0,
      right: 0,
      height: height,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: [
                for (var i = 0; i <= _steps; i++)
                  surface.withValues(
                    alpha: most * (1 - Curves.easeInOut.transform(i / _steps)),
                  ),
              ],
              stops: [
                for (var i = 0; i <= _steps; i++)
                  solid + (1 - solid) * i / _steps,
              ],
            ),
          ),
        ),
      ),
    );
  }
}
