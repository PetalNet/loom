import "dart:async";
import "dart:math" as math;

import "package:flutter/foundation.dart";
import "package:flutter/rendering.dart" show ScrollDirection;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/morphing_shape.dart";
import "../../../shared/hold_place.dart";
import "../../conversation/presentation/bubble_style.dart";
import "../../media/presentation/audio_player.dart" show AudioTextLink;
import "../../media/presentation/waveform.dart" show barsFromLevels;
import "../application/transcripts.dart";
import "../domain/speech.dart";
import "../domain/transcript.dart";
import "lines.dart";
import "voice_note_settings.dart";

const _collapsedLines = 2;

/// Fewer where that would fill the screen.
const _expandedLines = 8;

/// The text of a voice note under its player: its first words, or the line
/// being said and the next one, or all of it. The player's [link] opens it.
/// Playing never changes its height, and when more text does, what is being
/// read stays where it is ([holdPlace]).
class VoiceText extends ConsumerStatefulWidget {
  const new({
    required this.id,
    required this.load,
    required this.position,
    required this.link,
    required this.playing,
    required this.onSeek,
    this.durationMs,
    this.own = false,
    super.key,
  });

  /// Names the note on this device. Never leaves it.
  final String id;
  final Future<Uint8List> Function() load;
  final int? durationMs;

  /// Milliseconds in, or 0 when not started.
  final ValueListenable<int> position;
  final AudioTextLink link;
  final bool playing;
  final ValueChanged<int> onSeek;

  /// In a sent bubble.
  final bool own;

  @override
  ConsumerState<VoiceText> createState() => _VoiceTextState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(IntProperty("durationMs", durationMs))
      ..add(DiagnosticsProperty<ValueListenable<int>>("position", position))
      ..add(DiagnosticsProperty<AudioTextLink>("link", link))
      ..add(FlagProperty("playing", value: playing, ifTrue: "playing"))
      ..add(FlagProperty("own", value: own, ifTrue: "own"))
      ..add(ObjectFlagProperty<Future<Uint8List> Function()>.has("load", load))
      ..add(ObjectFlagProperty<ValueChanged<int>>.has("onSeek", onSeek))
      // The id can hold a media address, so it is left out of dumps.
      ..add(FlagProperty("id", value: id.isEmpty, ifTrue: "no id"));
  }
}

class _VoiceTextState extends ConsumerState<VoiceText>
    with SingleTickerProviderStateMixin {
  /// The one tile that mentions the feature while it is off.
  static _VoiceTextState? _hinting;

  Transcripts? _transcripts;
  NoteTranscript? _note;
  final _scroll = ScrollController();
  LineBreaker? _breaker;
  double _line = 0;
  int _most = _expandedLines;
  bool _open = false;
  bool _following = true;
  int _shown = 0;

  /// The line being said, or -1 before it starts.
  int _current = -1;

  /// The height on its way from one to another.
  late final _sizing = AnimationController(vsync: this)..addListener(_size);
  double _from = 0;
  double _to = 0;
  double _height = 0;

  void _attach() {
    final Transcripts? t = ref.read(transcriptsProvider);
    if (t == null) return;
    _transcripts = t;
    _note = t.view(
      widget.id,
      load: () => widget.load(),
      durationMs: widget.durationMs,
    )..addListener(_changed);
    _tell();
  }

  void _detach() {
    if (_note case final note?) {
      note.removeListener(_changed);
      _transcripts?.leave(note);
    }
  }

  @override
  void initState() {
    super.initState();
    _attach();
    _transcripts?.addListener(_changed);
    widget.position.addListener(_moved);
    widget.link.addListener(_linked);
  }

  @override
  void didUpdateWidget(VoiceText old) {
    super.didUpdateWidget(old);
    if (old.position != widget.position) {
      old.position.removeListener(_moved);
      widget.position.addListener(_moved);
    }
    if (old.link != widget.link) {
      old.link.removeListener(_linked);
      widget.link.addListener(_linked);
    }
    if (old.id != widget.id) {
      _detach();
      _breaker = null;
      _shown = 0;
      _attach();
    }
    _current = _saying();
    // Playing a note is asking to read it.
    if (widget.playing && !old.playing && (_transcripts?.on ?? false)) {
      if (_note case final note? when note.phase == NotePhase.idle) {
        // Not while the player above is still building.
        scheduleMicrotask(() {
          if (mounted && note == _note) _transcripts!.ask(note);
        });
      }
    }
  }

  @override
  void dispose() {
    if (_hinting == this) _hinting = null;
    _detach();
    _transcripts?.removeListener(_changed);
    widget.position.removeListener(_moved);
    widget.link.removeListener(_linked);
    _sizing.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _tell() {
    final NoteTranscript? note = _note;
    final bool on = _transcripts?.on ?? false;
    final Uint8List? levels = note?.levels;
    if (levels != _heard) {
      _heard = levels;
      _bars = barsFromLevels(levels);
    }
    widget.link.tell(
      readable: on && (note?.words.isNotEmpty ?? false),
      bars: _bars,
    );
  }

  Uint8List? _heard;
  List<double>? _bars;

  void _changed() {
    if (!mounted) return;
    _tell();
    setState(() {
      if (_note case final note?) _breaker?.update(note.words);
      _current = _saying();
      _resize();
    });
  }

  void _moved() {
    final int line = _saying();
    if (line != _current) setState(() => _current = line);
  }

  void _linked() {
    if (widget.link.open == _open) return;
    setState(() {
      _open = widget.link.open;
      _following = true;
      _shown = -1;
      _resize();
    });
  }

  int _saying() {
    final NoteTranscript? note = _note;
    final LineBreaker? breaker = _breaker;
    if (note == null || breaker == null || note.words.isEmpty) return -1;
    final int at = widget.position.value;
    if (!widget.playing && at <= 0) return -1;
    return breaker.lineOf(math.max(0, wordAt(note.words, at)));
  }

  /// What the height should be now: one line for a status, or the text's own.
  double _wanted() {
    if (!(_transcripts?.on ?? false)) return 0;
    final int lines = _breaker?.lines.length ?? 0;
    final int most = _open ? _most : _collapsedLines;
    return math.max(_statusHeight, math.min(lines, most) * _line);
  }

  static const _statusHeight = 32.0;

  void _resize() {
    final double to = _wanted();
    if (to == _to) return;
    // Nothing is laid out yet, so nothing can move.
    if (_line == 0) return;
    _from = _height;
    _to = to;
    final Duration motion = context.springMotion;
    if (motion == Duration.zero) {
      _sizing.stop();
      _grow(to);
    } else {
      _sizing
        ..duration = motion
        ..forward(from: 0);
    }
  }

  void _size() => setState(
    () => _grow(
      _from + (_to - _from) * Curves.easeOutCubic.transform(_sizing.value),
    ),
  );

  void _grow(double height) {
    if (height == _height) return;
    holdPlace(context, height - _height);
    _height = height;
  }

  Future<void> _settings() => context.openPage<void>(const VoiceNoteSettings());

  /// Brings [line] to the top, or a line below it once there is room.
  void _follow(int line) {
    if (line == _shown || !_following) return;
    final bool far = _shown < 0 || (line - _shown).abs() > 3;
    _shown = line;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      // Where it will end, as the height may still be on its way there.
      final num end = math.max(0, (_breaker?.lines.length ?? 0) * _line - _to);
      final num to = (math.max(0, line - (_open ? 2 : 0)) * _line).clamp(
        0.0,
        end,
      );
      final Duration motion = context.springMotion;
      if (motion == Duration.zero || far) {
        _scroll.jumpTo(to.toDouble());
      } else {
        _scroll.animateTo(to.toDouble(), duration: motion, curve: springy);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final Transcripts? t = _transcripts;
    final NoteTranscript? note = _note;
    if (t == null || note == null) return const SizedBox.shrink();
    if (!t.on) return _hint(t);
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Color ink = widget.own ? scheme.onPrimaryContainer : scheme.onSurface;
    // As a text bubble, with the lines a little further apart to follow.
    final TextStyle style = DefaultTextStyle.of(context).style
        .merge(bubbleText(ink).copyWith(height: 1.5));
    final TextScaler scaler = MediaQuery.textScalerOf(context);
    final double screen = MediaQuery.heightOf(context);
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: LayoutBuilder(
        builder: (context, box) {
          final LineBreaker? before = _breaker;
          if (before == null ||
              before.width != box.maxWidth ||
              before.style != style ||
              before.scaler != scaler) {
            final one = TextPainter(
              text: TextSpan(text: "Ag", style: style),
              textDirection: TextDirection.ltr,
              textScaler: scaler,
            )..layout();
            _line = one.height.ceilToDouble();
            _most = (screen / 2 / _line).floor().clamp(
              _collapsedLines + 1,
              _expandedLines,
            );
            one.dispose();
            _breaker = LineBreaker(style, scaler, box.maxWidth)
              ..update(note.words);
            _current = _saying();
            _sizing.stop();
            _height = _from = _to = _wanted();
          }
          return SizedBox(
            height: _height,
            child: note.words.isEmpty
                ? _status(t, note, ink)
                : RepaintBoundary(child: _words(note, _breaker!, ink)),
          );
        },
      ),
    );
  }

  Widget _hint(Transcripts t) {
    if (!t.hint || (_hinting != null && _hinting != this)) {
      return const SizedBox.shrink();
    }
    _hinting = this;
    final Color ink = widget.own
        ? Theme.of(context).colorScheme.onPrimaryContainer
        : Theme.of(context).colorScheme.primary;
    return Row(
      children: [
        Expanded(
          child: TextButton(
            style: TextButton.styleFrom(
              foregroundColor: ink,
              padding: EdgeInsets.zero,
              alignment: AlignmentDirectional.centerStart,
            ),
            onPressed: _settings,
            child: const Text("Read voice notes as text"),
          ),
        ),
        IconButton(
          tooltip: "Don’t show this again",
          onPressed: t.dismissHint,
          icon: Icon(Symbols.close_rounded, size: 18, color: ink),
        ),
      ],
    );
  }

  /// One line, the same height whatever it says.
  Widget _status(Transcripts t, NoteTranscript note, Color ink) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Color accent = widget.own ? ink : scheme.primary;
    Widget line(String label, Color color, {bool busy = false}) => Row(
      spacing: 10,
      children: [
        if (busy)
          MorphingShape(
            color: scheme.primary,
            moving: note.phase == NotePhase.running,
          ),
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: type(
              14,
              color == accent ? FontWeight.w600 : FontWeight.w400,
              color,
            ),
          ),
        ),
      ],
    );
    Widget quiet(String label, {bool busy = false}) =>
        line(label, ink.withValues(alpha: .75), busy: busy);
    Widget action(String label, VoidCallback onPressed) => Semantics(
      button: true,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(8),
        child: line(label, accent),
      ),
    );
    return switch (t.model) {
      ModelState.downloading => quiet("Downloading speech model…"),
      ModelState.absent ||
      ModelState.failed => action("Speech model not downloaded", _settings),
      ModelState.ready => switch (note.phase) {
        NotePhase.loading => const SizedBox.shrink(),
        NotePhase.idle => action("Show text", () => t.ask(note)),
        NotePhase.queued ||
        NotePhase.running => quiet("Transcribing…", busy: true),
        NotePhase.done => quiet("No speech found"),
        NotePhase.failed => action(
          "Couldn’t transcribe. Try again",
          () => t.ask(note),
        ),
      },
    };
  }

  Widget _words(NoteTranscript note, LineBreaker breaker, Color ink) {
    final List<Line> lines = breaker.lines;
    final bool started = _current >= 0;
    if (started || _shown < 0) _follow(math.max(0, _current));
    // By hand only where there is more than fits; elsewhere the chat scrolls.
    final bool scrolls = _open && lines.length > _most;
    final list = NotificationListener<UserScrollNotification>(
      onNotification: (n) {
        if (scrolls && _following && n.direction != ScrollDirection.idle) {
          setState(() => _following = false);
        }
        return true;
      },
      child: ListView.builder(
        controller: _scroll,
        primary: false,
        padding: EdgeInsets.zero,
        physics: scrolls
            ? const ClampingScrollPhysics()
            : const NeverScrollableScrollPhysics(),
        itemExtent: _line,
        itemCount: lines.length,
        itemBuilder: (context, i) {
          final Line line = lines[i];
          final List<Word> words = note.words.sublist(line.from, line.to);
          final bool cut =
              !_open &&
              !started &&
              i == _collapsedLines - 1 &&
              lines.length > _collapsedLines;
          return Semantics(
            button: true,
            selected: started && i == _current,
            onTapHint: "play from here",
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: (d) =>
                  widget.onSeek(_hit(breaker, words, d.localPosition).start),
              child: AnimatedDefaultTextStyle(
                duration: context.withTheme(context.motion),
                style: breaker.style.copyWith(
                  color: !started || i == _current
                      ? ink
                      : ink.withValues(alpha: .6),
                ),
                maxLines: 1,
                softWrap: false,
                overflow: cut ? TextOverflow.ellipsis : TextOverflow.clip,
                child: Text(cut ? "${joined(words)}…" : joined(words)),
              ),
            ),
          );
        },
      ),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        // A single line sits in the middle of the status line it replaced.
        Align(
          child: SizedBox(
            height: math.min(_height, math.max(1, lines.length) * _line),
            child: list,
          ),
        ),
        if (scrolls && !_following && widget.playing)
          Align(
            alignment: Alignment.bottomCenter,
            child: FilledButton(
              onPressed: () => setState(() {
                _following = true;
                _shown = -1;
              }),
              child: const Text("Follow along"),
            ),
          ),
      ],
    );
  }

  Word _hit(LineBreaker breaker, List<Word> words, Offset at) {
    final painter = TextPainter(
      text: TextSpan(text: joined(words), style: breaker.style),
      textDirection: TextDirection.ltr,
      textScaler: breaker.scaler,
    )..layout();
    final int offset = painter.getPositionForOffset(at).offset;
    painter.dispose();
    var end = 0;
    for (final word in words) {
      end += word.text.length + 1;
      if (offset < end) return word;
    }
    return words.last;
  }
}
