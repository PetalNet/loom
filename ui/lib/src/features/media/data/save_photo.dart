import "dart:io";

import "package:flutter/foundation.dart" show Uint8List, kIsWeb;
import "package:path_provider/path_provider.dart";
import "package:share_plus/share_plus.dart" show XFile;

import "../../session/domain/session.dart";
import "../application/source_resolver.dart";
import "download_name.dart";

/// Saves the original file of a photo, as it was sent, among the downloads.
/// Returns what to tell the person about it.
Future<String> savePhoto(LoomSession session, MediaInfo media) async {
  try {
    String name = downloadName(media.filename);
    final file = XFile.fromData(
      Uint8List.fromList(await session.resolveMediaBytes(source: media.source)),
      mimeType: media.mimetype ?? "image/jpeg",
      name: name,
    );
    if (kIsWeb) {
      // On the web saveTo downloads the file through the browser.
      await file.saveTo(name);
    } else {
      final Directory dir =
          await getDownloadsDirectory() ??
          await getApplicationDocumentsDirectory();
      // Cameras and bridges reuse names, and saveTo replaces a file.
      for (var copy = 1; File("${dir.path}/$name").existsSync(); copy++) {
        name = downloadName(media.filename, copy: copy);
      }
      await file.saveTo("${dir.path}/$name");
    }
    return "Saved $name";
  } on Object {
    return "Could not save this photo.";
  }
}
