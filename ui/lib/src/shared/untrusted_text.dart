/// Text a stranger wrote, where Loom shows it as a name or an ID.
library;

// Characters that show nothing, or that change how the text around them
// reads: controls, bidirectional overrides, zero-width marks, and the letters
// and blanks that are drawn as nothing at all.
final _unseen = RegExp(
  r"[\p{Cc}\p{Cf}\p{Zl}\p{Zp}\u034F\u115F\u1160\u17B4\u17B5\u180B-\u180F"
  r"\u2065\u2800\u3164\uFFA0\uFFF0-\uFFFB\u{1D159}\u{E0000}-\u{E0FFF}]",
  unicode: true,
);

// Marks that pick how the character before them is drawn, as in most emoji,
// and show nothing themselves.
final _selectors = RegExp(r"[\uFE00-\uFE0F]");

/// [id], such as a Matrix ID, with every character that would not show
/// drawn as "\uFFFD". An ID is never tidied: one that hides something has
/// to look like it does.
String visibleId(String id) =>
    id.replaceAll(_unseen, "\uFFFD").replaceAll(_selectors, "\uFFFD");

/// A name somebody else chose, on one line and without characters that hide
/// or reorder text: each leaves a gap, so a name that hid one does not read
/// as the name without it. Cut to [max] characters, so that what follows it
/// stays on screen. Empty when nothing is left to show.
String plainName(String name, {int max = 80}) {
  final String clean = name
      .replaceAll(_unseen, " ")
      .replaceAll(RegExp(r"\s+"), " ")
      .trim();
  if (clean.replaceAll(_selectors, "").trim().isEmpty) return "";
  final Runes runes = clean.runes;
  return runes.length <= max
      ? clean
      : "${String.fromCharCodes(runes.take(max)).trimRight()}…";
}
