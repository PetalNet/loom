// The browser's own gestures on the page, held off while they mean something
// in Loom: Chrome's sideways swipe through history, and pinch zoom.
export "page_swipe_stub.dart"
    if (dart.library.js_interop) "page_swipe_web.dart";
