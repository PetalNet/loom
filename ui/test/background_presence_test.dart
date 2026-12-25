import "dart:async";

import "package:checks/checks.dart";
import "package:clock/clock.dart";
import "package:flutter/widgets.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_spike/src/rust/api/loom.dart" as rust;
import "package:loom_ui_shell/src/features/ghost/ghost_store.dart";
import "package:loom_ui_shell/src/features/push/application/matrix_delivery.dart";
import "package:loom_ui_shell/src/features/session/data/live_session.dart";
import "package:shared_preferences/shared_preferences.dart";

const _me = "@one:example.org";

/// The Rust client, of which Android's engines all hold the same one.
class _Core extends Fake implements rust.LoomSession {
  final said = <String>[];
  final syncs = <StreamController<String>>[];

  /// Holds up the next call, as the bridge can.
  Completer<void>? held;

  @override
  Future<String> userId() async => _me;

  @override
  Future<void> setGhostPresence({required bool offline}) async {
    final Completer<void>? wait = held;
    held = null;
    await wait?.future;
    said.add(offline ? "offline" : "online");
  }

  @override
  Stream<String> startSync() {
    final sync = StreamController<String>();
    syncs.add(sync);
    return sync.stream;
  }

  @override
  Future<void> fillPreviews() async {}

  @override
  Future<rust.PushPreview> resolveNotification({
    required String roomId,
    required String eventId,
  }) async => const rust.PushPreview.filtered();
}

void main() {
  final android = TargetPlatformVariant.only(TargetPlatform.android);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> go(WidgetTester t, List<AppLifecycleState> states) async {
    states.forEach(t.binding.handleAppLifecycleStateChanged);
    await t.pump();
    await t.pump();
  }

  const List<AppLifecycleState> away = [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ];
  const List<AppLifecycleState> back = [
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ];

  /// The app with its page open on [core]'s account, and Ghost Mode to turn.
  Future<(LiveSession, GhostController)> open(
    WidgetTester t,
    _Core core,
  ) async {
    await t.pumpWidget(const SizedBox());
    final session = LiveSession(core, _me);
    final ghost = GhostController(
      _me,
      await SharedPreferences.getInstance(),
      session: session,
    );
    final StreamSubscription<String> sync = session.startSync().listen((_) {});
    addTearDown(() async {
      ghost.dispose();
      unawaited(sync.cancel());
    });
    await go(t, const [AppLifecycleState.resumed]);
    return (session, ghost);
  }

  testWidgets("the app shows online on screen and offline behind it", (
    t,
  ) async {
    final core = _Core();
    final (_, GhostController ghost) = await open(t, core);
    check(core.said.last).equals("online");
    // A split screen or a dialog in front is still the app in use.
    await go(t, const [AppLifecycleState.inactive]);
    check(core.said.last).equals("online");
    await go(t, away.sublist(1));
    check(core.said.last).equals("offline");
    // The phone lost the sync and starts it again while nobody looks.
    unawaited(core.syncs.last.close());
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    check(core.syncs).length.equals(2);
    check(core.said.last).equals("offline");
    await go(t, back);
    check(core.said.last).equals("online");

    await ghost.toggleGlobal();
    check(core.said.last).equals("offline");
    await go(t, away);
    await go(t, back);
    check(core.said.last).equals("offline");
    await ghost.toggleGlobal();
    check(core.said.last).equals("online");
  }, variant: android);

  testWidgets("Ghost Mode that ends in the background says nothing yet", (
    t,
  ) async {
    final core = _Core();
    final (_, GhostController ghost) = await open(t, core);
    final int end = clock.now().millisecondsSinceEpoch + 60000;
    await ghost.setGlobal(end);
    check(core.said.last).equals("offline");
    await go(t, away);
    core.said.clear();
    await t.pump(const Duration(minutes: 2));
    await ghost.setGlobal(null);
    check(core.said)
      ..isNotEmpty()
      ..every((it) => it.equals("offline"));
    await go(t, back);
    check(core.said.last).equals("online");
  }, variant: android);

  testWidgets("what was said last is what the app is now", (t) async {
    final core = _Core();
    await open(t, core);
    await go(t, away);
    // Coming back is still on its way when the app leaves again.
    final Completer<void> slow = core.held = Completer<void>();
    await go(t, back);
    await go(t, away);
    slow.complete();
    await t.pump();
    await t.pump();
    check(core.said.last).equals("offline");
    await go(t, back);
  }, variant: android);

  testWidgets("a push and the background connection leave it to the app", (
    t,
  ) async {
    await t.pumpWidget(const SizedBox());
    final core = _Core();
    // Each engine has its own session on the one core.
    final delivery = LiveSession(core, _me);
    final reports = <String>[];
    final StreamSubscription<String> sync = deliverySync(
      delivery,
      (state) async => reports.add(state),
    );
    await go(t, away);
    await delivery.resolveNotification(
      roomId: "!a:example.org",
      eventId: r"$a",
    );
    core.syncs.single
      ..add("running")
      ..add("synced")
      ..add("error: no network");
    await t.pump();
    check(reports).deepEquals(["connected", "offline"]);
    // Nothing said: the core is offline until the app speaks.
    check(core.said).isEmpty();

    // The app opens in the same process and takes over.
    await go(t, back);
    await open(t, core);
    check(core.said.last).equals("online");
    core.said.clear();
    await LiveSession(
      core,
      _me,
    ).resolveNotification(roomId: "!a:example.org", eventId: r"$b");
    unawaited(core.syncs.first.close());
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    check(core.syncs).length.equals(3);
    check(core.said).isEmpty();
    unawaited(sync.cancel());
    await t.pump();
  }, variant: android);

  testWidgets("a browser tab in the background is still open", (t) async {
    final core = _Core();
    await open(t, core);
    await go(t, away);
    check(core.said.last).equals("online");
    await go(t, back);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
}
