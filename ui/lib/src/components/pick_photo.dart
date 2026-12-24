import "package:flutter/foundation.dart";
import "package:image_picker/image_picker.dart";
import "package:material_ui/material_ui.dart";

import "../features/session/domain/session.dart";
import "confirm_dialog.dart";
import "small_image.dart";

/// The largest photo a profile or a room takes; the core checks it again.
const int _most = 5 * 1024 * 1024;

extension PickPhoto on BuildContext {
  /// Picks a JPEG or PNG for a profile or a room and shows it for a yes.
  /// `bytes` is the photo to use, `wrong` what to tell the user when it
  /// can't be used; both are null when they backed out.
  ///
  /// [note] says who will see it. What the file says beside the picture
  /// (where it was taken, on what) is not asked for here, and the core
  /// takes out whatever comes with it before the upload.
  Future<({Uint8List? bytes, String? wrong})> pickPhoto({
    required String note,
    Network? network,
  }) async {
    const ({Null bytes, Null wrong}) none = (bytes: null, wrong: null);
    final XFile? file = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 1024,
      maxHeight: 1024,
      requestFullMetadata: false,
    );
    if (file == null || !mounted) return none;
    if (await file.length() > _most) {
      return (bytes: null, wrong: "Choose a JPEG or PNG up to 5 MiB.");
    }
    final Uint8List bytes = await file.readAsBytes();
    if (!mounted) return none;
    final bool jpeg = bytes.length >= 8 && bytes[0] == 0xff && bytes[1] == 0xd8;
    final bool png = bytes.length >= 8 && bytes[0] == 0x89 && bytes[1] == 0x50;
    if (!jpeg && !png) {
      return (bytes: null, wrong: "Choose a JPEG or PNG image.");
    }
    try {
      await checkPicture(bytes);
    } on Object {
      return (bytes: null, wrong: "Couldn’t preview that image.");
    }
    if (!mounted) return none;
    final preview = MemoryImage(bytes);
    var valid = true;
    await precacheImage(preview, this, onError: (_, _) => valid = false);
    if (!valid) return (bytes: null, wrong: "Couldn’t preview that image.");
    if (!mounted ||
        !await confirm(
          title: "Use this photo?",
          action: "Use photo",
          destructive: false,
          subject: Center(
            child: CircleAvatar(radius: 52, backgroundImage: preview),
          ),
          network: network,
          note: note,
        )) {
      return none;
    }
    return (bytes: bytes, wrong: null);
  }
}
