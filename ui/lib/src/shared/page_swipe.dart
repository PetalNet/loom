// Chrome's own sideways swipe through the page's history, held off while a
// drag means something in Loom.
export "page_swipe_stub.dart"
    if (dart.library.js_interop) "page_swipe_web.dart";
