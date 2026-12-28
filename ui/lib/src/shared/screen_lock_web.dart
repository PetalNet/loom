import "dart:async";
import "dart:js_interop";

import "package:web/web.dart" as web;

bool _on = false;
bool _asking = false;
web.WakeLockSentinel? _lock;
JSFunction? _shown;

/// The browser's Screen Wake Lock. A browser without it, or one that says no
/// (battery saver), lets the screen time out as usual.
void holdScreen({required bool on}) {
  _on = on;
  if (on) {
    // The browser drops the lock when the page is hidden.
    if (_shown == null) {
      _shown = ((web.Event _) => unawaited(_take())).toJS;
      web.document.addEventListener("visibilitychange", _shown);
    }
    unawaited(_take());
  } else {
    if (_shown case final shown?) {
      web.document.removeEventListener("visibilitychange", shown);
      _shown = null;
    }
    unawaited(_drop());
  }
}

Future<void> _take() async {
  if (!_on || _asking || !(_lock?.released ?? true)) return;
  _asking = true;
  try {
    _lock = await web.window.navigator.wakeLock.request("screen").toDart;
  } on Object {
    _lock = null;
  }
  _asking = false;
  // Let go while the browser was answering.
  if (!_on) await _drop();
}

Future<void> _drop() async {
  final web.WakeLockSentinel? lock = _lock;
  _lock = null;
  try {
    await lock?.release().toDart;
  } on Object {
    // Already released.
  }
}
