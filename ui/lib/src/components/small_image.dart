import "dart:async";
import "dart:math" as math;
import "dart:ui" as ui;

import "package:flutter/foundation.dart";
import "package:flutter/painting.dart";

import "image_size.dart" if (dart.library.js_interop) "image_size_web.dart";
import "jpeg_scale.dart";

/// The most pixels a small picture may have before it is made small: a face,
/// an icon, a quote's thumbnail, one of a strip. A dozen can be on screen at
/// once. Decoded whole it is 64 MB.
const int facePixels = 4096 * 4096;

/// The same for a photo's tile in a chat, whose original may be all there is.
///
/// Decoders that cannot decode at a reduced size (PNG, GIF) need 4 bytes for
/// every pixel first, whatever the tile's size. This is 100 MB, so the four
/// or so tiles a phone shows together stay near 400 MB at worst, where
/// [photoPixels] would let them reach a gigabyte. It is also just above the
/// 24 megapixels phones save photos at by default (5712 x 4284), so an
/// ordinary photo whose sender made no thumbnail still shows in place. A
/// larger one shows too if its decoder can make it smaller as it reads it
/// ([reduciblePixels]); else it shows an icon, and opens on a tap.
const int tilePixels = 6144 * 4096;

/// The most pixels a picture shown or copied at its full size may have, one
/// at a time. Decoded it is 256 MB.
const int photoPixels = 8192 * 8192;

/// The most pixels a picture may have that is decoded at a reduced size, which
/// only a plain JPEG can be ([decodesReduced]). Its pixels are never all in
/// memory, so this only bounds the time it takes. Phones' largest photos have
/// 200 megapixels.
const int reduciblePixels = 16384 * 16384;

/// The most pixels the full-size view decodes a larger photo to: 134 MB. A
/// photo of 108 megapixels (12000 x 9000) shows at half its width and height.
const int reducedPixels = 8192 * 4096;

/// A picture with more pixels than it may have. It is not decoded.
final class PictureTooLarge implements Exception {
  const new(this.width, this.height);
  final int width;
  final int height;
  @override
  String toString() => "picture too large: $width x $height";
}

/// The size the decoder gives the picture in [bytes], as it is drawn, having
/// decoded none of it. Throws if it cannot read one.
Future<(int width, int height)> pictureSize(Uint8List bytes) =>
    kIsWeb ? imageSize(bytes) : _describe(bytes);

/// In how many eighths of its size to decode the picture in [bytes] to show it
/// at its full size: all eight, up to [photoPixels]. A larger photo that can be
/// decoded at a reduced size gets as many as [reducedPixels] allows. Throws
/// [PictureTooLarge] for any other.
Future<int> fullViewEighths(Uint8List bytes) async =>
    (await fullView(bytes)).eighths;

/// [fullViewEighths], and the whole picture's size as [pictureSize] gives it.
Future<({int eighths, int width, int height})> fullView(Uint8List bytes) async {
  final (int width, int height) = await pictureSize(bytes);
  final int pixels = width * height;
  if (width > 0 && height > 0) {
    if (pixels <= photoPixels) {
      return (eighths: 8, width: width, height: height);
    }
    if (pixels <= reduciblePixels &&
        decodesReduced(bytes) &&
        await reducesJpegs()) {
      return (
        eighths: _eighths(pixels, reducedPixels),
        width: width,
        height: height,
      );
    }
  }
  throw PictureTooLarge(width, height);
}

/// The most eighths of its width and height at which a picture of [pixels] has
/// no more than [most].
int _eighths(int pixels, int most) {
  var n = 8;
  while (n > 1 && pixels * n * n > most * 64) {
    n--;
  }
  return n;
}

int _part(int length, int eighths) => (length * eighths / 8).ceil();

/// Throws unless the decoder can read [bytes] as a picture of at most [most]
/// pixels. Decodes none of them.
///
/// Whatever decodes a picture whole calls this first. What shows one smaller
/// uses [SmallImage], which has the same limit built in.
Future<void> checkPicture(List<int> bytes, {int most = facePixels}) async {
  final (int width, int height) = await pictureSize(
    bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
  );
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
/// made to disagree with it. So the decoder is asked first, and above [most]
/// pixels the picture is refused, as one that can't be read is, unless it can
/// be decoded at a reduced size: then no more than [most] are decoded.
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
        codec: _decode(bytes, decode, _target, most: most),
        scale: 1,
        debugLabel: "SmallImage($side)",
      );

  /// The size to decode a [width] by [height] picture to.
  ui.TargetImageSize _target(int width, int height) {
    final int pixels = width * height;
    if (width < 1 ||
        height < 1 ||
        (pixels > most &&
            (pixels > reduciblePixels || !decodesReduced(bytes)))) {
      throw PictureTooLarge(width, height);
    }
    if (pixels > most) {
      // The codec takes the eighth nearest to the size asked for.
      final int near = (8 * side / math.min(width, height)).round();
      final int fits = _eighths(pixels, most);
      if (near > fits) {
        return ui.TargetImageSize(
          width: _part(width, fits),
          height: _part(height, fits),
        );
      }
    }
    if (width <= side || height <= side) return const ui.TargetImageSize();
    return width < height
        ? ui.TargetImageSize(width: side)
        : ui.TargetImageSize(height: side);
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

/// A photo decoded at some [eighths] of its size, as [fullViewEighths] gave
/// them, and laid out as large as the whole of it at [scale] would be.
@immutable
class ReducedImage extends ImageProvider<ReducedImage> {
  const new(this.bytes, {required this.eighths, this.scale = 1});

  final Uint8List bytes;
  final int eighths;
  final double scale;

  @override
  Future<ReducedImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    ReducedImage key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(
    codec: _decode(
      bytes,
      decode,
      (width, height) => ui.TargetImageSize(
        width: _part(width, eighths),
        height: _part(height, eighths),
      ),
    ),
    scale: scale * eighths / 8,
    debugLabel: "ReducedImage($eighths/8)",
  );

  @override
  bool operator ==(Object other) =>
      other is ReducedImage &&
      identical(other.bytes, bytes) &&
      other.eighths == eighths &&
      other.scale == scale;

  @override
  int get hashCode => Object.hash(identityHashCode(bytes), eighths, scale);
}

/// The full-size view's picture: whole, or reduced to [eighths] of its size.
ImageProvider fullImage(Uint8List bytes, int eighths, {double scale = 1}) =>
    eighths == 8
    ? MemoryImage(bytes, scale: scale)
    : ReducedImage(bytes, eighths: eighths, scale: scale);

/// Decodes [bytes] to the size [target] gives for theirs. On the web, what has
/// more than [most] pixels goes to the browser's own reducing decoder.
Future<ui.Codec> _decode(
  Uint8List bytes,
  ImageDecoderCallback decode,
  ui.TargetImageSizeCallback target, {
  int most = 0,
}) async {
  if (!kIsWeb) {
    // Reads the header, asks for the size, and only then decodes.
    final ui.ImmutableBuffer buffer = await ui.ImmutableBuffer.fromUint8List(
      bytes,
    );
    return await decode(buffer, getTargetSize: target);
  }
  // Flutter's web engine decodes the whole picture before it asks, so the
  // browser is asked first.
  final (int width, int height) = await imageSize(bytes);
  final ui.TargetImageSize size = target(width, height);
  if (width * height > most) {
    if (!await reducesJpegs()) throw PictureTooLarge(width, height);
    final double shrink = switch (size) {
      ui.TargetImageSize(width: final int w?) => w / width,
      ui.TargetImageSize(height: final int h?) => h / height,
      _ => 1,
    };
    return _Still(
      await reducedJpeg(
        bytes,
        (width * shrink).ceil(),
        (height * shrink).ceil(),
      ),
    );
  }
  try {
    return await ui.instantiateImageCodecFromBuffer(
      await ui.ImmutableBuffer.fromUint8List(bytes),
      targetWidth: size.width,
      targetHeight: size.height,
      allowUpscaling: false,
    );
  } on Object {
    // Flutter's web engine knows fewer formats than the browser that gave the
    // size: no .ico, which a site's icon often is.
    return _Still(
      await browserImage(bytes, width: size.width, height: size.height),
    );
  }
}

/// A picture that is decoded already.
class _Still implements ui.Codec, ui.FrameInfo {
  const new(this.image);
  @override
  final ui.Image image;
  @override
  int get frameCount => 1;
  @override
  int get repetitionCount => 0;
  @override
  Duration get duration => Duration.zero;
  @override
  Future<ui.FrameInfo> getNextFrame() async => this;

  /// Whoever took the frame disposes the picture.
  @override
  void dispose() {}
}
