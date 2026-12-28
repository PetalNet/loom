import "dart:async";
import "dart:math" as math;

import "package:flutter/foundation.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";

/// In [child]'s place while dictating: a red microphone that breathes, so it
/// is plain that Loom is listening. The two cross over one value.
class DictationLight extends StatefulWidget {
  const new({required this.on, required this.child, super.key});

  final bool on;
  final Widget child;

  @override
  State<DictationLight> createState() => _DictationLightState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(FlagProperty("on", value: on, ifTrue: "on"));
  }
}

class _DictationLightState extends State<DictationLight>
    with TickerProviderStateMixin {
  late final _over = AnimationController(vsync: this);
  late final _breath = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  );

  void _sync() {
    _over.duration = context.motion;
    if (context.motion == Duration.zero) {
      _over.value = widget.on ? 1 : 0;
      _breath
        ..stop()
        ..value = 0;
    } else if (widget.on) {
      _over.forward();
      if (!_breath.isAnimating) _breath.repeat();
    } else {
      unawaited(
        _over.reverse().whenComplete(() {
          if (!widget.on) _breath.stop();
        }),
      );
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(DictationLight old) {
    super.didUpdateWidget(old);
    if (old.on != widget.on) _sync();
  }

  @override
  void dispose() {
    _over.dispose();
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Color red = Theme.of(context).colorScheme.error;
    return AnimatedBuilder(
      animation: _over,
      // The same tree on and off, so the button keeps its state.
      builder: (context, child) => Stack(
        alignment: Alignment.center,
        children: [
          IgnorePointer(
            ignoring: widget.on,
            child: ExcludeSemantics(
              excluding: widget.on,
              child: Opacity(opacity: 1 - _over.value, child: child),
            ),
          ),
          if (!_over.isDismissed)
            IgnorePointer(
              child: Opacity(
                opacity: _over.value,
                child: AnimatedBuilder(
                  animation: _breath,
                  builder: (_, _) => Icon(
                    Symbols.mic_rounded,
                    size: 24,
                    fill: 1,
                    semanticLabel: "Listening",
                    color: red.withValues(
                      alpha:
                          .45 +
                          .55 *
                              (.5 + .5 * math.cos(_breath.value * 2 * math.pi)),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
      child: widget.child,
    );
  }
}
