import "dart:async";
import "dart:io";

import "package:flutter_test/flutter_test.dart";
import "package:loom_spike/src/rust/api/loom.dart" as rust;
import "package:loom_ui_shell/src/features/push/application/push.dart";
import "package:shared_preferences/shared_preferences.dart";

void main() {
  test("service errors keep fallback live while the UI is hidden", () async {
    var background = true;
    Future<bool> check(Future<bool> Function() ready) =>
        androidNoticeFallback(background: () => background, ready: ready);
    expect(await check(() async => true), isFalse);
    expect(await check(() async => false), isTrue);
    expect(await check(() async => throw StateError("no status")), isTrue);
    expect(
      await check(() async {
        background = false;
        return false;
      }),
      isFalse,
    );
    expect(
      await check(() async => fail("foreground queried service")),
      isFalse,
    );
  });
  const List<Duration> waits = [
    Duration.zero,
    Duration.zero,
    Duration.zero,
    Duration.zero,
  ];
  const event = r"$one";
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    "only a delivered distributor event proves this login and route",
    () async {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setString("push.endpoint", "one");
      await prefs.setString("push.registration", "Accepted by Matrix");
      await commitPush(event, 0, () async {});
      expect(remotePushStamp(prefs), isNull);
      await recordRemotePush(r"$missing", 0);
      expect(await recentRemotePush(), isFalse);
      await recordRemotePush(event, 0);
      expect(await recentRemotePush(), isTrue);
      await prefs.setString("push.endpoint", "other");
      expect(await recentRemotePush(), isFalse);
      await prefs.setString("push.endpoint", "one");
      await prefs.setInt("alerts.generation", 1);
      expect(await recentRemotePush(), isFalse);
    },
  );
  test("concurrent live and distributor delivery post once", () async {
    final Directory dir = await Directory.systemTemp.createTemp("loom-push");
    addTearDown(() => dir.delete(recursive: true));
    var posted = 0;
    Future<void> send() => postPushOnce(event, 0, () async {
      posted++;
      await Future<void>.delayed(const Duration(milliseconds: 15));
    }, cache: dir);
    await Future.wait([send(), send(), send()]);
    expect(posted, 1);
    expect(dir.listSync(), isEmpty);
  });

  test("restoration and delayed sync do not consume a push", () async {
    var attempt = 0;
    var posted = 0;
    final bool done = await retryPush(
      current: () async => true,
      waits: waits,
      resolve: () async {
        attempt++;
        if (attempt == 1) throw StateError("offline");
        if (attempt == 2) return const rust.PushPreview.notFound();
        return rust.PushPreview_Message(
          room: "DM",
          sender: "sender",
          senderId: "user",
          body: "hi",
          isDirect: true,
          ts: BigInt.one,
        );
      },
      handle: (_) => commitPush(event, 0, () async {
        if (attempt == 3) throw StateError("posting failed");
        posted++;
      }),
    );
    expect(done, isTrue);
    expect(attempt, 4);
    expect(posted, 1);
    await commitPush(event, 0, () async {
      posted++;
    });
    expect(posted, 1);
  });

  test("a message waits for its key, then posts without its text", () async {
    rust.PushPreview message(String? body) => rust.PushPreview_Message(
      room: "DM",
      sender: "sender",
      senderId: "user",
      body: body,
      isDirect: true,
      ts: BigInt.one,
    );
    Future<rust.PushPreview> offline() => Future.error(StateError("offline"));
    Future<(int, List<String?>)> run(
      Future<rust.PushPreview> Function(int attempt) resolve,
    ) async {
      var attempt = 0;
      final posted = <String?>[];
      final bool done = await retryPush(
        current: () async => true,
        waits: waits,
        resolve: () => resolve(++attempt),
        handle: (r) async => posted.add((r as rust.PushPreview_Message).body),
      );
      expect(done, isTrue);
      return (attempt, posted);
    }

    final (int, List<String?>) late = await run(
      (n) async => message(n < 3 ? null : "hi"),
    );
    expect(late.$1, 3);
    expect(late.$2, ["hi"]);
    final (int, List<String?>) never = await run((_) async => message(null));
    expect(never.$1, 4);
    expect(never.$2, [null]);
    // Losing the network while waiting must not lose the alert.
    final (int, List<String?>) dropped = await run(
      (n) => n == 1 ? .syncValue(message(null)) : offline(),
    );
    expect(dropped.$1, 4);
    expect(dropped.$2, [null]);
  });

  test("bounded misses and failed delivery allow redelivery", () async {
    var attempt = 0;
    final bool done = await retryPush(
      current: () async => true,
      waits: waits,
      resolve: () async {
        attempt++;
        return const rust.PushPreview.notFound();
      },
      handle: (_) async => fail("missing event posted"),
    );
    expect(done, isFalse);
    expect(attempt, waits.length);
    await expectLater(
      commitPush(event, 0, () async => throw StateError("failure")),
      throwsStateError,
    );
    expect(
      (await SharedPreferences.getInstance()).getStringList("push.seen"),
      isNull,
    );
  });

  test("filtered and redacted events finish without re-fetching", () async {
    for (final preview in const [
      rust.PushPreview.filtered(),
      rust.PushPreview.redacted(),
    ]) {
      var calls = 0;
      expect(
        await retryPush(
          current: () async => true,
          waits: waits,
          resolve: () async {
            calls++;
            return preview;
          },
          handle: (_) async {},
        ),
        isTrue,
      );
      expect(calls, 1);
    }
  });

  test("logout fences both pending fetches and completed posts", () async {
    var current = true;
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    expect(
      await retryPush(
        current: () async => current,
        waits: waits,
        resolve: () async {
          current = false;
          return const rust.PushPreview.filtered();
        },
        handle: (_) async => fail("stale session"),
      ),
      isFalse,
    );
    await commitPush(event, 0, () async {
      await prefs.setInt("alerts.generation", 1);
    });
    expect(prefs.getStringList("push.seen"), isNull);
    await commitPush(event, 0, () async => fail("new account"));
    expect(prefs.getStringList("push.seen"), isNull);
  });

  testWidgets(
    "push resolution timeout stays above Rust's 15s catch-up deadline and retries on timeout",
    (t) async {
      // Aligned with Rust PUSH_DEADLINE (15s) + 5s headroom.
      expect(
        pushResolveTimeout,
        greaterThanOrEqualTo(const Duration(seconds: 20)),
      );

      // A 15s catch-up finishes within the default timeout without timing out
      // prematurely (unlike the old 10s limit).
      var attempt = 0;
      final posted = <String?>[];
      final Future<bool> slowOk = retryPush(
        current: () async => true,
        waits: const [Duration.zero, Duration(seconds: 1)],
        resolve: () async {
          attempt++;
          await Future<void>.delayed(const Duration(seconds: 15));
          return rust.PushPreview_Message(
            room: "DM",
            sender: "sender",
            senderId: "user",
            body: "decrypted after catch-up",
            isDirect: true,
            ts: BigInt.one,
          );
        },
        handle: (r) async => posted.add((r as rust.PushPreview_Message).body),
      );
      await t.pump(const Duration(seconds: 15));
      expect(await slowOk, isTrue);
      expect(attempt, 1);
      expect(posted, ["decrypted after catch-up"]);

      // An attempt that truly hangs past pushResolveTimeout times out cleanly
      // and retries on the next attempt.
      var timedOutAttempts = 0;
      final postedAfterRetry = <String?>[];
      final Future<bool> hungFirst = retryPush(
        current: () async => true,
        waits: const [Duration.zero, Duration(seconds: 1)],
        resolve: () {
          timedOutAttempts++;
          if (timedOutAttempts == 1) {
            return Completer<rust.PushPreview>().future;
          }
          return Future.syncValue(
            rust.PushPreview_Message(
              room: "DM",
              sender: "sender",
              senderId: "user",
              body: "recovered on retry",
              isDirect: true,
              ts: BigInt.one,
            ),
          );
        },
        handle: (r) async =>
            postedAfterRetry.add((r as rust.PushPreview_Message).body),
      );
      await t.pump(pushResolveTimeout);
      await t.pump(const Duration(seconds: 1));
      expect(await hungFirst, isTrue);
      expect(timedOutAttempts, 2);
      expect(postedAfterRetry, ["recovered on retry"]);
    },
  );
}
