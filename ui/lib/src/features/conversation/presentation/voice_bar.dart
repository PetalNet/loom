import "dart:math" as math;

import "package:flutter/foundation.dart";
import "package:flutter/scheduler.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../media/data/voice_recorder.dart";
import "../../media/presentation/audio_player.dart";
import "chat_visuals.dart";

/// The message bar while a voice note is being recorded or reviewed (#398).
///
/// Recording turns the whole bar into the live waveform, the time and one
/// stop button. Stopping turns it into the recorded note: an X to discard it,
/// the player, and send. [child] is the ordinary text field, which stays laid
/// out underneath so the bar keeps its size and the button on the right keeps
/// its place while one fades into the other. Nothing here has a fill of its
/// own: the bar's glass (#392) shows through the note as it does the field.
class VoiceBar extends StatefulWidget {
  const new({
    required this.recording,
    required this.draft,
    required this.levels,
    required this.onStop,
    required this.onDiscard,
    required this.onSend,
    required this.child,
    super.key,
  });

  final bool recording;

  /// The stopped recording under review, if any.
  final VoiceDraft? draft;
  final VoiceLevels levels;
  final VoidCallback onStop;

  /// Null while the note is on its way out and can't be taken back or sent
  /// twice.
  final VoidCallback? onDiscard;
  final VoidCallback? onSend;
  final Widget child;

  @override
  State<VoiceBar> createState() => _VoiceBarState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(FlagProperty("recording", value: recording, ifTrue: "recording"))
      ..add(DiagnosticsProperty<VoiceDraft?>("draft", draft))
      ..add(DiagnosticsProperty<VoiceLevels>("levels", levels))
      ..add(ObjectFlagProperty<VoidCallback>.has("onStop", onStop))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onDiscard", onDiscard))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onSend", onSend));
  }
}

class _VoiceBarState extends State<VoiceBar> with TickerProviderStateMixin {
  /// 0 is the text field, 1 the voice note.
  late final _over = AnimationController(vsync: this, value: _on ? 1 : 0)
    ..addStatusListener((status) {
      // Nothing holds the recording once the field is back.
      if (status == AnimationStatus.dismissed) _draft = null;
    });

  /// The field goes as the note comes.
  late final _under = ReverseAnimation(_over);

  /// The note's button is solid before the field's own, in the same place
  /// and colour, has faded far, so the two read as one button throughout.
  late final _button = CurvedAnimation(
    parent: _over,
    curve: const Interval(0, .25),
  );

  /// Milliseconds since recording began, every frame.
  final _clock = ValueNotifier<double>(0);
  final _seconds = ValueNotifier<int>(0);

  /// How many bars have come in from the right, which follows the number of
  /// levels heard at a steady pace so the wave slides rather than steps.
  double _head = 0;
  Ticker? _ticker;
  Duration _last = Duration.zero;

  /// What the bar last showed, kept while it fades back to the text field.
  VoiceDraft? _draft;

  bool get _on => widget.recording || widget.draft != null;
  bool get _still => context.motion == Duration.zero;

  void _tick(Duration elapsed) {
    final double step = (elapsed - _last).inMicroseconds / 1000;
    _last = elapsed;
    final double heard = widget.levels.values.length.toDouble();
    if (_still) {
      _head = heard;
    } else {
      // A level that arrives early or late changes the pace a little, never
      // the place.
      final double pace = 1 + .6 * (heard - _head - .5);
      _head =
          (_head +
                  step /
                      VoiceLevels.interval.inMilliseconds *
                      math.max(0, pace))
              .clamp(math.max(0, heard - 3), heard);
    }
    _seconds.value = elapsed.inSeconds;
    _clock.value = elapsed.inMicroseconds / 1000;
  }

  void _sync() {
    if (widget.recording) {
      final Ticker ticker = _ticker ??= createTicker(_tick);
      if (!ticker.isActive) {
        _last = Duration.zero;
        _head = 0;
        _seconds.value = 0;
        _clock.value = 0;
        ticker.start();
      }
    } else {
      _ticker?.stop();
    }
    _draft = widget.draft ?? (widget.recording ? null : _draft);
    _over.duration = context.motion;
    if (_still) {
      _over.value = _on ? 1 : 0;
    } else if (_on) {
      _over.forward();
    } else {
      _over.reverse();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(VoiceBar old) {
    super.didUpdateWidget(old);
    _sync();
  }

  @override
  void dispose() {
    _ticker?.dispose();
    _button.dispose();
    _over.dispose();
    _clock.dispose();
    _seconds.dispose();
    super.dispose();
  }

  Widget _recording(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Semantics(
      key: const ValueKey("recording"),
      container: true,
      label: "Recording voice note",
      child: Row(
        children: [
          // Where the attach button was: the red light.
          SizedBox.square(
            dimension: 48,
            child: Center(
              child: _still
                  ? _light(cs.error, 1)
                  : ValueListenableBuilder(
                      valueListenable: _clock,
                      builder: (_, ms, _) => _light(
                        cs.error,
                        .45 +
                            .55 * (.5 + .5 * math.cos(ms / 1200 * math.pi * 2)),
                      ),
                    ),
            ),
          ),
          ValueListenableBuilder(
            valueListenable: _seconds,
            builder: (_, s, _) => Text(
              "${s ~/ 60}:${(s % 60).toString().padLeft(2, "0")}",
              style: type(
                15,
                FontWeight.w600,
                cs.onSurface,
              ).copyWith(fontFeatures: figures.fontFeatures),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: ExcludeSemantics(
              child: RepaintBoundary(
                child: CustomPaint(
                  size: const Size.fromHeight(48),
                  painter: _LivePainter(
                    clock: _clock,
                    levels: widget.levels,
                    head: () => _head,
                    wave: cs.primary,
                    rest: cs.onSurfaceVariant.withValues(alpha: .38),
                    flip: Directionality.of(context) == TextDirection.rtl,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
    );
  }

  Widget _light(Color color, double glow) => Container(
    width: 10,
    height: 10,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: color.withValues(alpha: glow),
    ),
  );

  Widget _review(BuildContext context, VoiceDraft draft) => Row(
    key: const ValueKey("review"),
    children: [
      SizedBox.square(
        dimension: 48,
        child: IconButton(
          style: IconButton.styleFrom(fixedSize: const Size.square(48)),
          tooltip: "Discard voice note",
          color: context.muted,
          onPressed: widget.onDiscard,
          icon: const Icon(Symbols.close_rounded, size: 24),
        ),
      ),
      Expanded(
        child: AudioPlayerTile(
          key: ObjectKey(draft),
          load: draft.file.readAsBytes,
          mime: draft.file.mimeType ?? "audio/mp4",
          durationMs: draft.durationMs,
          bars: draft.bars,
          fill: true,
        ),
      ),
      const SizedBox(width: 8),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final bool on = _on;
    final VoiceDraft? draft = _draft;
    // A recording that came to nothing fades out as it was, under its stop
    // button, rather than turning into a note's send button on the way.
    final bool stop = widget.recording || (!on && draft == null);
    final Widget showing = widget.recording
        ? _recording(context)
        : draft != null
        ? _review(context, draft)
        : const SizedBox.shrink();
    return Stack(
      children: [
        // The field cannot be reached, or seen, while the note is there.
        IgnorePointer(
          ignoring: on,
          child: ExcludeSemantics(
            excluding: on,
            child: FadeTransition(opacity: _under, child: widget.child),
          ),
        ),
        Positioned.fill(
          child: AnimatedBuilder(
            animation: _over,
            builder: (context, bar) =>
                _over.isDismissed ? const SizedBox.shrink() : bar!,
            child: IgnorePointer(
              ignoring: !on,
              child: ExcludeSemantics(
                excluding: !on,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: FadeTransition(
                        opacity: _over,
                        child: SizedBox(
                          height: 48,
                          child: AnimatedSwitcher(
                            duration: context.motion,
                            child: showing,
                          ),
                        ),
                      ),
                    ),
                    // Over the field's own button, in the same place and
                    // colour, so only the icon changes.
                    FadeTransition(
                      opacity: _button,
                      child: stop
                          ? composerButton(
                              context,
                              tip: "Stop recording",
                              icon: Symbols.stop_rounded,
                              action: widget.onStop,
                            )
                          : composerButton(
                              context,
                              tip: "Send voice note",
                              icon: Symbols.arrow_upward_rounded,
                              action: widget.onSend,
                            ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Loudness as it is heard: the newest bar comes in from the trailing edge
/// and the rest slide away from it, over a row of dots for what is yet to be
/// said.
class _LivePainter extends CustomPainter {
  new({
    required this.clock,
    required this.levels,
    required this.head,
    required this.wave,
    required this.rest,
    required this.flip,
  }) : super(repaint: Listenable.merge([clock, levels]));

  final ValueListenable<double> clock;
  final VoiceLevels levels;
  final double Function() head;
  final Color wave;
  final Color rest;
  final bool flip;

  static const _bar = 3.0;
  static const _step = 6.0;
  static const _tall = 30.0;
  static const _fade = 24.0;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    if (flip) {
      canvas
        ..translate(size.width, 0)
        ..scale(-1, 1);
    }
    final double at = head();
    final List<double> heard = levels.values;
    final paint = Paint();
    for (int i = at.floor(); ; i--) {
      final double left = size.width - (at - i) * _step;
      if (left + _bar <= 0) break;
      double height = _bar;
      final bool real = i >= 0 && i < heard.length;
      if (real) {
        // Each bar grows as it comes in, a little past its height and back.
        final double grown = springy.transform((at - i).clamp(0.0, 1.0));
        height += (_tall - _bar) * heard[i] * grown;
      }
      // Gone by the time it reaches the far edge.
      final double seen = (left / _fade).clamp(0.0, 1.0);
      final Color color = real ? wave : rest;
      paint.color = color.withValues(alpha: color.a * seen);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(left, (size.height - height) / 2, _bar, height),
          const Radius.circular(_bar / 2),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_LivePainter old) =>
      old.clock != clock ||
      old.levels != levels ||
      old.wave != wave ||
      old.rest != rest ||
      old.flip != flip;
}
