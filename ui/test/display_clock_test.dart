import "package:checks/checks.dart";
import "package:clock/clock.dart";
import "package:flutter/widgets.dart";
import "package:flutter_test/flutter_test.dart" hide setUp, test, testWidgets;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/shared/clock.dart";

import "fixed_clock.dart";

void main() {
  testWidgets("hidden display clocks sleep and catch up on show", (t) async {
    await t.pumpWidget(const SizedBox());
    final container = ProviderContainer.test();
    final clocks = <ProviderSubscription<DateTime>>[
      for (final tick in Tick.values)
        container.listen(nowProvider(tick), (_, _) {}),
    ];
    void lifecycle(AppLifecycleState state) =>
        t.binding.handleAppLifecycleStateChanged(state);
    lifecycle(AppLifecycleState.inactive);
    await t.pump(const Duration(seconds: 1));
    check(container.read(nowProvider(Tick.second))).equals(clock.now());
    lifecycle(AppLifecycleState.hidden);
    addTearDown(() {
      if (t.binding.lifecycleState == AppLifecycleState.hidden) {
        lifecycle(AppLifecycleState.inactive);
      }
      lifecycle(AppLifecycleState.resumed);
    });
    await t.pump();
    final hidden = <DateTime>[for (final sub in clocks) sub.read()];
    await t.pump(const Duration(days: 1, seconds: 5));
    check([for (final sub in clocks) sub.read()]).deepEquals(hidden);
    lifecycle(AppLifecycleState.inactive);
    await t.pump();
    for (final sub in clocks) {
      check(sub.read()).equals(clock.now());
    }
  });
}
