import "dart:ui" show lerpDouble;

import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, FlagProperty;
import "package:material_ui/material_ui.dart";

import "theme.dart";

/// Crosses from one [child] to the next as its key changes, on one fade
/// (#390). The one that goes stays built until it has gone, but takes no input
/// and no focus, and is hidden from screen readers. One that comes back while
/// it is still going is the same one. No more than two are there at a time.
class PaneSwitch extends StatefulWidget {
  const new({required this.child, super.key});
  final Widget child;

  @override
  State<PaneSwitch> createState() => _PaneSwitchState();
}

class _PaneSwitchState extends State<PaneSwitch>
    with SingleTickerProviderStateMixin {
  late final _fade = AnimationController(vsync: this, value: 1)
    ..addStatusListener((status) {
      if (status.isCompleted && _panes.length > 1) {
        setState(() => _panes = [_front]);
      }
    });
  late _Pane _front = _Pane(widget.child, from: 1);
  late List<_Pane> _panes = [_front];

  double _opacity(_Pane pane) => lerpDouble(
    pane.from,
    pane == _front ? 1 : 0,
    (pane == _front ? easeEnter : easeLeave).transform(_fade.value),
  )!;

  @override
  void didUpdateWidget(PaneSwitch old) {
    super.didUpdateWidget(old);
    if (widget.child.key == _front.child.key) {
      _front.child = widget.child;
      return;
    }
    if (context.motion == Duration.zero) {
      _front = _Pane(widget.child, from: 1);
      _panes = [_front];
      _fade.value = 1;
      return;
    }
    for (final _Pane pane in _panes) {
      pane.from = _opacity(pane);
    }
    final _Pane before = _front;
    final _Pane? going = _panes
        .where((p) => p.child.key == widget.child.key)
        .firstOrNull;
    _front = (going ?? _Pane(widget.child, from: 0))..child = widget.child;
    _panes = [
      for (final _Pane pane in _panes)
        if (pane == before || pane == _front) pane,
      if (going == null) _front,
    ];
    _fade
      ..value = 0
      ..animateTo(1, duration: context.motion);
  }

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      for (final pane in _panes)
        IgnorePointer(
          key: ObjectKey(pane),
          ignoring: pane != _front,
          child: ExcludeFocus(
            excluding: pane != _front,
            child: ExcludeSemantics(
              excluding: pane != _front,
              child: AnimatedBuilder(
                animation: _fade,
                child: FrontPane(front: pane == _front, child: pane.child),
                builder: (_, child) =>
                    Opacity(opacity: _opacity(pane), child: child),
              ),
            ),
          ),
        ),
    ],
  );
}

/// Tells what is in a [PaneSwitch] whether it is the pane in front, or on its
/// way out.
class FrontPane extends InheritedWidget {
  const new({required this.front, required super.child, super.key});
  final bool front;

  /// Whether [c] is in front, now and as that changes. Always, outside of a
  /// [PaneSwitch].
  static bool of(BuildContext c) =>
      c.dependOnInheritedWidgetOfExactType<FrontPane>()?.front ?? true;

  /// The same, only now.
  static bool isFront(BuildContext c) =>
      c.getInheritedWidgetOfExactType<FrontPane>()?.front ?? true;

  @override
  bool updateShouldNotify(FrontPane oldWidget) => front != oldWidget.front;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(FlagProperty("front", value: front, ifTrue: "front"));
  }
}

/// One of the children on screen, and how opaque it was when the fade began.
class _Pane {
  new(this.child, {required this.from});
  Widget child;
  double from;
}
