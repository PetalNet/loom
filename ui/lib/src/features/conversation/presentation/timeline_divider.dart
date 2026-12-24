import "dart:math" as math;

import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, StringProperty;
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../session/domain/session.dart";

/// Where a chat's history stops: its start, or a note that the rest is
/// elsewhere. `short` stands in for `text` where the line is tight.
typedef HistoryStart = ({String text, String? short});

const HistoryStart conversationStart = (
  text: "Start of conversation",
  short: "Start",
);

/// What the divider above a message says.
typedef TimelineGap = ({HistoryStart? start, bool network, bool day});

/// The one divider above [e], or null for none. This is the only place that
/// decides where the timeline gets a divider: each row draws at most one, on
/// top of its own message, so two can never touch.
///
/// [prev] is the row right above. [start] is known once history has loaded
/// back as far as it goes, and belongs to the oldest row.
TimelineGap? gapAbove(
  Event? prev,
  Event e, {
  required bool merged,
  HistoryStart? start,
}) {
  final ({bool day, bool network, HistoryStart? start}) gap = (
    start: prev == null ? start : null,
    network: merged && prev?.roomId != e.roomId,
    day: prev == null || !DateUtils.isSameDay(prev.time, e.time),
  );
  return gap.start == null && !gap.network && !gap.day ? null : gap;
}

/// The timeline's divider: what changes here, centred between two lines, as
/// in "Start of conversation · iMessage · Monday".
///
/// When it doesn't fit, the start takes its short form, then the network's
/// name is cut, then the parts stack. The day is never cut.
class TimelineDivider extends StatelessWidget {
  const new({this.start, this.network, this.day, super.key})
    : assert(
        start != null || network != null || day != null,
        "A divider says something",
      );
  final HistoryStart? start;
  final ({Widget mark, String label})? network;
  final String? day;

  static const _inset = 8.0;
  static const _gap = 12.0;
  static const _minLine = 16.0;
  static const _mark = 16.0;
  static const _markGap = 6.0;
  static const _dot = " · ";
  // A space's width: text drops the one at its end.
  static const _dotGap = 3.0;

  @override
  Widget build(BuildContext c) {
    final line = Expanded(
      child: Divider(height: 1, color: Theme.of(c).colorScheme.outlineVariant),
    );
    final TextStyle style = type(12, FontWeight.w500, c.muted);
    return Padding(
      padding: const EdgeInsets.fromLTRB(_inset, 16, _inset, 12),
      child: LayoutBuilder(
        builder: (c, box) {
          final double max = math.max<double>(
            0,
            box.maxWidth - 2 * (_gap + _minLine),
          );
          final List<_Parts> rows = _rows(c, style, max);
          return Row(
            spacing: _gap,
            children: [
              line,
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: max),
                child: Semantics(
                  label: [?start?.text, ?network?.label, ?day].join(", "),
                  excludeSemantics: true,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 2,
                    children: [for (final r in rows) _row(r, style)],
                  ),
                ),
              ),
              line,
            ],
          );
        },
      ),
    );
  }

  /// The parts by row: the first arrangement that fits [max].
  List<_Parts> _rows(BuildContext c, TextStyle style, double max) {
    double width(String text) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: DefaultTextStyle.of(c).style.merge(style),
        ),
        textDirection: Directionality.of(c),
        textScaler: MediaQuery.textScalerOf(c),
        maxLines: 1,
      )..layout();
      final double w = painter.width;
      painter.dispose();
      return w;
    }

    // A cut network name still shows a few letters.
    final double least = width("Mmmm…");
    bool fits(_Parts r, {bool cut = false}) {
      final double label = r.network ? width(network!.label) : 0.0;
      final List<double> parts = [
        if (r.start case final s?) width(s),
        if (r.network)
          _mark + _markGap + (cut ? math.min(label, least) : label),
        if (r.day) width(day!),
      ];
      final double dots =
          (parts.length - 1) * width(_dot) +
          (r.start != null && r.network ? _dotGap : 0);
      // Rounding must not cut what was measured to fit.
      return parts.fold<double>(dots + 1, (a, b) => a + b) <= max;
    }

    final hasNetwork = network != null;
    final hasDay = day != null;
    final ({bool day, bool network, String? start}) full = (
      start: start?.text,
      network: hasNetwork,
      day: hasDay,
    );
    if (fits(full)) return [full];
    // Without a short form, the start goes on its own row instead.
    if (start == null || start!.short != null) {
      final ({bool day, bool network, String? start}) short = (
        start: start?.short,
        network: hasNetwork,
        day: hasDay,
      );
      if (fits(short, cut: true)) return [short];
    }
    final ({bool day, bool network, Null start}) rest = (
      start: null,
      network: hasNetwork,
      day: hasDay,
    );
    return [
      if (start case final s?)
        (start: s.short ?? s.text, network: false, day: false),
      if (hasNetwork && hasDay && !fits(rest, cut: true)) ...[
        (start: null, network: true, day: false),
        (start: null, network: false, day: true),
      ] else if (hasNetwork || hasDay)
        rest,
    ];
  }

  Widget _row(_Parts r, TextStyle style) {
    // A row of only text may wrap; beside the network, only its name gives.
    if (!r.network) {
      return Text(
        [?r.start, if (r.day) day!].join(_dot),
        textAlign: TextAlign.center,
        style: style,
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (r.start case final s?) ...[
          Text("$s ·", style: style),
          const SizedBox(width: _dotGap),
        ],
        network!.mark,
        const SizedBox(width: _markGap),
        Flexible(
          child: Text(
            network!.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style,
          ),
        ),
        if (r.day) Text("$_dot$day", style: style),
      ],
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("start", start?.text))
      ..add(StringProperty("network", network?.label))
      ..add(StringProperty("day", day));
  }
}

typedef _Parts = ({String? start, bool network, bool day});
