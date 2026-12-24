import "dart:convert";
import "dart:typed_data";

const _invalid = FormatException(
  "Use a full OpenBubbles Mac registration key.",
);

/// Validate OABS and the bounded HwInfo fields before the native decoder.
/// Mirrors legacy Loom's hardware.rs. No shared-code lookup or hardware logging.
String macPrototype(String input) {
  if (input.length > 24576) throw _invalid;
  try {
    final Uint8List bytes = base64Decode(input.trim());
    try {
      if (bytes.length < 6 ||
          bytes.length > 16384 ||
          ascii.decode(bytes.sublist(0, 4)) != "OABS" ||
          bytes[4] > 1) {
        throw _invalid;
      }
      final proto = Uint8List.sublistView(bytes, 5);
      _check(proto, inner: false);
      return base64Encode(proto);
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  } on FormatException {
    throw _invalid;
  }
}

void _check(Uint8List data, {required bool inner}) {
  var i = 0;
  int number() {
    var n = 0;
    for (var shift = 0; shift <= 28; shift += 7) {
      if (i >= data.length) throw _invalid;
      final int byte = data[i++];
      n |= (byte & 127) << shift;
      if (byte < 128) return n;
    }
    throw _invalid;
  }

  final seen = <int>{};
  while (i < data.length) {
    final int tag = number();
    final int field = tag >> 3;
    if (field < 1 || field > (inner ? 14 : 6) || !seen.add(field)) {
      throw _invalid;
    }
    if (!inner && field == 3) {
      if (tag % 8 != 0 || number() > 0x7fffffff) throw _invalid;
      continue;
    }
    if (tag % 8 != 2) throw _invalid;
    final int length = number();
    if (i + length > data.length) throw _invalid;
    final value = Uint8List.sublistView(data, i, i + length);
    i += length;
    if (!inner && field == 1) {
      _check(value, inner: true);
    } else if (inner && field == 2) {
      if (length != 6) throw _invalid;
    } else if (inner && field >= 8 && field != 13) {
      if (length > 2048) throw _invalid;
    } else {
      if (length >
          (inner
              ? 256
              : field >= 5
              ? 512
              : 128)) {
        throw _invalid;
      }
      utf8.decode(value);
    }
  }
  if (!seen.contains(inner ? 2 : 1)) throw _invalid;
}
