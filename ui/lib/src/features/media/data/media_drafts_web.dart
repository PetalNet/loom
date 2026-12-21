import "dart:js_interop";
import "dart:typed_data";

@JS("loomMediaDrafts.read")
external JSPromise<JSUint8Array?> _read(String scope);
@JS("loomMediaDrafts.write")
external JSPromise<JSAny?> _write(String scope, JSUint8Array? data);

Future<Uint8List?> readDraft(String scope) async =>
    (await _read(scope).toDart)?.toDart;
Future<void> writeDraft(String scope, Uint8List? data) async {
  await _write(scope, data?.toJS).toDart;
}
