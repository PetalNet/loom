import "dart:math" as math;

import "package:flutter/foundation.dart";
import "package:material_ui/material_ui.dart";

import "body_blocks.dart";
import "inline_image.dart";

/// Clamps the rendered lines, including soft wraps, at the bubble's width.
class ExpandableBody extends StatefulWidget {
  const new(this.blocks, {this.actionColor, super.key});
  final List<BodyBlock> blocks;
  final Color? actionColor;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(IterableProperty<BodyBlock>("blocks", blocks))
      ..add(ColorProperty("actionColor", actionColor));
  }

  @override
  State<ExpandableBody> createState() => _ExpandableBodyState();
}

class _ExpandableBodyState extends State<ExpandableBody> {
  static const _limit = 15;
  static const _allowedExtraLines = 2;
  bool _expanded = false;

  void toggle() {
    final ScrollableState? scrollable = Scrollable.maybeOf(
      context,
      axis: Axis.vertical,
    );
    final body = context.findRenderObject()! as RenderBox;
    final double top = body.localToGlobal(Offset.zero).dy;
    // When the first line has scrolled out of view, keep the tapped
    // collapse control in place instead of restoring an offscreen line.
    final RenderObject? viewport = scrollable?.context.findRenderObject();
    final bool anchorBottom =
        _expanded &&
        viewport is RenderBox &&
        top < viewport.localToGlobal(Offset.zero).dy;
    double anchor(RenderBox box) => box
        .localToGlobal(
          anchorBottom ? box.size.bottomLeft(Offset.zero) : Offset.zero,
        )
        .dy;
    final double before = anchor(body);
    setState(() => _expanded = !_expanded);
    if (scrollable == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !scrollable.mounted) return;
      final double after = anchor(context.findRenderObject()! as RenderBox);
      final ScrollPosition p = scrollable.position;
      // The reversed chat lays out from the bottom. Keep the first line at
      // its original screen position as the rest unfolds below it.
      final double delta = p.axisDirection == AxisDirection.up
          ? before - after
          : after - before;
      if (delta.abs() > .5) {
        p.jumpTo(
          (p.pixels + delta).clamp(p.minScrollExtent, p.maxScrollExtent),
        );
      }
    });
  }

  @override
  Widget build(BuildContext c) => LayoutBuilder(
    builder: (c, constraints) {
      final TextScaler scaler = MediaQuery.textScalerOf(c);
      final lines = <int>[];
      var total = 0;
      for (final BodyBlock block in widget.blocks) {
        final measure =
            TextPainter(
                text: TextSpan(
                  style: DefaultTextStyle.of(c).style,
                  children: [block.span],
                ),
                textDirection: Directionality.of(c),
                textScaler: scaler,
                locale: Localizations.maybeLocaleOf(c),
                // One past the most that fits, to tell it was exceeded.
                maxLines: _limit + _allowedExtraLines + 1,
              )
              // Inline images and mention pills take their known space, as
              // when drawn.
              ..setPlaceholderDimensions(
                inlineImageDimensions(
                  block.span,
                  scaler,
                  around: DefaultTextStyle.of(c).style,
                ),
              )
              ..layout(
                maxWidth: math.max(
                  0,
                  constraints.maxWidth - block.inset(scaler),
                ),
              );
        lines.add(measure.computeLineMetrics().length);
        measure.dispose();
        total += block.gap + lines.last;
      }
      final bool clipped = total > _limit + _allowedExtraLines;
      final text = BodyBlocks(
        widget.blocks,
        maxLines: clipped && !_expanded ? _limit : null,
        lines: lines,
      );
      if (!clipped) return text;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          text,
          TextButton(
            onPressed: toggle,
            style: TextButton.styleFrom(
              foregroundColor: widget.actionColor,
              textStyle: DefaultTextStyle.of(c).style
                  .merge(widget.blocks.first.span.style),
              padding: EdgeInsets.zero,
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(_expanded ? "Show less" : "Show more", maxLines: 1),
          ),
        ],
      );
    },
  );
}
