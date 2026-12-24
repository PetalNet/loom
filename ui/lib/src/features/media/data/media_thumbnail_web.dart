import "dart:async";
import "dart:js_interop";
import "dart:math" as math;
import "dart:typed_data";

import "package:web/web.dart" as web;

import "../../../components/image_size_web.dart";
import "../../../components/small_image.dart";

/// How long a video may take to show a frame. Shorter than the caller's own
/// limit, so this function always gets to let go of the video itself: a
/// caller that gives up first leaves the blob URL, and the whole file behind
/// it, held until the tab is reloaded.
const _videoLimit = Duration(seconds: 5);

/// How long to wait for a frame before playing the video to get one.
const _nudgeAfter = Duration(milliseconds: 600);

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
    final int eighths = await fullViewEighths(bytes);
    if (eighths < 8) {
      // Larger than the browser should decode whole.
      final (int width, int height) = await pictureSize(bytes);
      final num scale = math.min(maxWidth / width, maxHeight / height);
      final web.VideoFrame frame = await reducedFrame(
        bytes,
        (width * scale).ceil(),
        (height * scale).ceil(),
      );
      try {
        return await _encode(frame, width, height, output, maxWidth, maxHeight);
      } finally {
        frame.close();
      }
    }
    final web.ImageBitmap bitmap = await web.window
        .createImageBitmap(blob)
        .toDart;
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
  final String url = web.URL.createObjectURL(blob);
  final player = web.HTMLVideoElement()
    ..muted = true
    ..playsInline = true
    ..preload = "auto";
  try {
    return await _poster(
      player,
      url,
      output,
      maxWidth,
      maxHeight,
    ).timeout(_videoLimit);
  } finally {
    player
      ..pause()
      ..removeAttribute("src")
      ..load();
    web.URL.revokeObjectURL(url);
  }
}

/// A frame from a little way into the video at [url], scaled and encoded.
Future<(Uint8List, int, int)?> _poster(
  web.HTMLVideoElement player,
  String url,
  String output,
  int maxWidth,
  int maxHeight,
) async {
  // Most browsers load a frame for a video that is not on the page and not
  // playing. Some load only its size and length until it plays (iOS Safari
  // is the known one), so `loadeddata` never comes: play it, muted and
  // inline, which needs no tap, until a frame is there.
  final nudge = Timer(_nudgeAfter, () {
    if (player.readyState < web.HTMLMediaElement.HAVE_CURRENT_DATA) {
      player.play().toDart.ignore();
    }
  });
  try {
    await _event(player, "loadeddata", () => player.src = url);
  } finally {
    nudge.cancel();
    player.pause();
  }
  final double length = player.duration;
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
}

/// Completes when [player] fires [name] after [start], or fails on its error.
Future<void> _event(
  web.HTMLVideoElement player,
  String name,
  void Function() start,
) async {
  final done = Completer<void>();
  final JSExportedDartFunction<Null Function(web.Event _)> ok = ((web.Event _) {
    if (!done.isCompleted) done.complete();
  }).toJS;
  final JSExportedDartFunction<Null Function(web.Event _)> failed =
      ((web.Event _) {
        if (!done.isCompleted) {
          done.completeError(StateError("video unreadable"));
        }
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
  final num scale = math.min(1, math.min(maxWidth / width, maxHeight / height));
  final int w = math.max(1, (width * scale).round());
  final int h = math.max(1, (height * scale).round());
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
  final web.Blob? blob = await encoded.future;
  // A browser that cannot write the format falls back to another one.
  if (blob == null || blob.type != output) return null;
  final Uint8List data = (await blob.arrayBuffer().toDart).toDart.asUint8List();
  return (data, w, h);
}
