import "dart:math" as math;

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DoubleProperty,
        FlagProperty,
        StringProperty;
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../session/domain/session.dart";
import "message_arrival.dart" show Arrival, arrivalMotion;

/// Where a chat's history stops: its start, or a note that the rest is
/// elsewhere. `short` stands in for `text` where the line is tight.
typedef HistoryStart = ({String text, String? short});

const HistoryStart conversationStart = (
  text: "Start of conversation",
  short: "Start",
);

/// What the divider above a message says. `fresh` is the "New" line: what
/// follows came in since the account last read the chat (#250).
typedef TimelineGap = ({
  HistoryStart? start,
  bool network,
  bool day,
  bool fresh,
});

/// The one divider above [e], or null for none. This is the only place that
/// decides where the timeline gets a divider: each row draws at most one, on
/// top of its own message, so two can never touch.
///
/// [replies] is for the first reply of a thread (#236): how many there are,
/// which the divider leads with where another has the start.
///
/// [prev] is the row right above. [start] is known once history has loaded
/// back as far as it goes, and belongs to the oldest row.
TimelineGap? gapAbove(
  Event? prev,
  Event e, {
  required bool merged,
  HistoryStart? start,
  HistoryStart? replies,
  bool fresh = false,
}) {
  final ({bool day, bool fresh, bool network, HistoryStart? start}) gap = (
    start: prev == null ? start : replies,
    network: merged && prev?.roomId != e.roomId,
    day: prev == null || !DateUtils.isSameDay(prev.time, e.time),
    // Nothing is new at the top of all history: there, it is the start.
    fresh: fresh && prev != null,
  );
  return gap.start == null && !gap.network && !gap.day && !gap.fresh
      ? null
      : gap;
}

/// Where the "New" line goes (#250): the first message from someone else
/// after the account's read marker, which the server holds, so the line is
/// in the same place on every device.
///
/// [list] is the shown timeline, oldest first, and [markers] is each room's
/// marker as the chat opened. Returns null while that can't be known yet (a
/// marker older than the history loaded so far), and otherwise the row the
/// line sits above, or `(above: null)` when everything is read.
({(String, String)? above})? newLineAbove(
  List<Event> list,
  Map<String, ReadMarker> markers,
) {
  if (markers.isEmpty) return (above: null);
  String id(Event e) => e.eventId ?? e.id;
  // A marker on a row is placed by that row. One on an event no row shows
  // (a reaction, an edit) is placed by its time, once history reaches back
  // past it.
  final Set<String> onRow = {
    for (final e in list)
      if (markers[e.roomId]?.eventId == id(e)) e.roomId,
  };
  final reached = <String>{};
  final read = <String>{};
  for (final e in list) {
    final String room = e.roomId;
    final ReadMarker? marker = markers[room];
    if (marker == null) continue;
    if (!read.contains(room)) {
      if (onRow.contains(room)) {
        if (marker.eventId == id(e)) read.add(room);
        continue;
      }
      final DateTime? time = marker.time;
      if (time == null) continue;
      if (!e.time.isAfter(time)) {
        reached.add(room);
        continue;
      }
      if (!reached.contains(room)) continue;
      read.add(room);
    }
    if (e.delivery == Delivery.received) return (above: (room, e.id));
  }
  return read.isEmpty ? null : (above: null);
}

/// The timeline's divider: what changes here, centred between two lines, as
/// in "Start of conversation · iMessage · Monday".
///
/// When it doesn't fit, the start takes its short form, then the network's
/// name is cut, then the parts stack. The day is never cut.
///
/// A [fresh] divider is the "New" line, in the accent colour: it leads with
/// "New" where another would lead with the start, and the two never meet
/// (see [gapAbove]).
class TimelineDivider extends StatelessWidget {
  const new({
    this.start,
    this.network,
    this.day,
    this.fresh = false,
    this.indent = 0,
    this.endIndent = 0,
    super.key,
  }) : assert(
         fresh || start != null || network != null || day != null,
         "A divider says something",
       ),
       assert(!fresh || start == null, "New messages are never the start");
  final HistoryStart? start;
  final bool fresh;

  /// How far in the rule starts and ends, when a reply line runs past that
  /// edge. The label stays in the middle.
  final double indent;
  final double endIndent;

  static const HistoryStart _new = (text: "New", short: null);

  /// What the divider leads with.
  HistoryStart? get _lead => fresh ? _new : start;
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
    final ColorScheme scheme = Theme.of(c).colorScheme;
    Widget line({double indent = 0, double endIndent = 0}) => Expanded(
      child: Divider(
        height: 1,
        indent: indent,
        endIndent: endIndent,
        color: fresh ? scheme.primary : scheme.outlineVariant,
      ),
    );
    final TextStyle style = type(
      12,
      FontWeight.w500,
      fresh ? scheme.primary : c.muted,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(_inset, 16, _inset, 12),
      child: LayoutBuilder(
        builder: (c, box) {
          final double max = math.max<double>(
            0,
            box.maxWidth - 2 * (_gap + _minLine),
          );
          final List<({bool day, bool network, String? start})> rows = _rows(
            c,
            style,
            max,
          );
          return Row(
            spacing: _gap,
            children: [
              line(indent: math.max(0, indent - _inset)),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: max),
                child: Semantics(
                  label: [
                    if (fresh) "New messages" else ?start?.text,
                    ?network?.label,
                    ?day,
                  ].join(", "),
                  excludeSemantics: true,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 2,
                    children: [for (final r in rows) _row(r, style)],
                  ),
                ),
              ),
              line(endIndent: math.max(0, endIndent - _inset)),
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

    final HistoryStart? start = _lead;
    final hasNetwork = network != null;
    final hasDay = day != null;
    final ({bool day, bool network, String? start}) full = (
      start: start?.text,
      network: hasNetwork,
      day: hasDay,
    );
    if (fits(full)) return [full];
    // Without a short form, the start goes on its own row instead.
    if (start == null || start.short != null) {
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
      ..add(DoubleProperty("indent", indent, defaultValue: 0))
      ..add(DoubleProperty("endIndent", endIndent, defaultValue: 0))
      ..add(StringProperty("start", start?.text))
      ..add(FlagProperty("fresh", value: fresh, ifTrue: "new"))
      ..add(StringProperty("network", network?.label))
      ..add(StringProperty("day", day));
  }
}

typedef _Parts = ({String? start, bool network, bool day});

/// The "New" line above a row (#250). It folds open when it is placed in a
/// chat already on screen, and folds away when it clears, so the messages
/// around it move with it instead of jumping by its height.
///
/// [line] is the divider with "New" in it. [rest] is what the same divider
/// says without it (the day, the network), which stays when the line clears;
/// with nothing else to say, the divider closes.
class NewLineFold extends StatefulWidget {
  const new({
    required this.shown,
    required this.line,
    this.rest,
    this.arrival,
    super.key,
  });
  final bool shown;
  final Widget line;
  final Widget? rest;

  /// Set when the line is placed after the chat was painted without it: the
  /// row that takes it opens the line. Any other row shows it at rest.
  final Arrival? arrival;

  @override
  State<NewLineFold> createState() => _NewLineFoldState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(FlagProperty("shown", value: shown, ifTrue: "shown"))
      ..add(FlagProperty("arrival", value: arrival != null, ifTrue: "opening"));
  }
}

class _NewLineFoldState extends State<NewLineFold>
    with SingleTickerProviderStateMixin {
  late final AnimationController _open;
  late final Animation<double> _size;
  late final Animation<double> _fade;

  @override
  void initState() {
    super.initState();
    final bool opens = widget.shown && (widget.arrival?.take() ?? false);
    _open = AnimationController(
      vsync: this,
      duration: arrivalMotion,
      value: widget.shown && !opens ? 1 : 0,
    );
    _size = CurvedAnimation(parent: _open, curve: Easing.standard);
    // Opaque before it is fully open, so the edge it opens from never shows
    // as a second line.
    _fade = CurvedAnimation(
      parent: _open,
      curve: const Interval(0, .7, curve: Easing.standardDecelerate),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _settle();
  }

  @override
  void didUpdateWidget(NewLineFold old) {
    super.didUpdateWidget(old);
    if (old.shown != widget.shown) _settle();
  }

  void _settle() {
    final target = widget.shown ? 1.0 : 0.0;
    if (_open.value == target) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _open.value = target;
    } else if (widget.shown) {
      _open.forward();
    } else {
      _open.reverse();
    }
  }

  @override
  void dispose() {
    _open.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) => AnimatedBuilder(
    animation: _open,
    builder: (c, _) {
      final Widget? rest = widget.rest;
      if (_open.isCompleted) return widget.line;
      if (_open.isDismissed) {
        return rest ?? const SizedBox.shrink();
      }
      // With something left to say, one divider turns into the other in
      // place. Where "New" takes a row of its own the line is the taller,
      // and gives its height up with the fade instead of at its end.
      if (rest != null) {
        return ClipRect(
          child: Stack(
            alignment: Alignment.center,
            children: [
              Opacity(opacity: 1 - _size.value, child: rest),
              Align(
                heightFactor: _size.value,
                child: Opacity(opacity: _size.value, child: widget.line),
              ),
            ],
          ),
        );
      }
      return ClipRect(
        child: Align(
          alignment: Alignment.topCenter,
          heightFactor: _size.value,
          child: Opacity(opacity: _fade.value, child: widget.line),
        ),
      );
    },
  );
}
