import "dart:io";

import "package:flutter/services.dart";

const _channel = MethodChannel("dev.petalnet.loom/media_thumbnail");

/// Android decodes the frame or photo from a temporary file, so a long
/// video never crosses the platform channel.
Future<(Uint8List, int, int)?> renderThumbnail(
  Uint8List bytes,
  String mimetype,
  String name, {
  required bool video,
  required String output,
  required int maxWidth,
  required int maxHeight,
}) async {
  // Synchronous like the video player's temporary file, so only the
  // platform call waits.
  final dir = Directory.systemTemp.createTempSync("loom-thumbnail");
  try {
    final file = File("${dir.path}/${name.replaceAll(RegExp(r"[/\\]"), "_")}")
      ..writeAsBytesSync(bytes);
    final made = await _channel.invokeMethod<List<Object?>>("render", [
      file.path,
      video,
      output,
      maxWidth,
      maxHeight,
    ]);
    if (made case [final Uint8List data, final int w, final int h]) {
      return (data, w, h);
    }
    return null;
  } finally {
    dir.deleteSync(recursive: true);
  }
}
