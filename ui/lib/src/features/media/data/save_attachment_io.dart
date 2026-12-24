import "dart:io";
import "dart:typed_data";

import "package:android_file_picker/android_file_picker.dart";
import "package:file_selector/file_selector.dart";

import "download_name.dart";

/// Writes to a user-selected destination. Dismissing the picker writes nothing.
Future<void> saveAttachment({
  required Uint8List bytes,
  required String filename,
  required String mimeType,
}) async {
  if (Platform.isAndroid) {
    await FilePickerAndroid().saveFile(
      fileName: downloadName(filename),
      bytes: bytes,
      mimeType: mimeType,
    );
    return;
  }
  final FileSaveLocation? destination = await getSaveLocation(
    suggestedName: downloadName(filename),
  );
  if (destination != null) {
    await XFile.fromData(bytes, mimeType: mimeType).saveTo(destination.path);
  }
}
