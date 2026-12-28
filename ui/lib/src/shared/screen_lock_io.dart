import "dart:async";

import "package:flutter/foundation.dart";
import "package:flutter/services.dart";

const _screen = MethodChannel("dev.petalnet.loom/screen");

/// Android's FLAG_KEEP_SCREEN_ON on Loom's window (MainActivity.kt). The
/// other native platforms have no release yet.
void holdScreen({required bool on}) {
  if (defaultTargetPlatform != TargetPlatform.android) return;
  // Without it the screen times out as usual.
  unawaited(
    _screen
        .invokeMethod<void>("keepOn", on)
        .catchError((Object _) {}, test: (e) => e is MissingPluginException),
  );
}
