import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_ui/material_ui.dart";

import "../shared/clock.dart";

class RunDots extends ConsumerWidget {
  const new({super.key});
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final bool active =
        TickerMode.valuesOf(c).enabled && !MediaQuery.disableAnimationsOf(c);
    // One wake-up for the whole list, regardless of how many runs are live.
    final int phase = active
        ? (ref.watch(nowProvider(Tick.agent)).millisecondsSinceEpoch ~/
                  Tick.agent.period!.inMilliseconds) %
              4
        : 0;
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
                    alpha: !active || i == phase ? 1 : .36,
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
