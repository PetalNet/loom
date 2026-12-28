import "dart:async";

import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/app/screens.dart";
import "package:loom_ui_shell/src/features/composer/application/room_drafts.dart";
import "package:loom_ui_shell/src/features/media/data/media_drafts.dart";
import "package:loom_ui_shell/src/features/openbubbles/data/store.dart";

/// Loads the screens that the web downloads later (#73) before any test.
/// Even off the web loading one takes real time, which a widget test's fake
/// clock never waits for: its page would stay on the spinner. A test of one
/// that isn't in takes it out with `DeferredLibrary.replace`.
///
/// Each test starts with the queues of saved drafts and history empty: one
/// left waiting on an earlier test's clock would never move again.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  await warmScreens();
  setUp(() {
    MediaDrafts.reset();
    RoomDrafts.reset();
    HistoryStore.reset();
  });
  await testMain();
}
