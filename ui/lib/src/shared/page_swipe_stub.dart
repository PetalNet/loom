import "package:flutter/foundation.dart" show visibleForTesting;

/// Only browsers swipe the page itself.
void holdPageSwipe({required bool held}) {}

/// Only browsers zoom the page itself, so elsewhere this is only remembered.
void holdPagePinch({required bool held}) => pagePinchHeld = held;

/// What [holdPagePinch] was last told.
@visibleForTesting
bool pagePinchHeld = false;
