import "dart:js_interop";
import "dart:typed_data";

@JS("loomMediaDrafts.read")
external JSPromise<JSUint8Array?> _read(String scope);
@JS("loomMediaDrafts.write")
external JSPromise<JSAny?> _write(String scope, JSUint8Array? data);
@JS("loomMediaDrafts.setAside")
external JSPromise<JSAny?> _setAside(String scope);

Future<Uint8List?> readDraft(String scope) async =>
    (await _read(scope).toDart)?.toDart;
Future<void> writeDraft(String scope, Uint8List? data) async {
  await _write(scope, data?.toJS).toDart;
}

Future<void> setDraftAside(String scope) async {
  await _setAside(scope).toDart;
}

@JS("loomMediaDrafts.count")
external JSPromise<JSNumber> _count();
@JS("loomMediaDrafts.discardAll")
external JSPromise<JSAny?> _discardAll();

Future<int> countDrafts() async => (await _count().toDart).toDartInt;
Future<void> discardDrafts() async {
  await _discardAll().toDart;
}
