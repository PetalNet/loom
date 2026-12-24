import "dart:async";
import "dart:ui" as ui;

import "package:flutter/foundation.dart";
import "package:flutter/painting.dart";

import "image_size.dart" if (dart.library.js_interop) "image_size_web.dart";

/// The most pixels a face, icon or sticker may have before it is made small:
/// what a phone's camera gives. Decoded whole it is 64 MB.
const int facePixels = 4096 * 4096;

/// The same for a photo shown in a chat, whose original may be all there is.
const int photoPixels = 8192 * 8192;

/// A picture with more pixels than it may have. It is not decoded.
final class PictureTooLarge implements Exception {
  const new(this.width, this.height);
  final int width;
  final int height;
  @override
  String toString() => "picture too large: $width x $height";
}

/// Throws unless the decoder can read [bytes] as a picture of at most [most]
/// pixels. Decodes none of them.
Future<void> checkPicture(List<int> bytes, {int most = facePixels}) async {
  final Uint8List data = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
  final (int width, int height) = kIsWeb
      ? await imageSize(data)
      : await _describe(data);
  if (width < 1 || height < 1 || width * height > most) {
    throw PictureTooLarge(width, height);
  }
}

Future<(int, int)> _describe(Uint8List bytes) async {
  final ui.ImmutableBuffer buffer = await ui.ImmutableBuffer.fromUint8List(
    bytes,
  );
  try {
    final ui.ImageDescriptor picture = await ui.ImageDescriptor.encoded(buffer);
    try {
      return (picture.width, picture.height);
    } finally {
      picture.dispose();
    }
  } finally {
    buffer.dispose();
  }
}

/// A picture somebody sent, decoded only as large as it is shown.
///
/// The one way to show such a picture at less than its full size. A file of
/// a few kilobytes can hold a picture that takes gigabytes to decode, and
/// only the decoder knows: a size read from the file any other way can be
/// made to disagree with it. So the decoder is asked first, and the picture
/// is refused, as one that can't be read is, above [most] pixels.
@immutable
class SmallImage extends ImageProvider<SmallImage> {
  /// Decodes [bytes] so that the shorter side is at most [side] pixels.
  const new(this.bytes, {required this.side, this.most = facePixels})
    : assert(side > 0, "a picture needs a size");

  final Uint8List bytes;
  final int side;
  final int most;

  @override
  Future<SmallImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(SmallImage key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(
        codec: _codec(decode),
        scale: 1,
        debugLabel: "SmallImage($side)",
      );

  /// The size to decode a [width] by [height] picture to.
  ui.TargetImageSize _target(int width, int height) {
    if (width < 1 || height < 1 || width * height > most) {
      throw PictureTooLarge(width, height);
    }
    if (width <= side || height <= side) return const ui.TargetImageSize();
    return width < height
        ? ui.TargetImageSize(width: side)
        : ui.TargetImageSize(height: side);
  }

  Future<ui.Codec> _codec(ImageDecoderCallback decode) async {
    if (!kIsWeb) {
      // Reads the header, asks for the size, and only then decodes.
      final ui.ImmutableBuffer buffer = await ui.ImmutableBuffer.fromUint8List(
        bytes,
      );
      return await decode(buffer, getTargetSize: _target);
    }
    // Flutter's web engine decodes the whole picture before it asks, so the
    // browser is asked first.
    final (int width, int height) = await imageSize(bytes);
    final ui.TargetImageSize target = _target(width, height);
    return await ui.instantiateImageCodecFromBuffer(
      await ui.ImmutableBuffer.fromUint8List(bytes),
      targetWidth: target.width,
      targetHeight: target.height,
      allowUpscaling: false,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SmallImage &&
      identical(other.bytes, bytes) &&
      other.side == side &&
      other.most == most;

  @override
  int get hashCode => Object.hash(identityHashCode(bytes), side, most);
}
