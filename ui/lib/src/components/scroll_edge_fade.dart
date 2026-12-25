import "package:flutter/foundation.dart";
import "package:material_ui/material_ui.dart";

/// Draws [controller]'s vertical scrollbar over [child], a stack of a
/// scroll view and its [ScrollEdgeFade]s. The scroll view's own scrollbar
/// would be under the fades: turn that off with [none].
class UnfadedScrollbar extends StatelessWidget {
  const new({
    required this.controller,
    required this.child,
    this.overhang = 0,
    super.key,
  });
  final ScrollController controller;
  final Widget child;

  /// How far the scroll view runs past the stack's bottom edge, where the
  /// scrollbar stops.
  final double overhang;

  /// The scroll view's behavior, without the scrollbar.
  static ScrollBehavior none(BuildContext context) =>
      ScrollConfiguration.of(context).copyWith(scrollbars: false);

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<ScrollController>("controller", controller))
      ..add(DoubleProperty("overhang", overhang));
  }

  @override
  Widget build(BuildContext context) {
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

/// Dims scrolling content toward an edge, so that it reads as sliding under
/// what is there. It takes no input.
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
    this.bottom = false,
    this.overhang = 0,
    super.key,
  });
  final double extent;
  // A nonzero clearance puts the fade at the bottom with a solid band for
  // floating controls. The extent includes that band.
  final double clearance;

  /// A bottom fade without a solid band.
  final bool bottom;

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
      ..add(DiagnosticsProperty<bool>("bottom", bottom))
      ..add(DoubleProperty("overhang", overhang));
  }

  @override
  Widget build(BuildContext context) {
    final Color surface = Theme.of(context).scaffoldBackgroundColor;
    final bool bottom = this.bottom || clearance > 0 || overhang > 0;
    final double most = clearance > 0 ? 1 : _depth;
    final double height = extent + _bleed;
    final double solid = (clearance + _bleed) / height;
    return Positioned(
      top: bottom ? null : -_bleed,
      bottom: bottom ? -overhang - _bleed : null,
      left: 0,
      right: 0,
      height: height,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: bottom ? Alignment.bottomCenter : Alignment.topCenter,
              end: bottom ? Alignment.topCenter : Alignment.bottomCenter,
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
