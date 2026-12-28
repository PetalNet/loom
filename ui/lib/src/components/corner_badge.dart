import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DoubleProperty;
import "package:material_ui/material_ui.dart";

/// A small round badge on a corner of a face: that it is an agent's (#439),
/// or what protects its chat (#414).
class CornerBadge extends StatelessWidget {
  const new({
    required this.size,
    required this.color,
    required this.child,
    super.key,
  });
  final double size;
  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext c) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: color,
      shape: BoxShape.circle,
      // A ring in the surface's colour sets it off.
      border: Border.all(color: Theme.of(c).colorScheme.surface, width: 1.5),
    ),
    alignment: Alignment.center,
    child: child,
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DoubleProperty("size", size))
      ..add(ColorProperty("color", color));
  }
}
