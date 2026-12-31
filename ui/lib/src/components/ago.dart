import "dart:async";

import "package:clock/clock.dart";
import "package:flutter/foundation.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:intl/intl.dart" show DateFormat;
import "package:material_ui/material_ui.dart";

import "../app/theme.dart";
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
/// - under a minute: "37s", every second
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
  if (age.inSeconds < 60) return ("${age.inSeconds}s", Tick.second);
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
    if (tick != null) ref.watch(nowProvider(tick));
    if (tick == Tick.second && !MediaQuery.disableAnimationsOf(context)) {
      return _Seconds(
        label.substring(0, label.length - 1),
        prefix,
        style,
        key: ValueKey(time),
      );
    }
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

class _Seconds extends StatefulWidget {
  const new(this.digits, this.prefix, this.style, {required super.key});
  final String digits;
  final String prefix;
  final TextStyle? style;

  @override
  State<_Seconds> createState() => _SecondsState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("digits", digits))
      ..add(StringProperty("prefix", prefix))
      ..add(DiagnosticsProperty<TextStyle>("style", style));
  }
}

class _SecondsState extends State<_Seconds>
    with SingleTickerProviderStateMixin {
  late final _roll = AnimationController(vsync: this);
  String? _before;

  @override
  void didUpdateWidget(_Seconds oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.digits == oldWidget.digits) return;
    // A resumed tab can skip many ticks. Never replay the missing seconds.
    if (int.parse(widget.digits) != int.parse(oldWidget.digits) + 1) {
      _roll.stop();
      _before = null;
      return;
    }
    _before = oldWidget.digits.padLeft(widget.digits.length);
    _roll.duration = context.springMotion;
    unawaited(
      _roll.forward(from: 0).whenComplete(() {
        if (mounted) setState(() => _before = null);
      }),
    );
  }

  @override
  void dispose() {
    _roll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final String? before = _before;
    final String digits = widget.digits;
    final label = "${widget.prefix}${digits}s";
    final TextStyle style = (widget.style ?? const TextStyle()).merge(figures);
    if (before == null) return Text(label, style: style);

    // One drum per changed digit, all driven by the same spring on a carry.
    final Animation<double> turn = _roll.drive(CurveTween(curve: springy));
    Widget drum(int i) {
      if (before[i] == digits[i]) return Text(digits[i], style: style);
      Widget face(String value, double start) => SlideTransition(
        position: turn.drive(
          Tween<Offset>(begin: Offset(0, start), end: Offset(0, start - 1)),
        ),
        child: Text(value, style: style),
      );
      return ClipRect(
        child: Stack(children: [face(before[i], 0), face(digits[i], 1)]),
      );
    }

    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: widget.prefix),
          WidgetSpan(
            alignment: PlaceholderAlignment.baseline,
            baseline: TextBaseline.alphabetic,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              textDirection: TextDirection.ltr,
              children: [
                for (var i = 0; i < digits.length; i++) drum(i),
                Text("s", style: style),
              ],
            ),
          ),
        ],
      ),
      semanticsLabel: label,
      style: style,
    );
  }
}
