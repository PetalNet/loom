import "package:flutter_hooks/flutter_hooks.dart";

import "screen_lock_io.dart"
    if (dart.library.js_interop) "screen_lock_web.dart";

/// How many widgets want the screen on just now.
int _wanted = 0;

/// Keeps the screen from turning off while [on] is true and this widget is
/// there: while the microphone is on.
void useKeepAwake({required bool on}) {
  useEffect(() {
    if (!on) return null;
    if (_wanted++ == 0) holdScreen(on: true);
    return () {
      if (--_wanted == 0) holdScreen(on: false);
    };
  }, [on]);
}
