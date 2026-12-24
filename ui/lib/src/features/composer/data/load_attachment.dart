import "dart:typed_data";

import "dart:ui";

import "package:image_picker/image_picker.dart" show XFile;
import "package:material_ui/material_ui.dart" show decodeImageFromList;

import "../../media/data/video_source.dart";
import "../../media/presentation/review.dart" show ReviewPick;
import "../../networks/chat_adapter.dart" show ChatAttachment;

/// Reads a picked file and, for a photo or video, its size. [voiceMs] is
/// the length of a voice note that is sent as one, and [waveform] its
/// loudness over time.
Future<ChatAttachment> loadAttachment(
  ReviewPick item, {
  int? voiceMs,
  List<double>? waveform,
}) async {
  final XFile x = item.file;
  final Uint8List bytes = await x.readAsBytes();
  final String name = x.name.isNotEmpty ? x.name : x.path.split("/").last;
  final String ext = name.split(".").last.toLowerCase();
  final String mime =
      x.mimeType ??
      switch (ext) {
        "jpg" || "jpeg" => "image/jpeg",
        "png" => "image/png",
        "gif" => "image/gif",
        "webp" => "image/webp",
        "heic" => "image/heic",
        "m4a" => "audio/mp4",
        "mp4" || "m4v" => "video/mp4",
        "mov" => "video/quicktime",
        "webm" => "video/webm",
        "pdf" => "application/pdf",
        _ => "application/octet-stream",
      };
  int? w;
  int? h;
  int? ms;
  if (mime.startsWith("video/")) {
    // The player reads the length and frame size from the file's
    // metadata (the browser's video element on web).
    (w, h, ms) = await videoInfo(bytes, mime, name);
  } else if (mime.startsWith("image/")) {
    try {
      final Image img = await decodeImageFromList(bytes);
      (w, h) = (img.width, img.height);
      img.dispose();
    } on Object {
      // Size is optional metadata.
    }
  }
  return (
    bytes: bytes,
    name: name,
    mime: mime,
    caption: item.caption.trim(),
    width: w,
    height: h,
    durationMs: voiceMs ?? ms,
    voice: voiceMs != null,
    waveform: voiceMs != null ? waveform : null,
  );
}
