import "dart:math" as math;
import "dart:ui" show lerpDouble;

import "package:flutter/foundation.dart";
import "package:flutter/scheduler.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";

/// An event's waveform (one hex digit per bar) as heights from 0 to 1.
List<double>? barsFromHex(String? hex) {
  if (hex == null || hex.isEmpty) return null;
  return [
    for (final c in hex.split("")) (int.tryParse(c, radix: 16) ?? 0) / 15,
  ];
}

/// Loudness over time as heights from 0 to 1, or null for silence.
List<double>? barsFromLevels(Uint8List? levels) {
  if (levels == null || levels.isEmpty) return null;
  final int loudest = levels.reduce(math.max);
  if (loudest == 0) return null;
  return [for (final l in levels) l / loudest];
}

/// [bars] made into exactly [count]: the loudest of those that share a place,
/// or a blend where there are too few.
List<double> fitBars(List<double> bars, int count) => [
  for (var i = 0; i < count; i++)
    if (bars.length >= count)
      bars
          .sublist(i * bars.length ~/ count, (i + 1) * bars.length ~/ count)
          .reduce(math.max)
    else
      () {
        final double at = count == 1
            ? 0.0
            : i * (bars.length - 1) / (count - 1);
        final int low = at.floor();
        return lerpDouble(
          bars[low],
          bars[math.min(low + 1, bars.length - 1)],
          at - low,
        )!;
      }(),
];

/// The place in a clip: its waveform, or a plain bar while there is none.
/// A [Slider] underneath takes drags, taps, keys and screen readers.
class WaveformSlider extends StatefulWidget {
  const new({
    required this.position,
    required this.duration,
    required this.playing,
    required this.played,
    required this.rest,
    required this.format,
    this.bars,
    this.onChanged,
    this.onChangeEnd,
    super.key,
  });

  /// Milliseconds in, as the player last said.
  final ValueListenable<int> position;
  final int duration;
  final bool playing;
  final List<double>? bars;
  final Color played;
  final Color rest;
  final String Function(int ms) format;

  /// While dragging. Null when there is nowhere to go.
  final ValueChanged<int>? onChanged;
  final ValueChanged<int>? onChangeEnd;

  @override
  State<WaveformSlider> createState() => _WaveformSliderState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<ValueListenable<int>>("position", position))
      ..add(IntProperty("duration", duration))
      ..add(FlagProperty("playing", value: playing, ifTrue: "playing"))
      ..add(IterableProperty<double>("bars", bars))
      ..add(ColorProperty("played", played))
      ..add(ColorProperty("rest", rest))
      ..add(ObjectFlagProperty<String Function(int)>.has("format", format))
      ..add(ObjectFlagProperty<ValueChanged<int>?>.has("onChanged", onChanged))
      ..add(
        ObjectFlagProperty<ValueChanged<int>?>.has("onChangeEnd", onChangeEnd),
      );
  }
}

class _WaveformSliderState extends State<WaveformSlider>
    with TickerProviderStateMixin {
  /// The place shown, which moves every frame between the player's reports.
  late final _shown = ValueNotifier<double>(widget.position.value.toDouble());
  late final _bounce = AnimationController(vsync: this);
  Ticker? _ticker;
  Duration _last = Duration.zero;
  bool _focused = false;

  bool get _moves => widget.playing && context.motion > Duration.zero;

  void _report() {
    final double at = widget.position.value.toDouble();
    // Reports lag a little; don't step back for that.
    final double behind = _shown.value - at;
    if (_moves && behind > 0 && behind < 300) return;
    _shown.value = at;
  }

  void _tick(Duration elapsed) {
    final double step = (elapsed - _last).inMicroseconds / 1000;
    _last = elapsed;
    // A stalled player stops reporting, so never run far ahead of it.
    _shown.value = math.max(
      _shown.value,
      math.min(
        _shown.value + step,
        math.min(widget.position.value + 600.0, widget.duration.toDouble()),
      ),
    );
  }

  void _sync() {
    _bounce.duration = context.motion * 2;
    if (_moves) {
      _bounce.forward();
      final Ticker ticker = _ticker ??= createTicker(_tick);
      if (!ticker.isActive) {
        _last = Duration.zero;
        ticker.start();
      }
    } else {
      _ticker?.stop();
      _shown.value = widget.position.value.toDouble();
      if (context.motion == Duration.zero) {
        _bounce.value = 0;
      } else {
        _bounce.reverse();
      }
    }
  }

  @override
  void initState() {
    super.initState();
    widget.position.addListener(_report);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(WaveformSlider old) {
    super.didUpdateWidget(old);
    if (old.position != widget.position) {
      old.position.removeListener(_report);
      widget.position.addListener(_report);
    }
    if (old.playing != widget.playing) _sync();
  }

  @override
  void dispose() {
    widget.position.removeListener(_report);
    _ticker?.dispose();
    _bounce.dispose();
    _shown.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final double total = math.max(1, widget.duration).toDouble();
    final ValueChanged<int>? changed = widget.onChanged;
    return MergeSemantics(
      child: Semantics(
        label: "Audio position",
        child: SizedBox(
          height: kMinInteractiveDimension,
          child: Stack(
            fit: StackFit.expand,
            children: [
              RepaintBoundary(
                child: CustomPaint(
                  painter: _WavePainter(
                    shown: _shown,
                    bounce: _bounce,
                    total: total,
                    bars: widget.bars,
                    played: widget.played,
                    rest: widget.rest,
                    outline: _focused
                        ? Theme.of(context).colorScheme.outline
                        : null,
                    flip: Directionality.of(context) == TextDirection.rtl,
                  ),
                ),
              ),
              Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onFocusChange: (on) => setState(
                  () => _focused =
                      on &&
                      FocusManager.instance.highlightMode ==
                          FocusHighlightMode.traditional,
                ),
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackShape: const _Unpainted(),
                    trackHeight: 0,
                    thumbShape: SliderComponentShape.noThumb,
                    overlayShape: SliderComponentShape.noOverlay,
                    tickMarkShape: SliderTickMarkShape.noTickMark,
                    showValueIndicator: ShowValueIndicator.never,
                  ),
                  child: ValueListenableBuilder(
                    valueListenable: widget.position,
                    builder: (_, at, _) => Slider(
                      value: at.clamp(0, total).toDouble(),
                      max: total,
                      padding: EdgeInsets.zero,
                      semanticFormatterCallback: (n) =>
                          widget.format(n.round()),
                      onChanged: changed == null
                          ? null
                          : (n) => changed(n.round()),
                      onChangeEnd: (n) => widget.onChangeEnd?.call(n.round()),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Unpainted extends SliderTrackShape with BaseSliderTrackShape {
  const new();

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required Offset thumbCenter,
    required TextDirection textDirection,
    Offset? secondaryOffset,
    bool isEnabled = false,
    bool isDiscrete = false,
  }) {}
}

class _WavePainter extends CustomPainter {
  new({
    required this.shown,
    required this.bounce,
    required this.total,
    required this.bars,
    required this.played,
    required this.rest,
    required this.outline,
    required this.flip,
  }) : super(repaint: Listenable.merge([shown, bounce]));

  final ValueListenable<double> shown;
  final Animation<double> bounce;
  final double total;
  final List<double>? bars;
  final Color played;
  final Color rest;
  final Color? outline;
  final bool flip;

  static const _bar = 4.0;
  static const _gap = 3.0;
  static const _tall = 34.0;

  /// How far from the playhead bars still move, in bars.
  static const _reach = 2.5;

  List<double> _fitted = const [];

  @override
  void paint(Canvas canvas, Size size) {
    if (outline case final line?) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).inflate(2),
          const Radius.circular(12),
        ),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = line,
      );
    }
    if (size.width < _bar) return;
    if (flip) {
      canvas
        ..translate(size.width, 0)
        ..scale(-1, 1);
    }
    final double at = (shown.value / total).clamp(0.0, 1.0) * size.width;
    final List<double>? all = bars;
    all == null ? _plain(canvas, size, at) : _wave(canvas, size, at, all);
  }

  void _plain(Canvas canvas, Size size, double at) {
    final double y = size.height / 2;
    void line(double from, double to, Color color) {
      if (to - from < _bar) return;
      canvas.drawRRect(
        RRect.fromLTRBR(
          from,
          y - _bar / 2,
          to,
          y + _bar / 2,
          const Radius.circular(_bar / 2),
        ),
        Paint()..color = color,
      );
    }

    if (at <= 0) return line(0, size.width, rest);
    // Material's handle between two tracks.
    final double x = at.clamp(_bar / 2, size.width - _bar / 2);
    line(0, x - 6, played);
    line(x + 6, size.width, rest);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(x, y), width: _bar, height: 20),
        const Radius.circular(_bar / 2),
      ),
      Paint()..color = played,
    );
  }

  void _wave(Canvas canvas, Size size, double at, List<double> all) {
    final int count = math.max(1, (size.width + _gap) ~/ (_bar + _gap));
    if (_fitted.length != count) _fitted = fitBars(all, count);
    // Spread out, so the last bar ends at the edge.
    final double step = count == 1 ? 0.0 : (size.width - _bar) / (count - 1);
    final double head = step == 0 ? 0.0 : (at - _bar / 2) / step;
    final path = Path();
    for (var i = 0; i < count; i++) {
      double height = _bar + (_tall - _bar) * _fitted[i];
      final double away = (i - head).abs();
      if (bounce.value > 0 && away < _reach) {
        final double near = 1 - away / _reach;
        // Lifted near the playhead, and never quite still there.
        final double sway = math.sin(shown.value / 70 + i * 1.9) * .12;
        height *= 1 + bounce.value * near * (.28 + sway);
      }
      path.addRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(i * step, (size.height - height) / 2, _bar, height),
          const Radius.circular(_bar / 2),
        ),
      );
    }
    canvas.drawPath(path, Paint()..color = rest);
    if (at <= 0) return;
    canvas
      ..save()
      ..clipRect(Rect.fromLTWH(0, 0, at, size.height))
      ..drawPath(path, Paint()..color = played)
      ..restore();
  }

  @override
  bool shouldRepaint(_WavePainter old) =>
      old.shown != shown ||
      old.total != total ||
      !listEquals(old.bars, bars) ||
      old.played != played ||
      old.rest != rest ||
      old.outline != outline ||
      old.flip != flip;
}
