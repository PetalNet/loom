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

  /// As core/src/windows.rs puts the windows together.
  final windows = <int, bool>{};
  bool ghost = false;
  int ghosts = 0;

  /// Runs after a window took its ticket, before it looks Ghost Mode up.
  void Function()? meanwhile;

  @override
  Stream<int> openWindow() {
    final int id = windows.length + 1;
    windows[id] = false;
    late final StreamController<int> window;
    window = StreamController(
      onListen: () => window.add(id),
      onCancel: () => windows.remove(id),
    );
    return window.stream;
  }

  @override
  Future<int> presenceTicket() async {
    final int ticket = ghosts;
    meanwhile?.call();
    meanwhile = null;
    return ticket;
  }

  @override
  Future<bool> sayPresence({
    required bool onScreen,
    required int ticket,
    int? window,
    bool? ghost,
  }) async {
    final Completer<void>? wait = held;
    held = null;
    await wait?.future;
    if (windows.containsKey(window)) windows[window!] = onScreen;
    if (ghost ?? false) {
      this.ghost = true;
      ghosts++;
    }
    final bool taken = ghost != false || ticket == ghosts;
    if (ghost == false && taken) this.ghost = false;
    final bool online = !this.ghost && windows.values.any((on) => on);
    said.add(online ? "online" : "offline");
    return taken;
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
  Future<void> networkChanged() async {}

  @override
  Future<rust.PushPreview> resolveNotification({
    required String roomId,
    required String eventId,
  }) async => const rust.PushPreview.filtered();
}

/// Storage as another window's engine changes it, which this one's copy
/// only shows after a reload.
void _elsewhere(GhostState state) =>
    SharedPreferences.setMockInitialValues({ghostKey(_me): state.encode()});

/// Storage whose calls never return while it is [stuck].
class _Stuck extends Fake implements SharedPreferences {
  bool stuck = false;
  String? saved;

  @override
  bool containsKey(String key) => true;
  @override
  String? getString(String key) => saved ?? const GhostState().encode();
  @override
  Future<void> reload() =>
      stuck ? Completer<void>().future : Future.syncValue(null);
  @override
  Future<bool> setString(String key, String value) {
    if (stuck) return Completer<bool>().future;
    saved = value;
    return Future.syncValue(true);
  }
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

  testWidgets("one window leaving does not hide another", (t) async {
    final core = _Core();
    await open(t, core);
    // Another engine's window, over this one.
    core.windows[9] = true;
    await go(t, away);
    check(core.said.last).equals("online");
    core.windows.remove(9);
    await go(t, back);
    await go(t, away);
    check(core.said.last).equals("offline");
    await go(t, back);
  }, variant: android);

  testWidgets("Ghost Mode turned on in another window holds here", (t) async {
    final core = _Core();
    final (_, GhostController ghost) = await open(t, core);
    await go(t, away);
    _elsewhere(const GhostState(globalUntil: ghostForever));
    core.said.clear();
    await go(t, back);
    check(core.said)
      ..isNotEmpty()
      ..every((it) => it.equals("offline"));
    check(ghost.isGlobalActive).isTrue();

    // Something else changed here leaves it on.
    await ghost.setChat("someone", ghostForever);
    await ghost.setChat("someone", null);
    check(core.said.last).equals("offline");
    check(ghost.isGlobalActive).isTrue();

    // Off again there, and on again here.
    _elsewhere(const GhostState());
    await go(t, away);
    await go(t, back);
    check(core.said.last).equals("online");
    await ghost.toggleGlobal();
    check(core.said.last).equals("offline");
  }, variant: android);

  testWidgets("Ghost Mode turned on while this window looks it up holds", (
    t,
  ) async {
    final core = _Core();
    await open(t, core);
    await go(t, away);
    core.said.clear();
    core.meanwhile = () {
      core
        ..ghost = true
        ..ghosts += 1;
      // It was saved right after this window looked.
      scheduleMicrotask(
        () => _elsewhere(const GhostState(globalUntil: ghostForever)),
      );
    };
    await go(t, back);
    await t.pump();
    check(core.said)
      ..isNotEmpty()
      ..every((it) => it.equals("offline"));
  }, variant: android);

  testWidgets("an end that another window moved is the one that counts", (
    t,
  ) async {
    final core = _Core();
    final (_, GhostController ghost) = await open(t, core);
    await ghost.setGlobal(clock.now().millisecondsSinceEpoch + 60000);
    _elsewhere(const GhostState(globalUntil: ghostForever));
    core.said.clear();
    await t.pump(const Duration(minutes: 2));
    await t.pump();
    check(core.said).every((it) => it.equals("offline"));
    check(ghost.globalUntil).equals(ghostForever);
  }, variant: android);

  testWidgets("a window that can't read Ghost Mode stays offline", (t) async {
    final core = _Core();
    await open(t, core);
    check(core.said.last).equals("online");
    await go(t, away);
    SharedPreferences.setMockInitialValues({ghostKey(_me): "{"});
    core.said.clear();
    await go(t, back);
    check(core.said)
      ..isNotEmpty()
      ..every((it) => it.equals("offline"));
  }, variant: android);

  testWidgets("storage that hangs keeps the window offline, and only then", (
    t,
  ) async {
    await t.pumpWidget(const SizedBox());
    final core = _Core();
    final store = _Stuck();
    final session = LiveSession(core, _me);
    final ghost = GhostController(_me, store, session: session);
    final StreamSubscription<String> sync = session.startSync().listen((_) {});
    addTearDown(() async {
      ghost.dispose();
      unawaited(sync.cancel());
    });
    await go(t, const [AppLifecycleState.resumed]);
    check(core.said.last).equals("online");

    store.stuck = true;
    // Leaving the screen looks nothing up.
    await go(t, away);
    check(core.said.last).equals("offline");
    core.said.clear();
    await go(t, back);
    // Leaving again doesn't wait for long behind the look that is stuck.
    await go(t, away);
    await t.pump(const Duration(seconds: 10));
    await go(t, back);
    await t.pump(const Duration(seconds: 10));
    check(core.said)
      ..isNotEmpty()
      ..every((it) => it.equals("offline"));

    // Ghost Mode still goes on, and says that it could not be saved.
    final Future<void> on = ghost.setGlobal(ghostForever);
    final Future<void> failed = check(on).throws<StateError>();
    core.said.clear();
    await t.pump(const Duration(seconds: 10));
    await failed;
    check(core.said.last).equals("offline");

    // The next change finds storage at work again.
    store.stuck = false;
    await ghost.setGlobal(null);
    check(core.said.last).equals("online");
    check(GhostState.decode(store.saved!).globalUntil).isNull();
  }, variant: android);

  testWidgets("a window looks again when storage took too long", (t) async {
    await t.pumpWidget(const SizedBox());
    final core = _Core();
    final store = _Stuck()..stuck = true;
    final session = LiveSession(core, _me);
    final ghost = GhostController(_me, store, session: session);
    final StreamSubscription<String> sync = session.startSync().listen((_) {});
    addTearDown(() async {
      ghost.dispose();
      unawaited(sync.cancel());
    });
    // The sync goes on, or its watchdog would begin it again and look.
    Future<void> pass(int seconds) async {
      for (var i = 0; i < seconds; i++) {
        for (final StreamController<String> sync in core.syncs) {
          sync.add("synced");
        }
        await t.pump(const Duration(seconds: 1));
      }
    }

    await go(t, const [AppLifecycleState.resumed]);
    await pass(20);
    check(core.said)
      ..isNotEmpty()
      ..every((it) => it.equals("offline"));
    // Nothing changes but that storage works again.
    store.stuck = false;
    await pass(20);
    check(core.said.last).equals("online");
    core.said.clear();
    await pass(120);
    check(core.said).isEmpty();

    // Behind another app it has nothing to look for.
    store.stuck = true;
    await go(t, away);
    await go(t, back);
    await pass(5);
    await go(t, away);
    await pass(5);
    core.said.clear();
    await pass(120);
    check(core.said).isEmpty();

    // And what it finds in the end is what holds.
    store
      ..stuck = false
      ..saved = const GhostState(globalUntil: ghostForever).encode();
    await go(t, back);
    check(core.said.last).equals("offline");
    check(ghost.isGlobalActive).isTrue();
  }, variant: android);

  testWidgets("a browser tab in the background is still open", (t) async {
    final core = _Core();
    await open(t, core);
    await go(t, away);
    check(core.said.last).equals("online");
    await go(t, back);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
}
