import "dart:async";

import "package:clock/clock.dart";
import "package:flutter_test/flutter_test.dart" as flutter;

/// When every test here starts: a Tuesday, at two in the afternoon.
final start = DateTime(2026, 3, 10, 14);

/// A [flutter.testWidgets] that starts at [start]. `pump` moves the clock.
void testWidgets(
  String description,
  flutter.WidgetTesterCallback callback, {
  flutter.TestVariant<Object?> variant = const flutter.DefaultTestVariant(),
}) => flutter.testWidgets(description, variant: variant, (t) {
  final DateTime from = t.binding.clock.now();
  return withClock(
    Clock(() => start.add(t.binding.clock.now().difference(from))),
    () => callback(t),
  );
});

/// A [flutter.test] at [start].
void test(String description, FutureOr<void> Function() body) =>
    flutter.test(description, () => withClock(Clock.fixed(start), body));

/// A [flutter.setUp] at [start]: the clock of a test doesn't reach its set-up.
void setUp(FutureOr<void> Function() body) =>
    flutter.setUp(() => withClock(Clock.fixed(start), body));
