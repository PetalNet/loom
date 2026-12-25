import "dart:js_interop";
import "dart:typed_data";

import "damaged_draft.dart";

@JS("loomMediaDrafts.read")
external JSPromise<JSAny?> _read(String scope);
@JS("loomMediaDrafts.write")
external JSPromise<JSAny?> _write(String scope, JSUint8Array? data, bool apart);

Future<Uint8List?> readDraft(String scope) async {
  final JSAny? data = await _read(scope).toDart;
  if (data.isA<JSBoolean>()) throw const DamagedDraft();
  return (data as JSUint8Array?)?.toDart;
}

/// With [apart], what this replaces is damaged and is kept apart.
Future<void> writeDraft(
  String scope,
  Uint8List? data, {
  bool apart = false,
}) async {
  await _write(scope, data?.toJS, apart).toDart;
}

@JS("loomMediaDrafts.count")
external JSPromise<JSNumber> _count();
@JS("loomMediaDrafts.discardAll")
external JSPromise<JSAny?> _discardAll();

Future<int> countDrafts() async => (await _count().toDart).toDartInt;
Future<void> discardDrafts() async {
  await _discardAll().toDart;
}
