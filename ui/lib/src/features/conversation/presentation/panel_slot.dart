import "dart:async";
import "dart:math" as math;

import "package:flutter/foundation.dart";
import "package:flutter/rendering.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";

/// The place under the message bar where a panel stands in for the keyboard.
///
/// Its height is the one value the bar and the chat above ride. The panel
/// takes only what the keyboard leaves free, so that as one gives way to the
/// other the bar stays where it is (#390).
class PanelSlot extends StatefulWidget {
  const new({
    required this.height,
    required this.keyboard,
    required this.waiting,
    required this.gap,
    required this.onHeight,
    required this.child,
    super.key,
  });

  /// How tall a panel is.
  final double height;

  /// How far the keyboard reaches up over the slot.
  final double keyboard;

  /// The panel closed for a keyboard that is still on its way.
  final bool waiting;

  /// What is still missing to the whole gap between the bar and a panel.
  final double gap;
  final ValueChanged<double> onHeight;

  /// The open panel. The last one stays until it has closed.
  final Widget? child;

  @override
  State<PanelSlot> createState() => _PanelSlotState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DoubleProperty("height", height))
      ..add(DoubleProperty("keyboard", keyboard))
      ..add(FlagProperty("waiting", value: waiting, ifTrue: "waiting"))
      ..add(DoubleProperty("gap", gap))
      ..add(ObjectFlagProperty<ValueChanged<double>>.has("onHeight", onHeight));
  }
}

class _PanelSlotState extends State<PanelSlot>
    with SingleTickerProviderStateMixin {
  /// A keyboard that has not moved for this long has arrived.
  static const _still = Duration(milliseconds: 120);

  late final _shown = AnimationController(
    vsync: this,
    value: widget.child == null ? 0 : 1,
  );
  late Widget? _panel = widget.child;

  /// Runs while the keyboard is rising over a closed panel.
  Timer? _rising;

  /// Where [_shown] is on its way to, null while it holds.
  double? _to;

  @override
  void didUpdateWidget(PanelSlot old) {
    super.didUpdateWidget(old);
    _panel = widget.child ?? _panel;
    final double covered = widget.keyboard / widget.height;
    if (widget.child != null) {
      _arrived();
      // What the keyboard covers can change without being seen. It may have
      // gone down on this very frame.
      final double was = math.max(covered, old.keyboard / widget.height);
      if (_shown.value < was) _put(math.min(1, was));
    } else if (_shown.value <= covered) {
      _arrived();
      _put(0);
    } else if (widget.keyboard > old.keyboard) {
      _arrived();
      _rising = Timer(_still, () {
        _arrived();
        _settle();
      });
    }
    _settle();
  }

  void _arrived() {
    _rising?.cancel();
    _rising = null;
  }

  void _put(double value) {
    _to = null;
    _shown.value = value;
  }

  void _settle() {
    final double? to = widget.child != null
        ? 1
        : widget.waiting || _rising != null
        ? null
        : 0;
    if (to == _to) return;
    _to = to;
    if (to == null) {
      _shown.stop();
    } else if (context.motion == Duration.zero) {
      _shown.value = to;
    } else if (_shown.value != to) {
      _shown.animateTo(to, duration: context.motion, curve: easeEnter);
    }
  }

  @override
  void dispose() {
    _arrived();
    _shown.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final gone = widget.child == null;
    return LaidOutHeight(
      onHeight: widget.onHeight,
      child: AnimatedBuilder(
        animation: _shown,
        child: IgnorePointer(
          ignoring: gone,
          child: ExcludeFocus(
            excluding: gone,
            child: ExcludeSemantics(
              excluding: gone,
              child: _panel ?? const SizedBox.shrink(),
            ),
          ),
        ),
        builder: (_, panel) {
          if (_shown.value == 0) return const SizedBox(width: double.infinity);
          final double free = math.max(
            0,
            widget.height * _shown.value - widget.keyboard,
          );
          return Padding(
            padding: EdgeInsets.only(top: math.min(widget.gap, free)),
            child: ClipRect(
              child: SizedBox(
                width: double.infinity,
                height: free,
                child: OverflowBox(
                  alignment: Alignment.topCenter,
                  minHeight: widget.height,
                  maxHeight: widget.height,
                  child: panel,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Says how tall its child is as it is laid out, for what is laid out after
/// it on the same frame.
class LaidOutHeight extends SingleChildRenderObjectWidget {
  const new({required this.onHeight, required super.child, super.key});
  final ValueChanged<double> onHeight;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderHeight(onHeight);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderHeight).onHeight = onHeight;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(
      ObjectFlagProperty<ValueChanged<double>>.has("onHeight", onHeight),
    );
  }
}

class _RenderHeight extends RenderProxyBox {
  new(this.onHeight);
  ValueChanged<double> onHeight;

  @override
  void performLayout() {
    super.performLayout();
    onHeight(size.height);
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(
      ObjectFlagProperty<ValueChanged<double>>.has("onHeight", onHeight),
    );
  }
}
