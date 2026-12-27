import "package:material_ui/material_ui.dart";

/// One line of text: a message body's line breaks would hide everything
/// after them in a one-line preview.
String flatText(String s) => s.replaceAll(RegExp(r"\s+"), " ").trim();

/// A match deep in a long message starts the preview just before it.
String searchSnippet(String text, String q) {
  final int i = q.isEmpty ? -1 : text.toLowerCase().indexOf(q.toLowerCase());
  if (i <= 24) return text;
  // Never from inside an emoji: half of one can't be drawn.
  final int start = CharacterRange.at(text, i - 16).stringBeforeLength;
  return "…${text.substring(start)}";
}

/// [text] with every case-insensitive match of [q] in bold, so it is
/// obvious why a search lists it.
TextSpan searchHits(String text, String q, TextStyle style, Color hit) {
  if (q.isEmpty) return TextSpan(text: text, style: style);
  final String lower = text.toLowerCase();
  final String needle = q.toLowerCase();
  final TextStyle strong = style.copyWith(
    fontWeight: FontWeight.w800,
    color: hit,
  );
  final spans = <TextSpan>[];
  var at = 0;
  for (int i = lower.indexOf(needle); i >= 0; i = lower.indexOf(needle, at)) {
    if (i > at) spans.add(TextSpan(text: text.substring(at, i)));
    spans.add(TextSpan(text: text.substring(i, i + q.length), style: strong));
    at = i + q.length;
  }
  if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
  return TextSpan(style: style, children: spans);
}
