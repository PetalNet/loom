import "dart:async";
import "dart:js_interop";
import "dart:typed_data";

import "package:web/web.dart" as web;

import "download_name.dart";

Future<void> saveAttachment({
  required Uint8List bytes,
  required String filename,
  required String mimeType,
}) async {
  final String url = web.URL.createObjectURL(
    web.Blob([bytes.toJS].toJS, web.BlobPropertyBag(type: mimeType)),
  );
  final link = web.HTMLAnchorElement()
    ..href = url
    ..download = downloadName(filename);
  try {
    web.document.body!.appendChild(link);
    link.click();
  } finally {
    link.remove();
    // Some browsers resolve the download after the click handler returns.
    Timer(const Duration(seconds: 30), () => web.URL.revokeObjectURL(url));
  }
}
