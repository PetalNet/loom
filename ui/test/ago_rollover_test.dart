import "package:checks/checks.dart";
import "package:clock/clock.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/components/ago.dart";
import "package:loom_ui_shell/src/shared/clock.dart";
import "package:material_ui/material_ui.dart";

void main() {
  test("calendar days across the spring daylight saving transition", () {
    // America/Chicago observed a 23-hour day on March 8.
    final now = DateTime(2026, 3, 9, 9);
    final previous = DateTime(2026, 3, 8, 8);
    check(ago(previous, now, "en_US")).equals(("Yesterday", Tick.day));
    check(dayLabel(previous, now, "en_US")).equals("Sunday");
    check(dayLabel(DateTime(2026, 3, 2), now, "en_US")).equals("Mar 2");
  });

  test("a slightly fast bridge clock refreshes within a second", () {
    final now = DateTime(2026, 3, 9, 9);
    final DateTime sent = now.add(const Duration(seconds: 2));
    check(ago(sent, now, "en_US")).equals(("0s", Tick.second));
    check(ago(sent, now.add(const Duration(seconds: 4)), "en_US"))
        .equals(("2s", Tick.second));
  });

  for (final reduced in [false, true]) {
    testWidgets("seconds roll only the changing digit (reduced: $reduced)", (
      t,
    ) async {
      final DateTime sent = clock.now().subtract(const Duration(seconds: 37));
      await t.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: reduced),
              child: Center(child: Ago(sent)),
            ),
          ),
        ),
      );
      check(find.text("37s").evaluate()).length.equals(1);
      await t.pump(const Duration(seconds: 1));
      if (!reduced) {
        final double start = t.getCenter(find.text("7")).dy;
        final double fixed = t.getCenter(find.text("3")).dy;
        await t.pump();
        await t.pump(const Duration(milliseconds: 80));
        check(t.getCenter(find.text("7")).dy).isLessThan(start);
        check(t.getCenter(find.text("8")).dy).isGreaterThan(start);
        check(t.getCenter(find.text("3")).dy).equals(fixed);
        await t.pumpAndSettle();
      }
      check(find.text("38s").evaluate()).length.equals(1);
      check(t.hasRunningAnimations).isFalse();
    });
  }
}
