import "dart:typed_data";

/// Whether the decoder makes the picture in [b] smaller as it reads it, so
/// that decoding it at a reduced size never holds the whole of it.
///
/// Only a JPEG whose one scan has every colour in it is like that: libjpeg,
/// which Flutter's engine and Chromium use, then goes through the file a row
/// of blocks at a time and writes each at an eighth to eight eighths of its
/// size. For a progressive JPEG, or one with a scan per colour, it first keeps
/// everything the file says about every pixel, at any size. PNG and GIF are
/// decoded whole and then scaled, and so is all else.
///
/// A file made to be read in two ways must not pass here, so this takes only
/// the plainest form, and says no to whatever it does not expect.
bool decodesReduced(Uint8List b) {
  int at(int i) => i < b.length ? b[i] : -1;
  if (at(0) != 0xff || at(1) != 0xd8) return false;
  int? colours;
  var i = 2;
  while (i + 4 <= b.length && b[i] == 0xff) {
    final int marker = b[i + 1];
    final int length = b[i + 2] << 8 | b[i + 3];
    if (length < 2) return false;
    switch (marker) {
      // Start of a baseline or extended frame of 8-bit samples.
      case 0xc0 || 0xc1:
        if (colours != null || at(i + 4) != 8) return false;
        colours = at(i + 9);
        if (colours != 1 && colours != 3) return false;
      case 0xda:
        return colours != null && at(i + 4) == colours;
      // Tables, what the camera wrote, and comments.
      case 0xc4 || 0xdb || 0xdd || (>= 0xe0 && <= 0xef) || 0xfe:
        break;
      default:
        return false;
    }
    i += 2 + length;
  }
  return false;
}
