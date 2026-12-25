import "package:flutter/foundation.dart"
    show TargetPlatform, defaultTargetPlatform;
import "package:web/web.dart" as web;

/// While [held], Chrome on Android leaves sideways drags on the page to Loom
/// instead of going back through history. Android's own swipe from the screen
/// edge is the system's and still goes back.
void holdPageSwipe({required bool held}) {
  if (defaultTargetPlatform != TargetPlatform.android) return;
  (web.document.documentElement as web.HTMLElement?)?.style.setProperty(
    "overscroll-behavior-x",
    held ? "none" : "",
  );
}

/// While [held], a pinch goes to Loom instead of zooming the page, unless the
/// page is zoomed in already. `web/index.html` reads the class.
void holdPagePinch({required bool held}) =>
    web.document.documentElement?.classList.toggle("photo-pinch", held);
