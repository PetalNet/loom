import "dart:js_interop";
import "dart:typed_data";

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
