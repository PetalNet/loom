/// Text a stranger wrote, where Loom shows it as a name or an ID.
library;

// Characters that show nothing, or that change how the text around them
// reads: controls, bidirectional overrides, zero-width marks and the blanks
// that look like nothing at all.
final _unseen = RegExp(
  r"[\p{Cc}\p{Cf}\p{Zl}\p{Zp}\u115F\u1160\u2800\u3164\uFFA0]",
  unicode: true,
);

/// [id], such as a Matrix ID, with every character that would not show
/// drawn as "\uFFFD". An ID is never tidied: one that hides something has
/// to look like it does.
String visibleId(String id) => id.replaceAll(_unseen, "\uFFFD");

/// A name somebody else chose, on one line and without characters that hide
/// or reorder text. Empty when nothing is left to show.
String plainName(String name, {int max = 80}) {
  final String clean = name
      .replaceAll(RegExp(r"\s+"), " ")
      .replaceAll(_unseen, "")
      .trim();
  final Runes runes = clean.runes;
  return runes.length <= max
      ? clean
      : "${String.fromCharCodes(runes.take(max)).trimRight()}…";
}
