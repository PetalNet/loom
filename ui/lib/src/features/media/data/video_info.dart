import "dart:async";

import "package:flutter/foundation.dart";
import "package:video_player/video_player.dart";

import "video_source.dart";

/// Width, height and length in ms of a video, read by loading its metadata
/// in the player; nulls when the platform cannot read it. Never holds up a
/// send for more than a few seconds.
Future<(int?, int?, int?)> videoInfo(
  Uint8List bytes,
  String mimetype,
  String name,
) async {
  final (VideoPlayerController ctrl, void Function() release) = videoFromBytes(
    bytes,
    mimetype,
    name,
  );
  try {
    await ctrl.initialize().timeout(const Duration(seconds: 5));
    final VideoPlayerValue v = ctrl.value;
    final int ms = v.duration.inMilliseconds;
    return (
      v.size.width > 0 ? v.size.width.round() : null,
      v.size.height > 0 ? v.size.height.round() : null,
      ms > 0 ? ms : null,
    );
  } on Object {
    return (null, null, null);
  } finally {
    unawaited(ctrl.dispose());
    release();
  }
}
