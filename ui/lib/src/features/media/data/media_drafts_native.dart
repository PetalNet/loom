import "package:flutter/services.dart";

const _drafts = MethodChannel("dev.petalnet.loom/media_drafts");

Future<Uint8List?> readDraft(String scope) =>
    _drafts.invokeMethod<Uint8List>("load", scope);
Future<void> writeDraft(String scope, Uint8List? data) =>
    _drafts.invokeMethod<void>("save", [scope, data]);
Future<void> setDraftAside(String scope) =>
    _drafts.invokeMethod<void>("setAside", scope);

Future<int> countDrafts() async =>
    await _drafts.invokeMethod<int>("count") ?? 0;
Future<void> discardDrafts() async {
  await _drafts.invokeMethod<int>("discardAll");
}
