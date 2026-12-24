import "dart:io";
import "dart:math" as math;

import "package:flutter/services.dart";

const _channel = MethodChannel("dev.petalnet.loom/media_thumbnail");

/// How much of the file each write hands to the I/O thread. Handing over a
/// piece copies it on the UI thread, so a piece has to be small enough to
/// copy well inside one frame.
const int _piece = 1 << 20;

/// Android decodes the frame or photo from a temporary file, so a long
/// video never crosses the platform channel.
///
/// Nothing here waits on the disk on the UI thread: a send is on screen
/// while this runs, and writing a whole video in one go froze it.
Future<(Uint8List, int, int)?> renderThumbnail(
  Uint8List bytes,
  String mimetype,
  String name, {
  required bool video,
  required String output,
  required int maxWidth,
  required int maxHeight,
}) async {
  final Directory dir = await Directory.systemTemp.createTemp("loom-thumbnail");
  try {
    final file = File("${dir.path}/${name.replaceAll(RegExp(r"[/\\]"), "_")}");
    final RandomAccessFile sink = await file.open(mode: FileMode.writeOnly);
    try {
      for (var at = 0; at < bytes.length; at += _piece) {
        await sink.writeFrom(bytes, at, math.min(at + _piece, bytes.length));
      }
    } finally {
      await sink.close();
    }
    final List<Object?>? made = await _channel.invokeMethod<List<Object?>>(
      "render",
      [file.path, video, output, maxWidth, maxHeight],
    );
    if (made case [final Uint8List data, final int w, final int h]) {
      return (data, w, h);
    }
    return null;
  } finally {
    // Not awaited: the preview is ready, and the send should not wait for
    // the cleanup. A failed delete leaves the file to the system's own
    // clearing of its temporary folder.
    dir.delete(recursive: true).ignore();
  }
}
