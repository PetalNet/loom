import "dart:convert";

/// Keep the suggested filename within the 255-byte limit of common filesystems.
/// The extension matters when the recipient opens the saved file.
String downloadName(String filename) {
  const maxBytes = 255;
  if (utf8.encode(filename).length <= maxBytes) return filename;

  final int dot = filename.lastIndexOf(".");
  final String suffix = dot > 0 && filename.length - dot <= 32
      ? filename.substring(dot)
      : "";
  int remaining = maxBytes - utf8.encode(suffix).length;
  final prefix = StringBuffer();
  for (final int rune in filename.runes) {
    final character = String.fromCharCode(rune);
    remaining -= utf8.encode(character).length;
    if (remaining < 0) break;
    prefix.write(character);
  }
  return "$prefix$suffix";
}
