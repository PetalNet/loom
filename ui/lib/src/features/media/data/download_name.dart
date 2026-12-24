import "dart:convert";

/// Keep the suggested filename within the 255-byte limit of common filesystems.
/// The extension matters when the recipient opens the saved file. A [copy]
/// above 0 goes before it, to tell files of one name apart.
String downloadName(String filename, {int copy = 0}) {
  const maxBytes = 255;
  if (copy == 0 && utf8.encode(filename).length <= maxBytes) return filename;

  final int dot = filename.lastIndexOf(".");
  final String suffix = dot > 0 && filename.length - dot <= 32
      ? filename.substring(dot)
      : "";
  final String stem = filename.substring(0, filename.length - suffix.length);
  final end = copy == 0 ? suffix : " ($copy)$suffix";
  int remaining = maxBytes - utf8.encode(end).length;
  final prefix = StringBuffer();
  for (final int rune in stem.runes) {
    final character = String.fromCharCode(rune);
    remaining -= utf8.encode(character).length;
    if (remaining < 0) break;
    prefix.write(character);
  }
  return "$prefix$end";
}
