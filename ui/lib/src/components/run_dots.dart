import "dart:async";

import "package:flutter_hooks/flutter_hooks.dart";
import "package:material_ui/material_ui.dart";

class RunDots extends HookWidget {
  const new({super.key});
  @override
  Widget build(BuildContext c) {
    final ValueNotifier<int> phase = useState(0);
    final bool active =
        TickerMode.valuesOf(c).enabled && !MediaQuery.disableAnimationsOf(c);
    useEffect(() {
      if (!active) return null;
      final timer = Timer.periodic(const Duration(milliseconds: 240), (timer) {
        phase.value = timer.tick % 4;
      });
      return timer.cancel;
    }, [active]);
    final Color color = Theme.of(c).colorScheme.primary;
    return Semantics(
      label: "Running",
      child: SizedBox.square(
        dimension: 16,
        child: Wrap(
          spacing: 4,
          runSpacing: 4,
          children: [
            for (final i in [0, 1, 3, 2])
              DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: color.withValues(
                    alpha: !active || i == phase.value ? 1 : .36,
                  ),
                ),
                child: const SizedBox.square(dimension: 6),
              ),
          ],
        ),
      ),
    );
  }
}
