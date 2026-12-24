import "dart:typed_data";

/// A plain grey [width] by [height] JPEG, two bits for each block of 8 by 8.
/// With [progressive], the same with a header that says so.
Uint8List greyJpeg(int width, int height, {bool progressive = false}) {
  List<int> be16(int n) => [n >> 8, n & 0xff];
  List<int> segment(int marker, List<int> data) => [
    ...[0xff, marker],
    ...be16(data.length + 2),
    ...data,
  ];
  // One code, a single 0 bit, for "nothing here".
  List<int> table(int id) => segment(0xc4, [id, 1, ...List.filled(15, 0), 0]);
  final int blocks = ((width + 7) ~/ 8) * ((height + 7) ~/ 8);
  return (BytesBuilder()
        ..add([0xff, 0xd8])
        ..add(segment(0xdb, [0, ...List.filled(64, 1)]))
        ..add(
          segment(progressive ? 0xc2 : 0xc0, [
            8,
            ...be16(height),
            ...be16(width),
            ...[1, 1, 0x11, 0],
          ]),
        )
        ..add(table(0))
        ..add(table(0x10))
        ..add(segment(0xda, [1, 1, 0, 0, if (progressive) 0 else 63, 0]))
        ..add(Uint8List((blocks * 2 + 7) ~/ 8))
        ..add([0xff, 0xd9]))
      .toBytes();
}
