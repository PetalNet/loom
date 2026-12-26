import "dart:async";

import "package:loom_ui_shell/src/app/screens.dart";

/// Loads the screens that the web downloads later (#73) before any test.
/// Even off the web loading one takes real time, which a widget test's fake
/// clock never waits for: its page would stay on the spinner. A test of one
/// that isn't in takes it out with `DeferredLibrary.replace`.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  await warmScreens();
  await testMain();
}
