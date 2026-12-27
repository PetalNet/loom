import "dart:convert";
import "dart:js_interop";
import "dart:js_interop_unsafe";
import "dart:typed_data";
import "dart:ui" as ui;
import "dart:ui_web" as ui_web;

import "package:web/web.dart" as web;

/// The size the browser's own decoder gives the picture in [bytes]. An
/// image element that is never drawn is loaded without decoding its pixels.
Future<(int, int)> imageSize(Uint8List bytes) async {
  final String url = web.URL.createObjectURL(web.Blob([bytes.toJS].toJS));
  final image = web.HTMLImageElement();
  try {
    final Future<web.Event> loaded = image.onLoad.first;
    final Future<Never> failed = image.onError.first.then<Never>(
      (_) => throw const FormatException("not a picture"),
    );
    image.src = url;
    await Future.any([loaded, failed]);
    return (image.naturalWidth, image.naturalHeight);
  } finally {
    web.URL.revokeObjectURL(url);
    image.src = "";
  }
}

/// The browser's own image decoder (WebCodecs), which package:web leaves out.
@JS("ImageDecoder")
extension type _ImageDecoder._(JSObject _) implements JSObject {
  external new(_ImageDecoderInit init);
  external JSPromise<_ImageDecodeResult> decode();
  external void close();
}

extension type _ImageDecoderInit._(JSObject _) implements JSObject {
  external new({
    String type,
    JSUint8Array data,
    int desiredWidth,
    int desiredHeight,
  });
}

extension type _ImageDecodeResult._(JSObject _) implements JSObject {
  external web.VideoFrame get image;
}

/// A plain JPEG of 64 by 64 pixels.
const _probe =
    "/9j/2wBDAAEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEB"
    "AQEBAQEBAQEBAQEBAQEBAQH/wAALCABAAEABAREA/8QAFAABAAAAAAAAAAAAAAAAAAAAAP/E"
    "ABQQAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQEAAD8AAAAAAAAAAAAAAAAAAAAAAP/Z";

Future<bool>? _reduces;

/// Whether this browser decodes a JPEG straight to a smaller size. Chromium's
/// decoder does; others may ignore the size they are asked for, or have no
/// such decoder. So it is tried once, on a picture where it can't hurt.
Future<bool> reducesJpegs() => _reduces ??= () async {
  if (!globalContext.has("ImageDecoder")) return false;
  try {
    final web.VideoFrame frame = await reducedFrame(base64Decode(_probe), 8, 8);
    final bool reduced = frame.displayWidth < 64;
    frame.close();
    return reduced;
  } on Object {
    return false;
  }
}();

/// The JPEG in [bytes] decoded to about [width] by [height], for a browser
/// where [reducesJpegs] holds. The caller closes it.
Future<web.VideoFrame> reducedFrame(
  Uint8List bytes,
  int width,
  int height,
) async {
  final decoder = _ImageDecoder(
    _ImageDecoderInit(
      type: "image/jpeg",
      data: bytes.toJS,
      desiredWidth: width,
      desiredHeight: height,
    ),
  );
  try {
    return (await decoder.decode().toDart).image;
  } finally {
    decoder.close();
  }
}

/// [reducedFrame], for Flutter to paint.
Future<ui.Image> reducedJpeg(Uint8List bytes, int width, int height) async {
  final web.VideoFrame frame = await reducedFrame(bytes, width, height);
  try {
    final web.ImageBitmap bitmap = await web.window
        .createImageBitmap(frame)
        .toDart;
    return await ui_web.createImageFromImageBitmap(bitmap);
  } finally {
    frame.close();
  }
}

/// The picture in [bytes] decoded by the browser, for Flutter to paint. With a
/// [width] or a [height] it is scaled to that, in proportion.
Future<ui.Image> browserImage(
  Uint8List bytes, {
  int? width,
  int? height,
}) async {
  final options = web.ImageBitmapOptions(resizeQuality: "high");
  if (width != null) options.resizeWidth = width;
  if (height != null) options.resizeHeight = height;
  final web.ImageBitmap bitmap = await web.window
      .createImageBitmap(web.Blob([bytes.toJS].toJS), options)
      .toDart;
  return await ui_web.createImageFromImageBitmap(bitmap);
}
