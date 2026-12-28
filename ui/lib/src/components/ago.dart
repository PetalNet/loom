import "package:clock/clock.dart";
import "package:flutter/foundation.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:intl/intl.dart";
import "package:material_ui/material_ui.dart";

import "../shared/clock.dart";

String clockTime(DateTime t) =>
    '${t.hour % 12 == 0 ? 12 : t.hour % 12}:${t.minute.toString().padLeft(2, '0')}';

// Local midnights may be 23 hours apart. Compare just the calendar fields
// on a fixed-length day, without changing the user's displayed time zone.
int _calendarDays(DateTime t, DateTime now) => DateTime.utc(
  now.year,
  now.month,
  now.day,
).difference(DateTime.utc(t.year, t.month, t.day)).inDays;

/// A relative time label and the shared tick it must refresh on, or null once
/// it is an absolute date that never changes again.
///
/// - under 30 s: "5s", every second; under a minute: every 5 s ("35s")
/// - under an hour: "3m", every minute
/// - today: the clock time; yesterday: "Yesterday"; under a week: the weekday;
///   all refreshed at local midnight
/// - a week or more: the date, with the year only when it is not this year
(String, Tick?) ago(DateTime t, DateTime now, [String? locale]) {
  final Duration age = now.difference(t);
  if (age < Duration.zero) {
    // Bridge clocks can be a few seconds ahead. Refresh when we catch up.
    if (age > const Duration(seconds: -30)) return ("0s", Tick.second);
    return (DateFormat.jm(locale).format(t), Tick.minute);
  }
  if (age.inSeconds < 30) return ("${age.inSeconds}s", Tick.second);
  if (age.inSeconds < 60) {
    return ("${age.inSeconds ~/ 5 * 5}s", Tick.fiveSeconds);
  }
  if (age.inMinutes < 60) return ("${age.inMinutes}m", Tick.minute);
  final int days = _calendarDays(t, now);
  return switch (days) {
    0 => (DateFormat.jm(locale).format(t), Tick.day),
    1 => ("Yesterday", Tick.day),
    < 7 => (DateFormat.E(locale).format(t), Tick.day),
    _ when t.year == now.year => (DateFormat.MMMd(locale).format(t), null),
    _ => (DateFormat.yMMMd(locale).format(t), null),
  };
}

/// The quiet day divider's label (stock2, 3): "Today", the weekday within a
/// week, then the date, with the year only when it is not this year.
String dayLabel(DateTime t, DateTime now, [String? locale]) {
  final int days = _calendarDays(t, now);
  return switch (days) {
    <= 0 => "Today",
    < 7 => DateFormat.EEEE(locale).format(t),
    _ when t.year == now.year => DateFormat.MMMd(locale).format(t),
    _ => DateFormat.yMMMd(locale).format(t),
  };
}

/// A day's header in a photo grid, as a photo library words it: "Today",
/// "Yesterday", then the weekday and date, with the year only when it is not
/// this year.
String photoDayLabel(DateTime t, DateTime now, [String? locale]) {
  final int days = _calendarDays(t, now);
  return switch (days) {
    <= 0 => "Today",
    1 => "Yesterday",
    _ when t.year == now.year => DateFormat.MMMEd(locale).format(t),
    _ => DateFormat.yMMMEd(locale).format(t),
  };
}

/// [ago] for [time], refreshed with every other label in the same bucket.
/// Labels off screen are disposed or paused, which stops their ticks.
class Ago extends ConsumerWidget {
  const new(this.time, {this.style, this.prefix = "", super.key});
  final DateTime time;
  final TextStyle? style;

  /// Text before the label, such as "Active on Matrix · ".
  final String prefix;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (time.millisecondsSinceEpoch == 0) return const SizedBox.shrink();
    final (String label, Tick? tick) = ago(time, clock.now());
    // A shared daily tick can be hours old when a new label first subscribes.
    if (tick != null) ref.watch(nowProvider(tick));
    return Text("$prefix$label", style: style);
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<DateTime>("time", time))
      ..add(DiagnosticsProperty<TextStyle?>("style", style))
      ..add(StringProperty("prefix", prefix));
  }
}
