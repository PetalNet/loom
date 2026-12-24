import "dart:typed_data";

/// Web only: elsewhere the decoder gives the size before it decodes.
Future<(int, int)> imageSize(Uint8List bytes) =>
    throw UnsupportedError("the decoder is asked instead");
