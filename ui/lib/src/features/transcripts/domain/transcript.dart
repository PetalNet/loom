import "dart:convert";
import "dart:math" as math;
import "dart:typed_data";

import "package:freezed_annotation/freezed_annotation.dart";

part "transcript.freezed.dart";

/// A word and when it is said, in milliseconds from the start of the note.
typedef Word = ({String text, int start, int end});

/// What the device keeps for a note. An unfinished one resumes from its last
/// word. The levels draw its waveform; ones saved before there were any have
/// none.
@Freezed(makeCollectionsUnmodifiable: false)
abstract class SavedTranscript with _$SavedTranscript {
  const factory({
    required List<Word> words,
    required bool complete,
    Uint8List? levels,
  }) = _SavedTranscript;
}

String encodeTranscript(
  List<Word> words, {
  required bool complete,
  Uint8List? levels,
}) => jsonEncode({
  "v": 1,
  "done": complete,
  "w": [
    for (final w in words) [w.text, w.start, w.end],
  ],
  if (levels != null) "p": base64Encode(levels),
});

/// Null for anything this version can't read: the note is worked out again.
SavedTranscript? decodeTranscript(String json) {
  try {
    final m = jsonDecode(json) as Map<String, Object?>;
    if (m["v"] != 1) return null;
    return SavedTranscript(
      words: [
        for (final w in m["w"]! as List)
          if (w case [final String text, final int start, final int end])
            (text: text, start: start, end: end),
      ],
      levels: switch (m["p"]) {
        final String levels => base64Decode(levels),
        _ => null,
      },
      complete: m["done"] == true,
    );
  } on Object {
    return null;
  }
}

/// Joins the model's word pieces into whole words. A word comes out only once
/// the next one starts, so nothing already shown ever changes.
class WordBuilder {
  final _text = StringBuffer();
  int _start = 0;
  int _last = 0;

  List<Word> add(Iterable<({String piece, int at})> pieces) => [
    for (final (:piece, :at) in pieces) ...?_next(piece, at),
  ];

  List<Word>? _next(String piece, int at) {
    final bool starts = piece.startsWith(" ") || piece.startsWith("▁");
    final String text = piece.replaceAll("▁", " ").trim();
    final List<Word>? done = starts && _text.isNotEmpty ? [_word(at)] : null;
    if (text.isEmpty) return done;
    if (_text.isEmpty) _start = at;
    _text.write(text);
    _last = at;
    return done;
  }

  Word _word(int until) {
    final ({int end, int start, String text}) word = (
      text: _text.toString(),
      start: _start,
      end: until.clamp(_start, _last + 400),
    );
    _text.clear();
    return word;
  }

  /// The last word, once nothing more is coming.
  List<Word> flush() => [if (_text.isNotEmpty) _word(_last + 400)];
}

/// Works out how loud each tenth of a second is while the audio goes by.
class LevelMeter {
  new(this.fromMs) : _next = fromMs ~/ 100;
  final int fromMs;
  int _next;
  double _sum = 0;
  int _count = 0;
  final _values = BytesBuilder();

  void add(Int16List samples, int rate) {
    final int each = math.max(1, rate ~/ 10);
    for (final sample in samples) {
      _sum += sample * sample;
      if (++_count == each) _end();
    }
  }

  void _end() {
    // The square root lifts quiet speech clear of silence.
    final double loud = math.sqrt(math.sqrt(_sum / _count) / 32768);
    _values.addByte((loud * 255).round().clamp(0, 255));
    _sum = 0;
    _count = 0;
  }

  /// What was heard since the last call, or null for nothing new.
  ({int from, Uint8List values})? take({bool last = false}) {
    if (last && _count > 0) _end();
    if (_values.isEmpty) return null;
    final int from = _next;
    final Uint8List values = _values.takeBytes();
    _next += values.length;
    return (from: from, values: values);
  }
}

/// The word being said at [ms]: the last one that has started, or -1.
int wordAt(List<Word> words, int ms) {
  var low = 0;
  int high = words.length;
  while (low < high) {
    final int mid = (low + high) >> 1;
    words[mid].start <= ms ? low = mid + 1 : high = mid;
  }
  return low - 1;
}
