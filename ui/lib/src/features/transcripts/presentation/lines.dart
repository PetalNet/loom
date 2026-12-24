import "package:flutter/painting.dart";

import "../domain/transcript.dart";

/// The first word's index, and the one after the last word's.
typedef Line = ({int from, int to});

/// Breaks words into lines of one width. New words only lay out the last
/// line again, so a long note costs no more than a short one.
class LineBreaker {
  new(this.style, this.scaler, this.width);
  final TextStyle style;
  final TextScaler scaler;
  final double width;
  final lines = <Line>[];
  int _count = 0;

  void update(List<Word> words) {
    if (words.length < _count) {
      lines.clear();
      _count = 0;
    }
    if (words.length == _count) return;
    int from = lines.isEmpty ? 0 : lines.removeLast().from;
    _count = words.length;
    // In pieces, so opening a saved hour-long note stays quick too.
    while (from < words.length) {
      final List<Word> piece = words.sublist(
        from,
        (from + 200).clamp(0, words.length),
      );
      final painter = TextPainter(
        text: TextSpan(text: joined(piece), style: style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout(maxWidth: width);
      final last = from + piece.length == words.length;
      final starts = <int>[from];
      var offset = 0;
      for (final (i, word) in piece.indexed) {
        final TextRange line = painter.getLineBoundary(
          TextPosition(offset: offset),
        );
        if (i > 0 && line.start == offset) starts.add(from + i);
        offset += word.text.length + 1;
      }
      painter.dispose();
      final int end = from + piece.length;
      for (final (i, start) in starts.indexed) {
        final int next = i + 1 < starts.length ? starts[i + 1] : end;
        // The piece's last line may have room for the next piece's words.
        if (!last && i == starts.length - 1 && i > 0) {
          from = start;
          break;
        }
        lines.add((from: start, to: next));
        from = next;
      }
    }
  }

  /// The line holding word [index].
  int lineOf(int index) {
    var low = 0;
    int high = lines.length;
    while (low < high) {
      final int mid = (low + high) >> 1;
      lines[mid].from <= index ? low = mid + 1 : high = mid;
    }
    return (low - 1).clamp(0, lines.isEmpty ? 0 : lines.length - 1);
  }
}

String joined(Iterable<Word> words) => words.map((w) => w.text).join(" ");
