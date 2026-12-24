import "dart:async";

import "package:flutter/foundation.dart";

import "../../session/data/dto.dart" show MediaThumbnail;
import "media_thumbnail_native.dart"
    if (dart.library.js_interop) "media_thumbnail_web.dart"
    as platform;

/// The largest preview sent with a photo or video. Other Matrix clients
/// ask for the same box.
const thumbnailWidth = 800;
const thumbnailHeight = 600;

/// The platform's renderer: the preview's bytes, width and height, or null
/// when it cannot read the file.
typedef ThumbnailRenderer = Future<(Uint8List, int, int)?> Function(
  Uint8List bytes,
  String mimetype,
  String name, {
  required bool video,
  required String output,
  required int maxWidth,
  required int maxHeight,
});

/// The preview's format: PNG keeps the transparency these formats can
/// carry, JPEG is smallest for camera photos and video frames.
String thumbnailMime(String mimetype) => switch (mimetype) {
  "image/png" || "image/gif" || "image/webp" => "image/png",
  _ => "image/jpeg",
};

/// Whether a preview is worth making: always for a video (its poster), and
/// for a photo larger than the preview box. A small photo is its own preview.
bool wantsThumbnail(String mimetype, int? width, int? height) {
  if (mimetype.startsWith("video/")) return true;
  if (!mimetype.startsWith("image/") || mimetype == "image/svg+xml") {
    return false;
  }
  if (width == null || height == null) return true;
  return width > thumbnailWidth || height > thumbnailHeight;
}

/// A video's poster frame or a downscaled photo to send beside the file, so
/// other clients show it without downloading the whole thing. Null when no
/// preview is needed or the platform cannot make one; never throws, and
/// never holds up a send for more than a few seconds.
Future<MediaThumbnail?> mediaThumbnail(
  Uint8List bytes,
  String mimetype,
  String name, {
  int? width,
  int? height,
  ThumbnailRenderer render = platform.renderThumbnail,
  Duration limit = const Duration(seconds: 8),
}) async {
  if (!wantsThumbnail(mimetype, width, height)) return null;
  final bool video = mimetype.startsWith("video/");
  final String output = thumbnailMime(mimetype);
  try {
    final (Uint8List, int, int)? made = await render(
      bytes,
      mimetype,
      name,
      video: video,
      output: output,
      maxWidth: thumbnailWidth,
      maxHeight: thumbnailHeight,
    ).timeout(limit);
    if (made == null) return null;
    final (Uint8List data, int w, int h) = made;
    if (data.isEmpty || w <= 0 || h <= 0) return null;
    // A preview no smaller than the photo saves nobody a download.
    if (!video && data.length >= bytes.length) return null;
    return MediaThumbnail(bytes: data, mimetype: output, width: w, height: h);
  } on Object {
    return null;
  }
}
