import "dart:async";
import "dart:typed_data";

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        FlagProperty,
        IntProperty,
        IterableProperty,
        ObjectFlagProperty,
        StringProperty,
        ValueListenable;
import "package:flutter/scheduler.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";
import "package:video_player/video_player.dart";

import "../../../app/theme.dart";
import "../data/video_source.dart";
import "waveform.dart";

/// What a player and the text under it tell each other.
class AudioTextLink extends ChangeNotifier {
  bool _readable = false;
  bool _open = false;
  List<double>? _bars;
  bool _disposed = false;

  /// Whether there is text to open.
  bool get readable => _readable;

  /// Whether all of the text shows.
  bool get open => _open && _readable;

  /// The clip's loudness, once it has been worked out for the text.
  List<double>? get bars => _bars;

  void toggle() {
    _open = !_open;
    notifyListeners();
  }

  void tell({required bool readable, required List<double>? bars}) {
    if (readable == _readable && bars == _bars) return;
    _readable = readable;
    _bars = bars;
    if (SchedulerBinding.instance.schedulerPhase !=
        SchedulerPhase.persistentCallbacks) {
      return notifyListeners();
    }
    // The text is being built, inside the player this would rebuild.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!_disposed) notifyListeners();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// What to show under the player at [position] milliseconds. Calling [onSeek]
/// plays from there.
typedef AudioText = Widget Function({
  required ValueListenable<int> position,
  required AudioTextLink link,
  required Future<Uint8List> Function() load,
  required bool playing,
  required ValueChanged<int> onSeek,
});

/// Only fetch the decrypted audio when the user requests playback.
class AudioPlayerTile extends StatefulWidget {
  const new({
    required this.load,
    required this.mime,
    this.durationMs,
    this.bars,
    this.own = false,
    this.fill = false,
    this.text,
    super.key,
  });

  final Future<Uint8List> Function() load;
  final String mime;
  final int? durationMs;

  /// The waveform that came with the clip, from 0 to 1.
  final List<double>? bars;

  /// In a sent bubble, whose colour is the theme's primary container.
  final bool own;

  /// As wide as its parent, as in the message bar, rather than a bubble's
  /// fixed width.
  final bool fill;
  final AudioText? text;

  @override
  State<AudioPlayerTile> createState() => _AudioPlayerState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(ObjectFlagProperty<Future<Uint8List> Function()>.has("load", load))
      ..add(StringProperty("mime", mime))
      ..add(IntProperty("durationMs", durationMs))
      ..add(IterableProperty<double>("bars", bars))
      ..add(FlagProperty("own", value: own, ifTrue: "own"))
      ..add(FlagProperty("fill", value: fill, ifTrue: "fill"))
      ..add(ObjectFlagProperty<AudioText?>.has("text", text));
  }
}

class _AudioPlayerState extends State<AudioPlayerTile> {
  static VideoPlayerController? _playing;
  // Download and decoder initialization can finish out of tap order.
  static int _latestTap = 0;
  VideoPlayerController? _controller;
  VoidCallback? _release;
  bool _busy = false;
  bool _error = false;

  /// Where it is, or will start from: 0 once it has played to the end.
  final _position = ValueNotifier<int>(0);
  final _link = AudioTextLink();
  bool _dragging = false;
  ({bool ready, bool playing, int duration})? _seen;

  Future<void> _close() async {
    final VideoPlayerController? ctrl = _controller;
    if (ctrl == null) return;
    if (_playing == ctrl) _playing = null;
    _controller = null;
    final VoidCallback? release = _release;
    _release = null;
    ctrl.removeListener(_refresh);
    try {
      await ctrl.dispose();
    } finally {
      release?.call();
    }
  }

  @override
  void dispose() {
    unawaited(_close());
    _position.dispose();
    _link.dispose();
    super.dispose();
  }

  /// The player reports many times a second; only the place follows each one.
  void _refresh() {
    if (!mounted) return;
    final VideoPlayerValue value = _controller!.value;
    final ({int duration, bool playing, bool ready}) now = (
      ready: value.isInitialized,
      playing: value.isPlaying,
      duration: value.duration.inMilliseconds,
    );
    if (now != _seen || value.hasError != _error) {
      _seen = now;
      setState(() => _error = value.hasError);
    }
    if (now.ready && !_dragging && !_busy) {
      final int at = value.position.inMilliseconds;
      _position.value = at < now.duration ? at : 0;
    }
  }

  Future<void> _playFrom(int ms) async {
    await _seek(ms);
    if (mounted && !(_controller?.value.isPlaying ?? false)) await _toggle();
  }

  Future<void> _toggle() async {
    if (_busy) return;
    final int tap = ++_latestTap;
    setState(() => _busy = true);
    try {
      if (_error) await _close();
      if (!mounted || tap != _latestTap) return;
      _error = false;
      if (_controller == null) {
        final Uint8List bytes = await widget.load();
        if (!mounted || tap != _latestTap) return;
        if (bytes.isEmpty) throw const FormatException("Empty audio");
        final (VideoPlayerController player, void Function() release) =
            videoFromBytes(bytes, widget.mime, "clip");
        _controller = player;
        _release = release;
        player.addListener(_refresh);
        await player.initialize().timeout(const Duration(seconds: 20));
        // Picked before there was anything to play.
        if (_position.value case final from when from > 0) {
          await player.seekTo(Duration(milliseconds: from));
        }
      }
      if (!mounted || tap != _latestTap) {
        await _close();
        return;
      }
      final VideoPlayerController ctrl = _controller!;
      if (ctrl.value.isPlaying) {
        await ctrl.pause();
      } else {
        final VideoPlayerController? other = _playing;
        _playing = ctrl;
        if (other != ctrl) await other?.pause();
        if (mounted && tap == _latestTap && _playing == ctrl) await ctrl.play();
      }
    } on Object {
      _error = tap == _latestTap;
      await _close();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Before the audio is here, only remembers where to start.
  Future<void> _seek(int ms) async {
    _position.value = ms;
    final VideoPlayerController? ctrl = _controller;
    if (ctrl == null || _error || !ctrl.value.isInitialized) return;
    try {
      await ctrl.seekTo(Duration(milliseconds: ms));
    } on Object {
      if (mounted) setState(() => _error = true);
    }
  }

  String _time(int ms) =>
      "${ms ~/ 60000}:${(ms ~/ 1000 % 60).toString().padLeft(2, '0')}";

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final bool own = widget.own;
    final Color ink = own ? scheme.onPrimaryContainer : scheme.onSurface;
    final VideoPlayerValue? value = _controller?.value;
    final bool ready = value?.isInitialized ?? false;
    final bool playing = value?.isPlaying ?? false;
    final int duration = ready
        ? value!.duration.inMilliseconds
        : widget.durationMs ?? 0;
    final AudioText? text = widget.text;
    final controls = ListenableBuilder(
      listenable: _link,
      builder: (context, _) => Row(
        children: [
          _PlayButton(
            label: _error
                ? "Retry audio"
                : playing
                ? "Pause audio"
                : "Play audio",
            icon: _error
                ? Symbols.refresh_rounded
                : playing
                ? Symbols.pause_rounded
                : Symbols.play_arrow_rounded,
            busy: _busy,
            playing: playing,
            // A sent bubble is already the container's colour.
            rest: own ? ink.withValues(alpha: .16) : scheme.primaryContainer,
            onRest: scheme.onPrimaryContainer,
            onPressed: _busy ? null : _toggle,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _error
                ? Text(
                    "Can't play audio",
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: type(14, FontWeight.w400, ink),
                  )
                : WaveformSlider(
                    position: _position,
                    duration: duration,
                    playing: playing,
                    bars: widget.bars ?? _link.bars,
                    played: scheme.primary,
                    rest: ink.withValues(alpha: .32),
                    format: _time,
                    onChanged: duration <= 0
                        ? null
                        : (ms) {
                            _dragging = true;
                            _position.value = ms;
                          },
                    onChangeEnd: (ms) {
                      _dragging = false;
                      unawaited(_seek(ms));
                    },
                  ),
          ),
          if (!_error) ...[
            const SizedBox(width: 10),
            _TimePill(
              position: _position,
              duration: duration,
              format: _time,
              ink: ink,
              openColor: own
                  ? ink.withValues(alpha: .24)
                  : scheme.primaryContainer,
              open: _link.open,
              onToggle: _link.readable ? _link.toggle : null,
            ),
          ],
        ],
      ),
    );
    return SizedBox(
      width: widget.fill ? null : 280,
      child: text == null
          ? controls
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                controls,
                text(
                  position: _position,
                  link: _link,
                  load: widget.load,
                  playing: playing,
                  onSeek: _playFrom,
                ),
              ],
            ),
    );
  }
}

/// A circle that springs into a rounded square while it plays, and gives
/// when pressed.
class _PlayButton extends StatefulWidget {
  const new({
    required this.label,
    required this.icon,
    required this.busy,
    required this.playing,
    required this.rest,
    required this.onRest,
    required this.onPressed,
  });
  final String label;
  final IconData icon;
  final bool busy;
  final bool playing;
  final Color rest;
  final Color onRest;
  final VoidCallback? onPressed;

  @override
  State<_PlayButton> createState() => _PlayButtonState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("label", label))
      ..add(DiagnosticsProperty<IconData>("icon", icon))
      ..add(FlagProperty("busy", value: busy, ifTrue: "busy"))
      ..add(FlagProperty("playing", value: playing, ifTrue: "playing"))
      ..add(ColorProperty("rest", rest))
      ..add(ColorProperty("onRest", onRest))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onPressed", onPressed));
  }
}

class _PlayButtonState extends State<_PlayButton> {
  static const double _size = kMinInteractiveDimension;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Color ink = widget.playing ? scheme.onPrimary : widget.onRest;
    final corner = BorderRadius.circular(
      _pressed
          ? 10
          : widget.playing
          ? 15
          : _size / 2,
    );
    return Tooltip(
      message: widget.label,
      child: Semantics(
        button: true,
        enabled: widget.onPressed != null,
        child: AnimatedScale(
          scale: _pressed ? .92 : 1,
          duration: context.springMotion,
          curve: springy,
          child: AnimatedContainer(
            width: _size,
            height: _size,
            duration: context.withTheme(context.springMotion),
            curve: springy,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: widget.playing ? scheme.primary : widget.rest,
              borderRadius: corner,
            ),
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                onTap: widget.onPressed,
                onHighlightChanged: (on) => setState(() => _pressed = on),
                child: Center(
                  child: widget.busy
                      ? SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.5,
                            color: ink,
                          ),
                        )
                      : Icon(widget.icon, size: 26, color: ink, fill: 1),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The time and, where there is text to open, the arrow that opens it.
class _TimePill extends StatelessWidget {
  const new({
    required this.position,
    required this.duration,
    required this.format,
    required this.ink,
    required this.openColor,
    required this.open,
    required this.onToggle,
  });
  final ValueListenable<int> position;
  final int duration;
  final String Function(int ms) format;
  final Color ink;
  final Color openColor;
  final bool open;
  final VoidCallback? onToggle;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<ValueListenable<int>>("position", position))
      ..add(IntProperty("duration", duration))
      ..add(ObjectFlagProperty<String Function(int)>.has("format", format))
      ..add(ColorProperty("ink", ink))
      ..add(ColorProperty("openColor", openColor))
      ..add(FlagProperty("open", value: open, ifTrue: "open"))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onToggle", onToggle));
  }

  @override
  Widget build(BuildContext context) {
    final TextStyle style = type(
      13,
      FontWeight.w600,
      ink,
    ).copyWith(fontFeatures: figures.fontFeatures);
    final String total = duration <= 0 ? "Audio" : format(duration);
    final VoidCallback? toggle = onToggle;
    final pill = AnimatedContainer(
      height: 32,
      duration: context.withTheme(context.springMotion),
      curve: springy,
      padding: EdgeInsetsDirectional.only(
        start: 10,
        end: toggle == null ? 10 : 5,
      ),
      decoration: BoxDecoration(
        color: open ? openColor : ink.withValues(alpha: .1),
        borderRadius: BorderRadius.circular(open ? 10 : 16),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 1,
          children: [
            Stack(
              alignment: AlignmentDirectional.centerEnd,
              children: [
                // Keeps the width as the time counts up.
                ExcludeSemantics(
                  child: Opacity(opacity: 0, child: Text(total, style: style)),
                ),
                ValueListenableBuilder(
                  valueListenable: position,
                  builder: (_, at, _) => Text(
                    at > 0 && duration > 0 ? format(at) : total,
                    style: style,
                  ),
                ),
              ],
            ),
            if (toggle != null)
              AnimatedRotation(
                turns: open ? .5 : 0,
                duration: context.springMotion,
                curve: springy,
                child: Icon(
                  Symbols.keyboard_arrow_down_rounded,
                  size: 20,
                  color: ink,
                ),
              ),
          ],
        ),
      ),
    );
    // Large text shrinks to fit rather than taking the waveform's room.
    final box = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 96),
      child: pill,
    );
    if (toggle == null) return box;
    return Tooltip(
      message: open ? "Show less" : "Show full transcript",
      child: Semantics(
        button: true,
        expanded: open,
        child: InkWell(
          onTap: toggle,
          borderRadius: BorderRadius.circular(16),
          child: SizedBox(
            height: kMinInteractiveDimension,
            child: Center(widthFactor: 1, child: box),
          ),
        ),
      ),
    );
  }
}
