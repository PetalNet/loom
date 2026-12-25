import "package:flutter/services.dart";

import "damaged_draft.dart";

const _drafts = MethodChannel("dev.petalnet.loom/media_drafts");

Future<Uint8List?> readDraft(String scope) async {
  try {
    return await _drafts.invokeMethod<Uint8List>("load", scope);
  } on PlatformException catch (e) {
    if (e.code == "draft_damaged") throw const DamagedDraft();
    rethrow;
  }
}

/// With [apart], what this replaces is damaged and is kept apart.
Future<void> writeDraft(String scope, Uint8List? data, {bool apart = false}) =>
    _drafts.invokeMethod<void>(apart ? "replace" : "save", [scope, data]);

Future<int> countDrafts() async =>
    await _drafts.invokeMethod<int>("count") ?? 0;
Future<void> discardDrafts() async {
  await _drafts.invokeMethod<int>("discardAll");
}
