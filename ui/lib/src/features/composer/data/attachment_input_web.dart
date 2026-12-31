import "dart:js_interop";
import "dart:ui";

import "package:image_picker/image_picker.dart";
import "package:web/web.dart" as web;

import "pasted_image.dart";

void Function() listenForAttachments({
  required bool Function(Offset? point) accepts,
  required void Function(List<XFile> files) onFiles,
}) {
  final urls = <String>[];
  void take(
    web.Event event,
    web.DataTransfer? transfer, {
    required bool isPaste,
  }) {
    if (transfer == null) return;
    final fromItems = <web.File>[];
    final web.DataTransferItemList items = transfer.items;
    for (var i = 0; i < items.length; i++) {
      final web.DataTransferItem item = items[i];
      if (item.kind != "file") continue;
      final web.File? file = item.getAsFile();
      if (file != null) fromItems.add(file);
    }
    final fromFiles = <web.File>[];
    final web.FileList files = transfer.files;
    for (var i = 0; i < files.length; i++) {
      final web.File? file = files.item(i);
      if (file != null) fromFiles.add(file);
    }
    final List<web.File> chosen = selectTransferFiles(
      items: fromItems,
      files: fromFiles,
      sizeOf: (file) => file.size,
      skipEmpty: isPaste,
    );
    if (chosen.isEmpty) return;
    event.preventDefault();
    final batch = <XFile>[];
    for (final file in chosen) {
      final String url = web.URL.createObjectURL(file);
      urls.add(url);
      final String? mime = normalizeMimeType(file.type);
      final String name = pastedFileName(name: file.name, mimeType: mime);
      batch.add(XFile(url, name: name, mimeType: mime, length: file.size));
    }
    onFiles(batch);
  }

  final JSExportedDartFunction<Null Function(web.ClipboardEvent e)> paste =
      ((web.ClipboardEvent e) {
        if (accepts(null)) take(e, e.clipboardData, isPaste: true);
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
          take(e, e.dataTransfer, isPaste: false);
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
