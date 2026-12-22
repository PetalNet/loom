// The browser's own menu on a photo, as `Link` gives links theirs.
export "native_image_stub.dart"
    if (dart.library.js_interop) "native_image_web.dart";
