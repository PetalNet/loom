import "dart:math" as math;

import "package:flutter/rendering.dart";
import "package:flutter/widgets.dart";

/// Call as the content of [context] is about to grow by [growth] on its own
/// (or shrink, below zero), in the same frame. A chat lays out from the
/// bottom, so a bubble that grows would push everything above it up; this
/// keeps its top, and what is being read, where it is.
///
/// At the newest message the list stays at the bottom, as for any new
/// message. A drag or fling in progress carries on.
void holdPlace(BuildContext context, double growth) {
  if (growth == 0) return;
  final ScrollableState? scrollable = Scrollable.maybeOf(
    context,
    axis: Axis.vertical,
  );
  final RenderObject? box = context.findRenderObject();
  final RenderObject? view = scrollable?.context.findRenderObject();
  if (scrollable == null || box is! RenderBox || view is! RenderBox) return;
  if (!box.hasSize || !view.hasSize) return;
  final ScrollPosition p = scrollable.position;
  if (!p.hasPixels || !p.hasContentDimensions) return;
  if (p.pixels <= p.minScrollExtent + 1) return;
  RenderObject? sliver = box.parent;
  while (sliver != null && sliver is! RenderSliver) {
    sliver = sliver.parent;
  }
  if (sliver is! RenderSliver) return;
  final AxisDirection grows = applyGrowthDirectionToAxisDirection(
    p.axisDirection,
    sliver.constraints.growthDirection,
  );
  // Growing downwards leaves the top alone already.
  if (grows != AxisDirection.up) return;
  // Starts above the screen: what shows is below the change.
  final double top = view.localToGlobal(Offset.zero).dy;
  if (box.localToGlobal(Offset.zero).dy < top) return;
  // Unlike a jump, this doesn't end the gesture that is scrolling.
  p.correctBy(math.max(growth, p.minScrollExtent - p.pixels));
}
