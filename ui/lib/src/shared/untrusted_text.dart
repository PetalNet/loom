/// Text a stranger wrote, where Loom shows it as a name. An ID is shown with
/// `shownId`.
library;

// What Unicode has nothing drawn for by itself: controls, bidirectional
// overrides, soft hyphens and the like. The few format characters that do
// show are signs written before a number, such as Arabic's end of verse.
final _unseen = RegExp(
  r"(?![\u0600-\u0605\u06DD\u070F\u0890\u0891\u08E2\u{110BD}\u{110CD}])"
  r"[\p{Cc}\p{Cf}\p{Default_Ignorable_Code_Point}]",
  unicode: true,
);

// White space, and the letters and symbols drawn as a gap: the Hangul
// fillers, the empty Braille pattern and the empty note head.
final _gap = RegExp(
  r"[\s\x85\u115F\u1160\u2800\u3164\uFFA0\u{1D159}]",
  unicode: true,
);

// The two joiners and the variation selectors, which show nothing but pick
// how the characters beside them are drawn: Persian and Indic words, family
// emoji and some Japanese names are written with them.
bool _joins(int c) =>
    c == 0x200C ||
    c == 0x200D ||
    (c >= 0x180B && c <= 0x180D) ||
    c == 0x180F ||
    (c >= 0xFE00 && c <= 0xFE0F) ||
    (c >= 0xE0100 && c <= 0xE01EF);

/// A name somebody else chose, on one line and without characters that hide
/// or reorder text. They are taken out and leave no gap, since many real
/// names carry one. Cut to [max] characters, so that what follows it stays
/// on screen. Empty when nothing is left to show.
///
/// The core's `clean_name` does the same, and `core/testdata/shown_text.json`
/// holds the two to it.
String plainName(String name, {int max = 60}) {
  final words = <String>[];
  final word = StringBuffer();
  var shows = false;
  void end() {
    // A word nothing shows of is none.
    if (shows) words.add("$word");
    word.clear();
    shows = false;
  }

  // Tags stay only where they spell a flag, such as Scotland's.
  var flag = false;
  for (final int c in name.runes) {
    final bool tag = c >= 0xE0020 && c <= 0xE007F;
    flag = c == 0x1F3F4 || (flag && tag);
    final char = String.fromCharCode(c);
    // Looked for first: a byte order mark is white space to RegExp only.
    if (c != 0xFEFF && _gap.hasMatch(char)) {
      end();
    } else if (_joins(c) || (flag && tag)) {
      word.write(char);
    } else if (!_unseen.hasMatch(char)) {
      word.write(char);
      shows = true;
    }
  }
  end();
  final String clean = words.join(" ");
  final Runes runes = clean.runes;
  return runes.length <= max
      ? clean
      : "${String.fromCharCodes(runes.take(max)).trimRight()}…";
}

// Every mark that opens or closes a quotation somewhere, but the single ones,
// which are apostrophes too.
final _quotes = RegExp('["“”„‟«»＂〝〞〟❝❞]');

/// [name] as [plainName] has it, in quotation marks it can't close early to go
/// on in the app's own words. Empty when nothing is left to show.
String quotedName(String name, {int max = 60}) {
  final String plain = plainName(name, max: max);
  return plain.isEmpty ? "" : "“${plain.replaceAll(_quotes, "'")}”";
}
