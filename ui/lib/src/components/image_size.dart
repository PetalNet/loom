import "dart:typed_data";
import "dart:ui" as ui;

/// Web only: elsewhere the decoder gives the size before it decodes.
Future<(int, int)> imageSize(Uint8List bytes) =>
    throw UnsupportedError("the decoder is asked instead");

/// Whether a JPEG can be decoded straight to a smaller size here. Flutter's
/// own decoder does so wherever it is asked for one (`DecompressTexture` in
/// the engine asks the codec for the nearest size it can make).
Future<bool> reducesJpegs() async => true;

/// Web only: elsewhere the engine's decoder is given the size.
Future<ui.Image> reducedJpeg(Uint8List bytes, int width, int height) =>
    throw UnsupportedError("the decoder is asked instead");

/// Web only: elsewhere there is no second decoder to ask.
Future<ui.Image> browserImage(Uint8List bytes, {int? width, int? height}) =>
    throw UnsupportedError("the decoder is asked instead");
