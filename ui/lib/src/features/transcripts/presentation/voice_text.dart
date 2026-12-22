import "dart:async";
import "dart:math" as math;

import "package:flutter/foundation.dart";
import "package:flutter/rendering.dart" show ScrollDirection;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../application/transcripts.dart";
import "../domain/speech.dart";
import "../domain/transcript.dart";
import "lines.dart";
import "voice_note_settings.dart";

const _collapsedLines = 2;
const _expandedLines = 8;

/// The text of a voice note under its player: its first words, or the line
/// being said and the next one, or all of it. Always two lines tall until
/// opened, so arriving words never move the chat.
class VoiceText extends ConsumerStatefulWidget {
  const new({
    required this.id,
    required this.load,
    required this.position,
    required this.playing,
    required this.onSeek,
    this.durationMs,
    super.key,
  });

  /// Names the note on this device. Never leaves it.
  final String id;
  final Future<Uint8List> Function() load;
  final int? durationMs;

  /// Milliseconds in, or 0 when not started.
  final int position;
  final bool playing;
  final ValueChanged<int> onSeek;

  @override
  ConsumerState<VoiceText> createState() => _VoiceTextState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(IntProperty("durationMs", durationMs))
      ..add(IntProperty("position", position))
      ..add(FlagProperty("playing", value: playing, ifTrue: "playing"))
      ..add(ObjectFlagProperty<Future<Uint8List> Function()>.has("load", load))
      ..add(ObjectFlagProperty<ValueChanged<int>>.has("onSeek", onSeek))
      // The id can hold a media address, so it is left out of dumps.
      ..add(FlagProperty("id", value: id.isEmpty, ifTrue: "no id"));
  }
}

class _VoiceTextState extends ConsumerState<VoiceText> {
  /// The one tile that mentions the feature while it is off.
  static _VoiceTextState? _hinting;

  Transcripts? _transcripts;
  NoteTranscript? _note;
  final _scroll = ScrollController();
  LineBreaker? _breaker;
  bool _open = false;
  bool _following = true;
  int _tallest = 0;
  int _shown = 0;

  void _attach() {
    final t = ref.read(transcriptsProvider);
    if (t == null) return;
    _transcripts = t;
    _note = t.view(
      widget.id,
      load: () => widget.load(),
      durationMs: widget.durationMs,
    );
  }

  @override
  void initState() {
    super.initState();
    _attach();
  }

  @override
  void didUpdateWidget(VoiceText old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id) {
      if (_note case final note?) _transcripts?.leave(note);
      _breaker = null;
      _shown = _tallest = 0;
      _attach();
    }
    // Playing a note is asking to read it.
    if (widget.playing && !old.playing && (_transcripts?.on ?? false)) {
      if (_note case final note? when note.phase == NotePhase.idle) {
        _transcripts!.ask(note);
      }
    }
  }

  @override
  void dispose() {
    if (_hinting == this) _hinting = null;
    if (_note case final note?) _transcripts?.leave(note);
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _settings() => context.openPage<void>(const VoiceNoteSettings());

  void _toggle() => setState(() {
    _open = !_open;
    _following = true;
    _shown = -1;
  });

  /// Brings [line] to the top, or a line below it once there is room.
  void _follow(int line, double height) {
    if (line == _shown || !_following) return;
    final far = (line - _shown).abs() > 3;
    _shown = line;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final to = (math.max(0, line - (_open ? 2 : 0)) * height).clamp(
        0.0,
        _scroll.position.maxScrollExtent,
      );
      final motion = context.motion;
      if (motion == Duration.zero || far) {
        _scroll.jumpTo(to);
      } else {
        _scroll.animateTo(to, duration: motion, curve: Curves.easeOut);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = _transcripts;
    final note = _note;
    if (t == null || note == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: Listenable.merge([t, note]),
      builder: (context, _) {
        if (!t.on) return _hint(t);
        final theme = Theme.of(context);
        final style = DefaultTextStyle.of(
          context,
        ).style.merge(theme.textTheme.bodyMedium);
        final scaler = MediaQuery.textScalerOf(context);
        final one = TextPainter(
          text: TextSpan(text: "Ag", style: style),
          textDirection: TextDirection.ltr,
          textScaler: scaler,
        )..layout();
        final height = one.height.ceilToDouble();
        one.dispose();
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 0, 6),
          child: note.words.isEmpty
              ? SizedBox(
                  height: math.max(
                    height * _collapsedLines,
                    kMinInteractiveDimension,
                  ),
                  child: _status(t, note),
                )
              : _words(note, style, scaler, height),
        );
      },
    );
  }

  Widget _hint(Transcripts t) {
    if (!t.hint || (_hinting != null && _hinting != this)) {
      return const SizedBox.shrink();
    }
    _hinting = this;
    return Row(
      children: [
        Expanded(
          child: TextButton(
            style: TextButton.styleFrom(alignment: Alignment.centerLeft),
            onPressed: _settings,
            child: const Text("Read voice notes as text"),
          ),
        ),
        IconButton(
          tooltip: "Don’t show this again",
          onPressed: t.dismissHint,
          icon: const Icon(Symbols.close_rounded, size: 18),
        ),
      ],
    );
  }

  Widget _status(Transcripts t, NoteTranscript note) {
    Widget action(String label, VoidCallback onPressed) => Align(
      alignment: Alignment.centerLeft,
      child: TextButton(
        style: TextButton.styleFrom(
          padding: EdgeInsets.zero,
          alignment: Alignment.centerLeft,
        ),
        onPressed: onPressed,
        child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    );
    Widget quiet(String label) => Align(
      alignment: Alignment.centerLeft,
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
          color: DefaultTextStyle.of(context).style.color?.withValues(
            alpha: .7,
          ),
        ),
      ),
    );
    return switch (t.model) {
      ModelState.downloading => quiet("Downloading speech model…"),
      ModelState.absent ||
      ModelState.failed => action("Speech model not downloaded", _settings),
      ModelState.ready => switch (note.phase) {
        NotePhase.loading => const SizedBox.shrink(),
        NotePhase.idle => action("Show text", () => t.ask(note)),
        NotePhase.queued || NotePhase.running => quiet("Transcribing…"),
        NotePhase.done => quiet("No speech found"),
        NotePhase.failed => action(
          "Couldn’t transcribe. Try again",
          () => t.ask(note),
        ),
      },
    };
  }

  Widget _words(
    NoteTranscript note,
    TextStyle style,
    TextScaler scaler,
    double height,
  ) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(
        child: LayoutBuilder(
          builder: (context, box) {
            var breaker = _breaker;
            if (breaker == null ||
                breaker.width != box.maxWidth ||
                breaker.style != style ||
                breaker.scaler != scaler) {
              breaker = _breaker = LineBreaker(style, scaler, box.maxWidth);
            }
            breaker.update(note.words);
            return _view(note, breaker, height);
          },
        ),
      ),
      IconButton(
        tooltip: _open ? "Show less" : "Show full transcript",
        onPressed: _toggle,
        icon: AnimatedRotation(
          turns: _open ? .5 : 0,
          duration: context.motion,
          child: const Icon(Symbols.keyboard_arrow_down_rounded, size: 20),
        ),
      ),
    ],
  );

  Widget _view(NoteTranscript note, LineBreaker breaker, double height) {
    final lines = breaker.lines;
    final started = widget.playing || widget.position > 0;
    final word = started ? wordAt(note.words, widget.position) : 0;
    final current = breaker.lineOf(math.max(0, word));
    if (started || !_open || _shown < 0) _follow(current, height);
    // Room for the whole note from the start, so it can fill in place.
    final expected = note.phase == NotePhase.done
        ? 0
        : (widget.durationMs ?? 0) ~/ 2500;
    if (_open) {
      _tallest = math.max(
        _tallest,
        math.max(lines.length, expected).clamp(_collapsedLines, _expandedLines),
      );
    }
    final rows = _open ? _tallest : _collapsedLines;
    final colour =
        breaker.style.color ?? Theme.of(context).colorScheme.onSurface;
    final faded = colour.withValues(alpha: .65);
    final list = NotificationListener<UserScrollNotification>(
      onNotification: (n) {
        if (_open && _following && n.direction != ScrollDirection.idle) {
          setState(() => _following = false);
        }
        return true;
      },
      child: ListView.builder(
        controller: _scroll,
        primary: false,
        physics: _open
            ? const ClampingScrollPhysics()
            : const NeverScrollableScrollPhysics(),
        // Lets the last line reach the top while collapsed.
        padding: EdgeInsets.only(bottom: _open ? 0 : height),
        itemExtent: height,
        itemCount: lines.length,
        itemBuilder: (context, i) {
          final line = lines[i];
          final words = note.words.sublist(line.from, line.to);
          final cut =
              !_open && !started && i == rows - 1 && lines.length > rows;
          return Semantics(
            button: true,
            selected: started && i == current,
            onTapHint: "play from here",
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: (d) =>
                  widget.onSeek(_hit(breaker, words, d.localPosition).start),
              child: AnimatedDefaultTextStyle(
                duration: context.motion,
                style: breaker.style.copyWith(
                  color: !started || i == current ? colour : faded,
                ),
                maxLines: 1,
                softWrap: false,
                overflow: cut ? TextOverflow.fade : TextOverflow.clip,
                child: Text(cut ? "${joined(words)}…" : joined(words)),
              ),
            ),
          );
        },
      ),
    );
    return Padding(
      // Centres two lines on the button beside them.
      padding: EdgeInsets.only(
        top: math.max(
          0,
          (kMinInteractiveDimension - height * _collapsedLines) / 2,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(height: height * rows, child: list),
          if (_open && !_following && widget.playing)
            TextButton(
              onPressed: () => setState(() {
                _following = true;
                _shown = -1;
              }),
              child: const Text("Follow along"),
            ),
        ],
      ),
    );
  }

  Word _hit(LineBreaker breaker, List<Word> words, Offset at) {
    final painter = TextPainter(
      text: TextSpan(text: joined(words), style: breaker.style),
      textDirection: TextDirection.ltr,
      textScaler: breaker.scaler,
    )..layout();
    final offset = painter.getPositionForOffset(at).offset;
    painter.dispose();
    var end = 0;
    for (final word in words) {
      end += word.text.length + 1;
      if (offset < end) return word;
    }
    return words.last;
  }
}
