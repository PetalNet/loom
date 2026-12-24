import "dart:js_interop";
import "dart:ui";

import "package:image_picker/image_picker.dart";
import "package:web/web.dart" as web;

void Function() listenForAttachments({
  required bool Function(Offset? point) accepts,
  required void Function(List<XFile> files) onFiles,
}) {
  final urls = <String>[];
  void take(web.Event event, web.DataTransfer? transfer) {
    final web.FileList? files = transfer?.files;
    if (files == null || files.length == 0) return;
    event.preventDefault();
    final batch = <XFile>[];
    for (var i = 0; i < files.length; i++) {
      final web.File file = files.item(i)!;
      final String url = web.URL.createObjectURL(file);
      urls.add(url);
      batch.add(
        XFile(
          url,
          name: file.name,
          mimeType: file.type.isEmpty ? null : file.type,
          length: file.size,
        ),
      );
    }
    onFiles(batch);
  }

  final JSExportedDartFunction<Null Function(web.ClipboardEvent e)> paste =
      ((web.ClipboardEvent e) {
        if (accepts(null)) take(e, e.clipboardData);
      }).toJS;
  final JSExportedDartFunction<Null Function(web.DragEvent e)> drag =
      ((web.DragEvent e) {
        if (accepts(Offset(e.clientX.toDouble(), e.clientY.toDouble())) &&
            (e.dataTransfer?.types.toDart.any((s) => s.toDart == "Files") ??
                false)) {
          e.preventDefault();
        }
      }).toJS;
  final JSExportedDartFunction<Null Function(web.DragEvent e)> drop =
      ((web.DragEvent e) {
        if (accepts(Offset(e.clientX.toDouble(), e.clientY.toDouble()))) {
          take(e, e.dataTransfer);
        }
      }).toJS;
  web.window.addEventListener("paste", paste, true.toJS);
  web.window.addEventListener("dragover", drag);
  web.window.addEventListener("drop", drop);
  return () {
    web.window.removeEventListener("paste", paste, true.toJS);
    web.window.removeEventListener("dragover", drag);
    web.window.removeEventListener("drop", drop);
    // JS interop disallows taking a tear-off of this external method.
    // ignore: prefer_foreach
    for (final url in urls) {
      web.URL.revokeObjectURL(url);
    }
  };
}
