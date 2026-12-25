import "dart:async";

import "package:checks/checks.dart";
import "package:flutter/widgets.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/session/data/sync_monitor.dart";

void main() {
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
}
