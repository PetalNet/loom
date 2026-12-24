import "package:flutter/foundation.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:material_ui/material_ui.dart";

import "../app/theme.dart";
import "knot/knot.dart";

/// Loading (stock1, 1): the Loom knot instead of a spinner, breathing; a bar
/// and a label only when there is a real count to show.
class KnotLoader extends HookWidget {
  const new({this.done, this.total, this.label, super.key});
  final int? done;
  final int? total;
  final String? label;

  @override
  Widget build(BuildContext c) {
    final ColorScheme s = Theme.of(c).colorScheme;
    final bool still = MediaQuery.disableAnimationsOf(c);
    final AnimationController pulse = useAnimationController(
      duration: const Duration(milliseconds: 1400),
    );
    useEffect(() {
      if (!still) pulse.repeat(reverse: true);
      return null;
    }, [still]);
    final bool counted = done != null && total != null && total! > 0;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FadeTransition(
            opacity: Tween<double>(begin: .55, end: 1).animate(pulse),
            child: Semantics(label: "Loading", child: const Knot(size: 72)),
          ),
          if (counted) ...[
            const SizedBox(height: 28),
            SizedBox(
              width: 140,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  value: done! / total!,
                  minHeight: 4,
                  color: s.primary,
                  backgroundColor: s.surfaceContainerHigh,
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              label ?? "Syncing $done of $total chats",
              style: type(13, FontWeight.w400, s.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(IntProperty("done", done))
      ..add(IntProperty("total", total))
      ..add(StringProperty("label", label));
  }
}
