import "package:flutter/foundation.dart"
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import "package:flutter/services.dart";
import "package:image_picker/image_picker.dart" show XFile;

import "pasted_image.dart";

/// Platform channel for reading images from Android's system clipboard when
/// the user explicitly triggers Paste (context menu or hardware Ctrl+V).
const clipboardImageChannel = MethodChannel(
  "dev.petalnet.loom/clipboard_image",
);

bool get _supported =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// Whether the system clipboard currently describes an image (`image/*`).
///
/// On Android this inspects `primaryClipDescription` only, so it does not
/// trigger the Android 12+ clipboard-access toast.
Future<bool> hasClipboardImage() async {
  if (!_supported) return false;
  try {
    return await clipboardImageChannel.invokeMethod<bool>("hasImage") ?? false;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}

/// Reads any image items currently on the Android system clipboard.
///
/// Returns `null` when the clipboard does not hold an image (so callers can
/// fall back to plain-text paste), an empty list when an image was present on
/// the clipboard but could not be read, or the decoded [XFile]s to stage.
Future<List<XFile>?> readClipboardImages() async {
  if (!_supported) return null;
  final List<Object?>? raw;
  try {
    raw = await clipboardImageChannel.invokeMethod<List<Object?>>("read");
  } on PlatformException {
    return const [];
  } on MissingPluginException {
    return null;
  }
  if (raw == null) return null;
  final files = <XFile>[];
  for (final Object? entry in raw) {
    if (entry is! Map<Object?, Object?>) continue;
    final Object? bytes = entry["bytes"];
    final Object? mime = entry["mime"];
    final Object? name = entry["name"];
    if (bytes is! Uint8List) continue;
    final XFile? file = xFileFromPastedImage(
      bytes: bytes,
      mimeType: mime is String ? mime : null,
      name: name is String ? name : null,
    );
    if (file != null) files.add(file);
  }
  return files;
}
