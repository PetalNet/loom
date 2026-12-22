import "dart:async";
import "dart:typed_data";

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        IntProperty,
        ObjectFlagProperty,
        StringProperty;
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";
import "package:video_player/video_player.dart";

import "../data/video_source.dart";

/// What to show under the player at [position] milliseconds. Calling [onSeek]
/// plays from there.
typedef AudioText = Widget Function(
  int position, {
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
    this.onDownload,
    this.text,
    super.key,
  });

  final Future<Uint8List> Function() load;
  final String mime;
  final int? durationMs;
  final VoidCallback? onDownload;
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
      ..add(ObjectFlagProperty<VoidCallback?>.has("onDownload", onDownload))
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

  Future<void> _close() async {
    final ctrl = _controller;
    if (ctrl == null) return;
    if (_playing == ctrl) _playing = null;
    _controller = null;
    final release = _release;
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
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() => _error = _controller!.value.hasError);
  }

  Future<void> _playFrom(int ms) async {
    final ctrl = _controller;
    if (ctrl == null || _error) {
      await _toggle(from: ms);
      return;
    }
    await _seek(ms.toDouble());
    if (mounted && !ctrl.value.isPlaying) await _toggle();
  }

  Future<void> _toggle({int from = 0}) async {
    if (_busy) return;
    final tap = ++_latestTap;
    setState(() => _busy = true);
    try {
      if (_error) await _close();
      if (!mounted || tap != _latestTap) return;
      _error = false;
      if (_controller == null) {
        final bytes = await widget.load();
        if (!mounted || tap != _latestTap) return;
        if (bytes.isEmpty) throw const FormatException("Empty audio");
        final (player, release) = videoFromBytes(bytes, widget.mime, "clip");
        _controller = player;
        _release = release;
        player.addListener(_refresh);
        await player.initialize().timeout(const Duration(seconds: 20));
        if (from > 0) await player.seekTo(Duration(milliseconds: from));
      }
      if (!mounted || tap != _latestTap) {
        await _close();
        return;
      }
      final ctrl = _controller!;
      if (ctrl.value.isPlaying) {
        await ctrl.pause();
      } else {
        final other = _playing;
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

  Future<void> _seek(double ms) async {
    try {
      await _controller?.seekTo(Duration(milliseconds: ms.round()));
    } on Object {
      if (mounted) setState(() => _error = true);
    }
  }

  String _time(int ms) =>
      "${ms ~/ 60000}:${(ms ~/ 1000 % 60).toString().padLeft(2, '0')}";

  @override
  Widget build(BuildContext context) {
    final value = _controller?.value;
    final ready = value?.isInitialized ?? false;
    final playing = value?.isPlaying ?? false;
    final duration = ready
        ? value!.duration.inMilliseconds
        : widget.durationMs ?? 0;
    final position = value?.position.inMilliseconds ?? 0;
    final total = duration > 0 ? duration.toDouble() : 1.0;
    final canSeek = ready && !_error && duration > 0;
    final controls = SizedBox(
      width: 280,
      child: Row(
        children: [
          IconButton(
            tooltip: _error
                ? "Retry audio"
                : playing
                ? "Pause audio"
                : "Play audio",
            onPressed: _busy ? null : _toggle,
            icon: _busy
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(
                    _error
                        ? Symbols.refresh_rounded
                        : playing
                        ? Symbols.pause_rounded
                        : Symbols.play_arrow_rounded,
                  ),
          ),
          Expanded(
            child: _error
                ? const Text(
                    "Can't play audio",
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  )
                : Slider(
                    value: position.clamp(0, total).toDouble(),
                    max: total,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    semanticFormatterCallback: (n) => _time(n.round()),
                    onChanged: canSeek ? _seek : null,
                  ),
          ),
          if (!_error)
            Text(
              duration <= 0
                  ? "Audio"
                  : _time(
                      position > 0 && position < duration ? position : duration,
                    ),
              style: Theme.of(context).textTheme.labelMedium,
            ),
          if (widget.onDownload != null)
            IconButton(
              onPressed: widget.onDownload,
              tooltip: "Save audio",
              icon: const Icon(Symbols.download_rounded, size: 20),
            ),
        ],
      ),
    );
    final text = widget.text;
    if (text == null) return controls;
    return SizedBox(
      width: 280,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          controls,
          text(
            // At the end, or before the start, there is no place to keep.
            position < duration ? position : 0,
            load: widget.load,
            playing: playing,
            onSeek: _playFrom,
          ),
        ],
      ),
    );
  }
}
