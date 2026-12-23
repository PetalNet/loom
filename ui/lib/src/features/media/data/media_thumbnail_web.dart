import "dart:async";
import "dart:js_interop";
import "dart:math" as math;
import "dart:typed_data";

import "package:web/web.dart" as web;

/// The browser decodes the photo or the video's first shown frame and a
/// canvas scales and encodes it.
Future<(Uint8List, int, int)?> renderThumbnail(
  Uint8List bytes,
  String mimetype,
  String name, {
  required bool video,
  required String output,
  required int maxWidth,
  required int maxHeight,
}) async {
  final blob = web.Blob([bytes.toJS].toJS, web.BlobPropertyBag(type: mimetype));
  if (!video) {
    final bitmap = await web.window.createImageBitmap(blob).toDart;
    try {
      return await _encode(
        bitmap,
        bitmap.width,
        bitmap.height,
        output,
        maxWidth,
        maxHeight,
      );
    } finally {
      bitmap.close();
    }
  }
  final url = web.URL.createObjectURL(blob);
  final player = web.HTMLVideoElement()
    ..muted = true
    ..playsInline = true
    ..preload = "auto";
  try {
    await _event(player, "loadeddata", () => player.src = url);
    final length = player.duration;
    // The very first frame is often black; step a little way in.
    if (length.isFinite && length > 0.2) {
      await _event(
        player,
        "seeked",
        () => player.currentTime = math.min(1, length / 2),
      );
    }
    return await _encode(
      player,
      player.videoWidth,
      player.videoHeight,
      output,
      maxWidth,
      maxHeight,
    );
  } finally {
    player
      ..removeAttribute("src")
      ..load();
    web.URL.revokeObjectURL(url);
  }
}

/// Completes when [player] fires [name] after [start], or fails on its error.
Future<void> _event(
  web.HTMLVideoElement player,
  String name,
  void Function() start,
) async {
  final done = Completer<void>();
  final ok = ((web.Event _) {
    if (!done.isCompleted) done.complete();
  }).toJS;
  final failed = ((web.Event _) {
    if (!done.isCompleted) done.completeError(StateError("video unreadable"));
  }).toJS;
  player
    ..addEventListener(name, ok)
    ..addEventListener("error", failed);
  try {
    start();
    await done.future;
  } finally {
    player
      ..removeEventListener(name, ok)
      ..removeEventListener("error", failed);
  }
}

Future<(Uint8List, int, int)?> _encode(
  JSObject source,
  int width,
  int height,
  String output,
  int maxWidth,
  int maxHeight,
) async {
  if (width <= 0 || height <= 0) return null;
  final scale = math.min(1, math.min(maxWidth / width, maxHeight / height));
  final w = math.max(1, (width * scale).round());
  final h = math.max(1, (height * scale).round());
  final canvas = web.HTMLCanvasElement()
    ..width = w
    ..height = h;
  final context = canvas.getContext("2d") as web.CanvasRenderingContext2D?;
  if (context == null) return null;
  context.drawImage(source, 0, 0, w, h);
  final encoded = Completer<web.Blob?>();
  canvas.toBlob(
    ((web.Blob? blob) {
      if (!encoded.isCompleted) encoded.complete(blob);
    }).toJS,
    output,
    0.8.toJS,
  );
  final blob = await encoded.future;
  // A browser that cannot write the format falls back to another one.
  if (blob == null || blob.type != output) return null;
  final data = (await blob.arrayBuffer().toDart).toDart.asUint8List();
  return (data, w, h);
}
