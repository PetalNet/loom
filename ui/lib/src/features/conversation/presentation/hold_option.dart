import "package:flutter/foundation.dart";
import "package:flutter/semantics.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";

/// Holding [child] raises one more thing it can do above it; sliding up onto
/// that and letting go does it, and letting go anywhere else does nothing.
/// With no [onPick] there is only [child].
class HoldOption extends StatefulWidget {
  const new({
    required this.label,
    required this.icon,
    required this.onPick,
    required this.child,
    this.onFeel,
    super.key,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPick;

  /// A tick as the option opens, and as the finger reaches it.
  final VoidCallback? onFeel;
  final Widget child;

  @override
  State<HoldOption> createState() => _HoldOptionState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("label", label))
      ..add(DiagnosticsProperty<IconData>("icon", icon))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onPick", onPick))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onFeel", onFeel));
  }
}

/// How far the option stands above the button, and its height.
const _gap = 12.0;
const _height = 48.0;

class _HoldOptionState extends State<HoldOption> with TickerProviderStateMixin {
  final _portal = OverlayPortalController();
  final _link = LayerLink();
  final GlobalKey<State<StatefulWidget>> _pill = GlobalKey();

  /// 0 is closed, 1 open: how far the option has risen and faded in.
  late final _open = AnimationController(vsync: this)
    ..addStatusListener((status) {
      if (status == AnimationStatus.dismissed) _portal.hide();
    });

  /// Whether the finger is on it: its colour.
  late final _armed = AnimationController(vsync: this);
  bool _on = false;

  void _to(AnimationController driver, double value) {
    final Duration time = context.motion;
    if (time == Duration.zero) {
      driver.value = value;
      // Setting a value tells no status listener about an end it was at.
      if (driver == _open && value == 0) _portal.hide();
    } else {
      // Back, not to: only then does it end as dismissed.
      if (value == 0) {
        driver.animateBack(value, duration: time, curve: swift);
      } else {
        driver.animateTo(value, duration: time, curve: swift);
      }
    }
  }

  void _start() {
    _on = false;
    _armed.value = 0;
    _portal.show();
    _to(_open, 1);
    widget.onFeel?.call();
  }

  void _move(Offset finger) {
    final RenderObject? box = _pill.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final Rect pill = box.localToGlobal(Offset.zero) & box.size;
    // Generous, and open upwards: a slide that overshoots still counts.
    final bool on =
        finger.dy < pill.bottom + _gap / 2 &&
        finger.dy > pill.top - 2 * _height &&
        finger.dx > pill.left - 24 &&
        finger.dx < pill.right + 24;
    if (on == _on) return;
    _on = on;
    _to(_armed, on ? 1 : 0);
    if (on) widget.onFeel?.call();
  }

  void _end({bool pick = false}) {
    if (!_portal.isShowing) return;
    final bool chosen = pick && _on;
    _on = false;
    _to(_open, 0);
    if (chosen) widget.onPick?.call();
  }

  @override
  void didUpdateWidget(HoldOption old) {
    super.didUpdateWidget(old);
    // What it offered can no longer be done.
    if (widget.onPick == null && _portal.isShowing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _end();
      });
    }
  }

  @override
  void dispose() {
    _open.dispose();
    _armed.dispose();
    super.dispose();
  }

  Widget _option(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return Align(
      alignment: Alignment.topLeft,
      child: CompositedTransformFollower(
        link: _link,
        targetAnchor: rtl ? Alignment.topLeft : Alignment.topRight,
        followerAnchor: rtl ? Alignment.bottomLeft : Alignment.bottomRight,
        offset: const Offset(0, -_gap),
        child: IgnorePointer(
          child: ExcludeSemantics(
            child: AnimatedBuilder(
              animation: Listenable.merge([_open, _armed]),
              builder: (context, _) {
                final double open = _open.value;
                final Color back = Color.lerp(
                  cs.surfaceContainerHigh,
                  cs.primary,
                  _armed.value,
                )!;
                final Color fore = Color.lerp(
                  cs.onSurface,
                  cs.onPrimary,
                  _armed.value,
                )!;
                return Opacity(
                  opacity: open,
                  // Rises out of the button.
                  child: Transform.translate(
                    offset: Offset(0, (1 - open) * (_gap + _height / 2)),
                    child: Material(
                      key: _pill,
                      color: back,
                      elevation: 3,
                      shape: const StadiumBorder(),
                      child: Padding(
                        padding: const EdgeInsetsDirectional.only(
                          start: 16,
                          end: 20,
                        ),
                        child: SizedBox(
                          height: _height,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            spacing: 8,
                            children: [
                              Icon(widget.icon, size: 24, color: fore),
                              Text(
                                widget.label,
                                style: type(15, FontWeight.w600, fore),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final able = widget.onPick != null;
    return OverlayPortal(
      controller: _portal,
      overlayChildBuilder: _option,
      child: CompositedTransformTarget(
        link: _link,
        child: Semantics(
          customSemanticsActions: {
            if (able)
              CustomSemanticsAction(label: widget.label): widget.onPick!,
          },
          child: GestureDetector(
            excludeFromSemantics: true,
            onLongPressStart: able ? (_) => _start() : null,
            onLongPressMoveUpdate: able ? (d) => _move(d.globalPosition) : null,
            onLongPressEnd: able ? (_) => _end(pick: true) : null,
            onLongPressCancel: able ? _end : null,
            // The tooltip would take the hold for itself; a mouse still
            // gets it by hovering.
            child: TooltipTheme(
              data: TooltipTheme.of(
                context,
              ).copyWith(triggerMode: able ? TooltipTriggerMode.manual : null),
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}
