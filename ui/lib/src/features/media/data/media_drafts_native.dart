import "package:flutter/services.dart";

const _drafts = MethodChannel("dev.petalnet.loom/media_drafts");

Future<Uint8List?> readDraft(String scope) =>
    _drafts.invokeMethod<Uint8List>("load", scope);
Future<void> writeDraft(String scope, Uint8List? data) =>
    _drafts.invokeMethod<void>("save", [scope, data]);
