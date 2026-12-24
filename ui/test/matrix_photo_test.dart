import "dart:async";
import "dart:convert";
import "dart:typed_data";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/components/photo.dart";
import "package:loom_ui_shell/src/features/media/application/media.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:material_ui/material_ui.dart";

void main() {
  // A reply's pill face has no source until its original loads, then gets
  // that sender's avatar, often already downloaded for their other rows.
  testWidgets("a face handed an avatar that is already loaded shows it", (
    t,
  ) async {
    final session = MockLoom();
    Widget faces(String? second) => ProviderScope(
      child: MaterialApp(
        home: Column(
          children: [
            MatrixPhoto(
              session: session,
              source: "brick",
              size: 28,
              fallback: const Text("A"),
            ),
            MatrixPhoto(
              session: session,
              source: second,
              size: 28,
              fallback: const Text("B"),
            ),
          ],
        ),
      ),
    );
    await t.pumpWidget(faces(null));
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await t.pumpAndSettle();
    check(find.byType(Image).evaluate()).length.equals(1);

    await t.pumpWidget(faces("brick"));
    check(t.takeException()).isNull();
    check(find.byType(Image).evaluate()).length.equals(2);
  });

  // #405: opening a photo large showed its letter until the large version
  // loaded, though the list's small one was already in hand.
  testWidgets(
    "a large photo wears the cached thumbnail until its own bytes arrive",
    (t) async {
      final session = _Tiered();
      Widget app({required bool large}) => ProviderScope(
        child: MaterialApp(
          home: Column(
            children: [
              MatrixPhoto(
                session: session,
                source: "a",
                size: 28,
                fallback: const Text("S"),
              ),
              if (large)
                MatrixPhoto(
                  session: session,
                  source: "a",
                  size: 200,
                  fallback: const Text("L"),
                ),
            ],
          ),
        ),
      );
      await t.pumpWidget(app(large: false));
      await t.pumpAndSettle();
      check(find.byType(Image).evaluate()).length.equals(1);

      // The very first frame of the large photo is the thumbnail.
      await t.pumpWidget(app(large: true));
      check(find.text("L").evaluate()).isEmpty();
      check(find.byType(Image).evaluate()).length.equals(2);
      await t.pump(const Duration(seconds: 1));
      check(find.text("L").evaluate()).isEmpty();
      check(session.sides.where((side) => side > 96)).length.equals(1);

      // The sharp one then fades in over it; the thumbnail stays beneath.
      session.large.complete(_pixel);
      await t.pump();
      await t.pump();
      check(find.byType(Image).evaluate()).length.equals(3);
      check(find.text("L").evaluate()).isEmpty();
      await t.pumpAndSettle();
      check(find.byType(Image).evaluate()).length.equals(3);
    },
  );

  // The stand-in is only ever bytes already in memory. Asking for the
  // thumbnail as well doubled every large avatar's requests, and one that
  // landed late made a second swap: letter, blurry, sharp.
  testWidgets(
    "a large photo with no thumbnail in memory asks only for itself",
    (t) async {
      final session = _Tiered();
      await t.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: MatrixPhoto(
              session: session,
              source: "a",
              size: 200,
              fallback: const Text("L"),
            ),
          ),
        ),
      );
      await t.pump(const Duration(seconds: 1));
      check(session.sides).length.equals(1);
      check(session.sides.single).isGreaterThan(96);
      check(find.byType(Image).evaluate()).isEmpty();

      session.large.complete(_pixel);
      await t.pumpAndSettle();
      check(session.sides).length.equals(1);
      check(find.byType(Image).evaluate()).length.equals(1);
      check(find.text("L").evaluate()).isEmpty();
    },
  );

  testWidgets("a thumbnail that arrives after a large photo showed is not "
      "swapped in", (t) async {
    final session = _SlowThumbnail();
    Widget app({required bool large}) => ProviderScope(
      child: MaterialApp(
        home: Column(
          children: [
            MatrixPhoto(
              session: session,
              source: "a",
              size: 28,
              fallback: const Text("S"),
            ),
            if (large)
              MatrixPhoto(
                session: session,
                source: "a",
                size: 200,
                fallback: const Text("L"),
              ),
          ],
        ),
      ),
    );
    await t.pumpWidget(app(large: false));
    await t.pumpWidget(app(large: true));
    await t.pump();
    check(find.byType(Image).evaluate()).isEmpty();

    session.small.complete(_pixel);
    await t.pumpAndSettle();
    // The row has its photo; the large one still waits for its own.
    check(find.byType(Image).evaluate()).length.equals(1);
    check(find.text("L").evaluate()).length.equals(1);

    session.large.complete(_pixel);
    await t.pumpAndSettle();
    check(find.byType(Image).evaluate()).length.equals(2);
    check(find.text("L").evaluate()).isEmpty();
  });

  // #287: every avatar stayed in memory for the life of the process. One
  // shown again within 30 s comes from memory; one gone longer is freed.
  testWidgets("a photo off screen for 30 s is freed, sooner is kept", (
    t,
  ) async {
    final session = _Counting();
    Widget app({required bool shown}) => ProviderScope(
      child: MaterialApp(
        home: shown
            ? MatrixPhoto(
                session: session,
                source: "a",
                size: 28,
                fallback: const Text("A"),
              )
            : const SizedBox(),
      ),
    );
    await t.pumpWidget(app(shown: true));
    await t.pumpAndSettle();
    check(find.byType(Image).evaluate()).length.equals(1);

    await t.pumpWidget(app(shown: false));
    await t.pump(const Duration(seconds: 20));
    await t.pumpWidget(app(shown: true));
    check(find.byType(Image).evaluate()).length.equals(1);
    check(session.fetches).equals(1);

    await t.pumpWidget(app(shown: false));
    await t.pump(const Duration(seconds: 31));
    await t.pumpWidget(app(shown: true));
    check(find.byType(Image).evaluate()).isEmpty();
    await t.pumpAndSettle();
    check(session.fetches).equals(2);
    check(find.byType(Image).evaluate()).length.equals(1);
  });

  // Eli 12-09: photos came in about 5 s after the page, all together. Only
  // 8 loaded at once, so a busy screen arrived in waves of 8, one homeserver
  // round trip apart. Everything on one screen starts loading right away.
  testWidgets("a screenful of photos all start loading at once", (t) async {
    final session = _Hanging();
    await t.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Wrap(
            children: [
              for (var i = 0; i < 30; i++)
                MatrixPhoto(
                  session: session,
                  source: "photo$i",
                  size: 28,
                  fallback: Text("$i"),
                ),
            ],
          ),
        ),
      ),
    );
    await t.pump();
    check(session.started).equals(30);
  });

  // #118: on a phone the first ask often fails (just woken, or between
  // networks), and nothing asked again: the picture stayed a letter for as
  // long as its row was on screen.
  testWidgets("a photo that failed to load is asked for again", (t) async {
    final session = _Flaky(failures: 2);
    await t.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: MatrixPhoto(
            session: session,
            source: "a",
            size: 28,
            fallback: const Text("A"),
          ),
        ),
      ),
    );
    await t.pump();
    check(session.asks).equals(1);
    check(find.text("A").evaluate()).length.equals(1);

    await t.pump(const Duration(seconds: 3));
    await t.pump();
    check(session.asks).equals(2);
    check(find.byType(Image).evaluate()).isEmpty();

    await t.pump(const Duration(seconds: 15));
    await t.pumpAndSettle();
    check(session.asks).equals(3);
    check(find.byType(Image).evaluate()).length.equals(1);
    check(find.text("A").evaluate()).isEmpty();

    // Loaded: nothing asks again.
    await t.pump(const Duration(minutes: 5));
    check(session.asks).equals(3);
  });

  testWidgets("a photo that keeps failing stops asking, until the app is "
      "opened again", (t) async {
    final session = _Flaky(failures: 5);
    await t.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: MatrixPhoto(
            session: session,
            source: "a",
            size: 28,
            fallback: const Text("A"),
          ),
        ),
      ),
    );
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(seconds: 30));
    }
    check(session.asks).equals(4);
    check(find.text("A").evaluate()).length.equals(1);

    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
    await t.pump();
    check(session.asks).equals(5);
    await t.pump(const Duration(seconds: 3));
    await t.pumpAndSettle();
    check(session.asks).equals(6);
    check(find.byType(Image).evaluate()).length.equals(1);
  });

  testWidgets("an abandoned download gives its slot to the next photo", (
    t,
  ) async {
    final session = _ControlledDownloads();
    final container = ProviderContainer.test();
    MediaBytesProvider photo(int i) => mediaBytesProvider(session, "photo$i");
    final List<ProviderSubscription<AsyncValue<Uint8List>>> rows = [
      for (var i = 0; i < 49; i++) container.listen(photo(i), (_, _) {}),
    ];
    final ProviderSubscription<AsyncValue<Uint8List>> otherViewer = container
        .listen(photo(1), (_, _) {});
    check(session.loads).length.equals(48);

    rows[1].close(); // Another widget still needs this request.
    rows[0].close();
    await t.pump(Duration.zero);
    check(session.cancellations).deepEquals(["photo0"]);
    check(session.loads.containsKey("photo48")).isFalse();

    // The backend has now stopped. No other download had to finish.
    session.loads["photo0"]!.completeError(StateError("cancelled"));
    await t.pump();
    check(session.loads.containsKey("photo48")).isTrue();

    session.loads["photo1"]!.complete([12, 34]);
    session.loads["photo48"]!.complete([98]);
    await t.pump();
    check(otherViewer.read().requireValue).deepEquals([12, 34]);
    check(rows[48].read().requireValue).deepEquals([98]);

    otherViewer.close();
    await t.pump(const Duration(seconds: 20));
    final ProviderSubscription<AsyncValue<Uint8List>> returned = container
        .listen(photo(1), (_, _) {});
    check(returned.read().requireValue).deepEquals([12, 34]);
    returned.close();
    await t.pump(const Duration(seconds: 31));
    check(session.cancellations).deepEquals(["photo0"]);
    container.dispose();
  });
}

final List<int> _pixel = base64Decode(
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=",
);

/// The 96 px thumbnail is at hand; anything larger waits on [large].
class _Tiered extends MockLoom {
  final large = Completer<List<int>>();
  final sides = <int>[];

  @override
  Future<List<int>> mediaBytes({
    required String source,
    int? width,
    int? height,
    Completer<void>? cancellation,
  }) {
    sides.add(width ?? 0);
    return (width ?? 0) > 96 ? large.future : Future.syncValue(_pixel);
  }
}

/// Both sizes wait until completed.
class _SlowThumbnail extends MockLoom {
  final small = Completer<List<int>>();
  final large = Completer<List<int>>();

  @override
  Future<List<int>> mediaBytes({
    required String source,
    int? width,
    int? height,
    Completer<void>? cancellation,
  }) => (width ?? 0) > 96 ? large.future : small.future;
}

class _ControlledDownloads extends MockLoom {
  final loads = <String, Completer<List<int>>>{};
  final cancellations = <String>[];

  @override
  Future<List<int>> mediaBytes({
    required String source,
    int? width,
    int? height,
    Completer<void>? cancellation,
  }) {
    unawaited(cancellation?.future.then((_) => cancellations.add(source)));
    return (loads[source] = Completer<List<int>>()).future;
  }
}

/// Fails the first [failures] asks, then has the photo.
class _Flaky extends MockLoom {
  new({required this.failures});
  final int failures;
  int asks = 0;

  @override
  Future<List<int>> mediaBytes({
    required String source,
    int? width,
    int? height,
    Completer<void>? cancellation,
  }) async {
    if (asks++ < failures) throw StateError("no connection");
    return _pixel;
  }
}

class _Hanging extends MockLoom {
  int started = 0;
  final never = Completer<List<int>>();
  @override
  Future<List<int>> mediaBytes({
    required String source,
    int? width,
    int? height,
    Completer<void>? cancellation,
  }) {
    started++;
    return never.future;
  }
}

class _Counting extends MockLoom {
  int fetches = 0;
  @override
  Future<List<int>> mediaBytes({
    required String source,
    int? width,
    int? height,
    Completer<void>? cancellation,
  }) async {
    fetches++;
    return base64Decode(
      "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=",
    );
  }
}
