import "dart:ui";

import "package:flutter/foundation.dart" show visibleForTesting;
import "package:image_picker/image_picker.dart";

typedef AttachmentListener = ({
  bool Function(Offset? point) accepts,
  void Function(List<XFile> files) onFiles,
});

/// Who listens now. Files reach a page on the web only; here a test drops
/// them.
@visibleForTesting
final attachmentListeners = <AttachmentListener>[];

void Function() listenForAttachments({
  required bool Function(Offset? point) accepts,
  required void Function(List<XFile> files) onFiles,
}) {
  final AttachmentListener listener = (accepts: accepts, onFiles: onFiles);
  attachmentListeners.add(listener);
  return () => attachmentListeners.remove(listener);
}
