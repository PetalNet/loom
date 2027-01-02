import "dart:async";

import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter/widgets.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/session/data/mobile_data.dart";
import "package:loom_ui_shell/src/features/session/data/sync_monitor.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";

void main() {
  testWidgets("mobile fallback sees sync outcomes without error details", (
    t,
  ) async {
    const channel = MethodChannel("dev.petalnet.loom/network");
    final TestDefaultBinaryMessenger messenger =
        t.binding.defaultBinaryMessenger;
    final events = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      check(call.arguments).isNull();
      events.add(call.method);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    const statuses = <String>[
      "running",
      "error: private details",
      reconnecting,
      "synced",
      signedOut,
    ];
    final List<String> observed = await watchMobileData(
      Stream.fromIterable(statuses),
    ).toList();
    check(observed).deepEquals(statuses);
    check(
      events,
    ).deepEquals(["syncStarted", "syncFailed", "syncRecovered", "syncStopped"]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets(
    "a stalled sync requests fallback, recovery and sign-out cancel it",
    (t) async {
      const channel = MethodChannel("dev.petalnet.loom/network");
      final TestDefaultBinaryMessenger messenger =
          t.binding.defaultBinaryMessenger;
      final events = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        events.add(call.method);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final statuses = StreamController<String>();
      final StreamSubscription<String> sub = watchMobileData(statuses.stream)
          .listen((_) {});
      statuses.add("running");
      await t.pump();
      await t.pump(const Duration(seconds: 45));
      check(events).deepEquals(["syncStarted"]);
      statuses.add("synced");
      await t.pump();
      await t.pump(const Duration(seconds: 59));
      check(events).deepEquals(["syncStarted", "syncRecovered"]);
      await t.pump(const Duration(seconds: 1));
      check(events.last).equals("syncFailed");
      statuses.add(signedOut);
      await t.pump();
      await t.pump(const Duration(minutes: 2));
      check(events.last).equals("syncStopped");
      unawaited(sub.cancel());
      unawaited(statuses.close());
      await t.pump();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    "native network errors stay with their owner; lost listeners use bounded backoff",
    (t) async {
      await t.pumpWidget(const SizedBox());
      final sources = <StreamController<String>>[];
      Stream<String> subscribe() {
        final source = StreamController<String>();
        sources.add(source);
        return source.stream;
      }

      final statuses = <String>[];
      final StreamSubscription<String> sub = monitorSync(
        subscribe: subscribe,
        refresh: () async {},
      ).listen(statuses.add);
      sources.single.add("error: offline");
      await t.pump();
      await t.pump(const Duration(seconds: 45));
      check(sources).length.equals(1);
      for (final wait in [1, 2, 4, 8, 16, 30, 30]) {
        final int count = sources.length;
        unawaited(sources.last.close());
        await t.pump();
        await t.pump(Duration(seconds: wait - 1));
        check(sources).length.equals(count);
        await t.pump(const Duration(seconds: 1));
        check(sources).length.equals(count + 1);
      }
      sources.last.add("synced");
      await t.pump();
      check(statuses.last).equals("synced");
      sources.last.addError(StateError("private error details"));
      await t.pump();
      check(statuses.last).equals("error: lost the sync status");
      await t.pump(const Duration(seconds: 1));
      check(sources).length.equals(9);
      unawaited(sub.cancel());
      await t.pump();
      check(sources.last.hasListener).isFalse();
      await t.pump(const Duration(seconds: 2));
      check(sources).length.equals(9);
    },
  );
  testWidgets(
    "resume refreshes once, never starts a parallel subscription, and stale listeners reattach",
    (t) async {
      await t.pumpWidget(const SizedBox());
      final sources = <StreamController<String>>[];
      final gate = Completer<void>();
      var refreshes = 0;
      final StreamSubscription<String> sub = monitorSync(
        subscribe: () {
          final source = StreamController<String>();
          sources.add(source);
          return source.stream;
        },
        refresh: () async {
          refreshes++;
          await gate.future;
        },
      ).listen((_) {});
      for (var i = 0; i < 2; i++) {
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await t.pump();
      }
      check(refreshes).equals(1);
      gate.complete();
      check(sources).length.equals(1);
      await t.pump(const Duration(seconds: 15));
      sources.single.add("synced");
      await t.pump();
      await t.pump(const Duration(seconds: 125));
      check(sources.single.hasListener).isTrue();
      await t.pump(const Duration(seconds: 5));
      check(sources.single.hasListener).isFalse();
      await t.pump(const Duration(seconds: 1));
      check(sources).length.equals(2);
      unawaited(sub.cancel());
      await t.pump();
    },
  );

  testWidgets(
    "resume kicks sync only after staying in background past the threshold",
    (t) async {
      await t.pumpWidget(const SizedBox());
      final sources = <StreamController<String>>[];
      var kicks = 0;
      var refreshes = 0;
      final StreamSubscription<String> sub = monitorSync(
        subscribe: () {
          final source = StreamController<String>();
          sources.add(source);
          return source.stream;
        },
        refresh: () async {
          refreshes++;
        },
        kickSync: () async {
          kicks++;
        },
      ).listen((_) {});
      addTearDown(() => unawaited(sub.cancel()));
      sources.single.add("synced");
      await t.pump();

      void goBackground() {
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      }

      void goForeground() {
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      }

      // Brief trip to the background (< 15s): refresh previews, do not kick.
      goBackground();
      await t.pump(const Duration(seconds: 10));
      goForeground();
      await t.pump();
      check(refreshes).equals(1);
      check(kicks).equals(0);

      // Longer stay in background (> 15s): kick sync to clear any dead socket.
      goBackground();
      await t.pump(const Duration(seconds: 20));
      goForeground();
      await t.pump();
      check(refreshes).equals(2);
      check(kicks).equals(1);

      // Once sync permanently ended, resume no longer kicks it.
      sources.single.add(staleKeys);
      await t.pump();
      goBackground();
      await t.pump(const Duration(seconds: 20));
      goForeground();
      await t.pump();
      check(kicks).equals(1);
      unawaited(sub.cancel());
      await t.pump();
    },
  );

  testWidgets(
    "network transitions kick sync and reconnect dropped streams immediately",
    (t) async {
      await t.pumpWidget(const SizedBox());
      final sources = <StreamController<String>>[];
      void Function({required bool kick})? notifyNetwork;
      var kicks = 0;
      var disposedWatch = false;
      final StreamSubscription<String> sub = monitorSync(
        subscribe: () {
          final source = StreamController<String>();
          sources.add(source);
          return source.stream;
        },
        refresh: () async {},
        kickSync: () async {
          kicks++;
        },
        watchNetwork: (onChange) {
          notifyNetwork = onChange;
          return () => disposedWatch = true;
        },
      ).listen((_) {});
      addTearDown(() => unawaited(sub.cancel()));
      sources.single.add("synced");
      await t.pump();

      // Active network change kicks Rust without replacing a healthy stream.
      notifyNetwork!(kick: true);
      await t.pump();
      check(kicks).equals(1);
      check(sources).length.equals(1);

      // Secondary engine notification reconnects a dropped stream without a
      // second Rust kick.
      unawaited(sources.single.close());
      await t.pump();
      check(sources).length.equals(1);
      notifyNetwork!(kick: false);
      await t.pump();
      check(kicks).equals(1);
      check(sources).length.equals(2);

      // Network event after sync permanently ended does not kick.
      sources.last.add(signedOut);
      await t.pump();
      notifyNetwork!(kick: true);
      await t.pump();
      check(kicks).equals(1);

      unawaited(sub.cancel());
      await t.pump();
      check(disposedWatch).isTrue();
    },
  );

  testWidgets(
    "Android network channel routes changed events to monitorSync",
    (t) async {
      await t.pumpWidget(const SizedBox());
      final sources = <StreamController<String>>[];
      var kicks = 0;
      final StreamSubscription<String> sub = monitorSync(
        subscribe: () {
          final source = StreamController<String>();
          sources.add(source);
          return source.stream;
        },
        refresh: () async {},
        kickSync: () async {
          kicks++;
        },
      ).listen((_) {});
      addTearDown(() => unawaited(sub.cancel()));
      sources.single.add("synced");
      await t.pump();

      const channel = MethodChannel("dev.petalnet.loom/network");
      await t.binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(const MethodCall("changed", true)),
        (_) {},
      );
      await t.pump();
      check(kicks).equals(1);

      await t.binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(const MethodCall("changed", false)),
        (_) {},
      );
      await t.pump();
      check(kicks).equals(1);
      unawaited(sub.cancel());
      await t.pump();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
