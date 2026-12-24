import "dart:convert";
import "dart:io";
import "dart:typed_data";

/// A black [width] by [height] PNG, one bit a pixel. A huge one ends early:
/// nothing may read that far.
Uint8List blackPng(int width, int height) {
  Uint8List be32(int n) => (ByteData(4)..setUint32(0, n)).buffer.asUint8List();
  int crc(List<int> data) {
    var c = 0xffffffff;
    for (final byte in data) {
      c ^= byte;
      for (var k = 0; k < 8; k++) {
        c = c.isOdd ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
      }
    }
    return c ^ 0xffffffff;
  }

  List<int> chunk(String kind, List<int> data) {
    final List<int> body = [...ascii.encode(kind), ...data];
    return [...be32(data.length), ...body, ...be32(crc(body))];
  }

  return Uint8List.fromList([
    ...[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a],
    ...chunk("IHDR", [...be32(width), ...be32(height), 1, 0, 0, 0, 0]),
    ...chunk(
      "IDAT",
      zlib.encode(
        Uint8List((1 + (width + 7) ~/ 8) * (height > 9000 ? 1 : height)),
      ),
    ),
    ...chunk("IEND", const []),
  ]);
}
