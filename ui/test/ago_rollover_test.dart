import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/components/ago.dart";
import "package:loom_ui_shell/src/shared/clock.dart";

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
}
