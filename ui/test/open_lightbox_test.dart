import "dart:async";
import "dart:convert";
import "dart:math" as math;

import "package:checks/checks.dart";
import "package:flutter/gestures.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/screens.dart";
import "package:loom_ui_shell/src/components/deferred.dart";
import "package:loom_ui_shell/src/features/media/presentation/lightbox.dart";
import "package:loom_ui_shell/src/features/media/presentation/swipe_away.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";
import "package:video_player_platform_interface/video_player_platform_interface.dart";

import "player_fake.dart";

/// A 1×1 PNG.
final Uint8List _png = base64Decode(
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA"
  "60e6kgAAAABJRU5ErkJggg==",
);

class _Bytes extends MockLoom {
  @override
  Future<List<int>> mediaBytes({
    required String source,
    int? width,
    int? height,
    Completer<void>? cancellation,
  }) async => _png;
}

final Event _photo = Event(
  id: "p",
  roomId: "!fixture:example.test",
  eventId: "p",
  body: "tide.png",
  time: DateTime(2026),
  delivery: Delivery.received,
  media: const MediaInfo(
    source: "open-lightbox-test",
    filename: "tide.png",
    mimetype: "image/png",
    width: 1,
    height: 1,
  ),
  sender: "@fixture:example.test",
  readers: [],
  reactions: {},
  myReactions: {},
  tapbacks: {},
);

/// A button that opens the viewer on [item].
Widget _opener(Event item) => MaterialApp(
  home: Builder(
    builder: (c) => Center(
      child: TextButton(
        onPressed: () => unawaited(
          openLightbox(
            c,
            items: [item],
            at: item,
            sender: (_) => "Fixture",
            avatar: (_) => const SizedBox(),
            arrival: (_) => (through: "Matrix", how: "Sent directly"),
            reacts: (_) => true,
            replies: (_) => true,
            onReply: (_) {},
            onReact: (_) {},
          ),
        ),
        child: const Text("Photo"),
      ),
    ),
  ),
);

/// A player that can't make sense of what it is given.
class _Undecodable extends FakePlayer {
  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => Stream.error(
    PlatformException(code: "VideoError", message: "Source error"),
  );
}

void main() {
  /// Opens the viewer on a video, and gives it time to load.
  Future<void> openVideo(WidgetTester t) async {
    final session = _Bytes();
    await t.pumpWidget(
      ProviderScope(
        overrides: [accountProvider.overrideWithBuild((_, _) => session)],
        child: _opener(
          _photo.copyWith(
            media: const MediaInfo(
              source: "open-lightbox-video",
              filename: "tide.mp4",
              mimetype: "video/mp4",
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text("Photo"));
    for (var i = 0; i < 20; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  /// Opens the viewer on [_photo] from a chat that stays under it.
  Future<void> openPhoto(WidgetTester t, {bool still = false}) async {
    if (still) {
      t.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
    }
    final session = _Bytes();
    await t.pumpWidget(
      ProviderScope(
        overrides: [accountProvider.overrideWithBuild((_, _) => session)],
        child: _opener(_photo),
      ),
    );
    await t.tap(find.text("Photo"));
    await t.pumpAndSettle();
  }

  final Finder viewer = find.byType(Lightbox);

  /// How far down the screen the photo's page is.
  double top(WidgetTester t) => t.getTopLeft(find.byType(PageView)).dy;

  /// How solid the controls are over the photo; the black goes with them.
  List<double> fades(WidgetTester t) => [
    for (final Opacity o in t.widgetList<Opacity>(
      find.descendant(
        of: find.byType(SwipeAway),
        matching: find.byType(Opacity),
      ),
    ))
      o.opacity,
  ];

  /// A finger that has dragged the photo [by] after the slop.
  Future<TestGesture> drag(WidgetTester t, double by) async {
    final TestGesture finger = await t.startGesture(
      t.getCenter(find.byType(PageView)),
    );
    await finger.moveBy(Offset(0, by.sign * 30));
    await finger.moveBy(Offset(0, by));
    await t.pump();
    return finger;
  }

  for (final (String way, double sign) in [("up", -1), ("down", 1)]) {
    testWidgets("a photo follows a swipe $way as the black fades", (t) async {
      await openPhoto(t);
      final TestGesture finger = await drag(t, sign * 60);
      check(top(t)).equals(sign * 60);
      check(fades(t)).deepEquals([.9, .9]);
      // The chat it was opened from shows through.
      check(find.text("Photo")).findsOne();
      await finger.up();
      await t.pumpAndSettle();
    });

    testWidgets("a swipe $way closes the photo", (t) async {
      await openPhoto(t);
      final TestGesture finger = await drag(t, sign * 150);
      await finger.up();
      await t.pumpAndSettle();
      check(viewer).findsNothing();
    });

    testWidgets("a short drag $way springs back", (t) async {
      await openPhoto(t);
      final TestGesture finger = await drag(t, sign * 80);
      await finger.up();
      await t.pumpAndSettle();
      check(top(t)).equals(0);
      check(fades(t)).deepEquals([1, 1]);
    });

    testWidgets("a short flick $way closes the photo", (t) async {
      await openPhoto(t);
      await t.fling(find.byType(PageView), Offset(0, sign * 80), 1500);
      await t.pumpAndSettle();
      check(viewer).findsNothing();
    });
  }

  testWidgets("a flick back keeps the photo", (t) async {
    await openPhoto(t);
    await t.timedDragFrom(
      const Offset(400, 300),
      const Offset(0, -250),
      const Duration(seconds: 1),
    );
    await t.pumpAndSettle();
    check(viewer).findsNothing();
    await openPhoto(t);
    final TestGesture finger = await drag(t, -250);
    for (var i = 1; i <= 5; i++) {
      await finger.moveBy(
        const Offset(0, 20),
        timeStamp: Duration(milliseconds: 500 + i * 10),
      );
    }
    await finger.up(timeStamp: const Duration(milliseconds: 555));
    await t.pumpAndSettle();
    check(top(t)).equals(0);
  });

  // docs/motion.md: from the finger's place, at its speed, to the end.
  testWidgets("a swiped photo leaves without a step, fading to nothing", (
    t,
  ) async {
    await openPhoto(t);
    final TestGesture finger = await drag(t, -200);
    await finger.up();
    double last = top(t);
    var frames = 0;
    while (frames < 200 && t.any(viewer) && top(t) > -600) {
      await t.pump(const Duration(milliseconds: 8));
      if (!t.any(viewer)) break;
      check(last - top(t)).isGreaterOrEqual(-.001);
      check(last - top(t)).isLessThan(30);
      check(fades(t).first).isCloseTo(math.max(0, 1 + top(t) / 600), 1e-6);
      last = top(t);
      frames++;
    }
    check(frames).isGreaterThan(10);
    check(last).isLessThan(-590);
    await t.pumpAndSettle();
    check(viewer).findsNothing();
  });

  testWidgets("a photo on its way back can be caught", (t) async {
    await openPhoto(t);
    final TestGesture first = await drag(t, -100);
    await first.up();
    await t.pump();
    await t.pump(const Duration(milliseconds: 48));
    final double caught = top(t);
    check(caught).isLessThan(-20);
    final TestGesture second = await t.startGesture(const Offset(400, 300));
    await t.pump(const Duration(milliseconds: 100));
    check(top(t)).equals(caught);
    await second.up();
    await t.pumpAndSettle();
    check(top(t)).equals(0);
  });

  testWidgets("a drag the system takes over keeps the photo", (t) async {
    await openPhoto(t);
    final TestGesture finger = await drag(t, -250);
    await finger.cancel();
    await t.pumpAndSettle();
    check(top(t)).equals(0);
  });

  testWidgets("a zoomed photo pans at an upward drag", (t) async {
    await openPhoto(t);
    final Offset middle = t.getCenter(find.byType(PageView));
    await t.tapAt(middle);
    await t.pump(const Duration(milliseconds: 60));
    await t.tapAt(middle);
    await t.pumpAndSettle();
    check(find.text("2.5×")).findsOne();
    await t.drag(find.byType(PageView), const Offset(0, -250));
    await t.pumpAndSettle();
    check(viewer).findsOne();
    check(top(t)).equals(0);
  });

  testWidgets("with reduced motion a swiped photo is gone as it lifts", (
    t,
  ) async {
    await openPhoto(t, still: true);
    final TestGesture finger = await drag(t, -200);
    check(top(t)).equals(-200);
    await finger.up();
    await t.pump();
    await t.pump();
    check(viewer).findsNothing();
    check(t.hasRunningAnimations).isFalse();
    // The photo still waits to see if a second tap follows.
    await t.pump(kDoubleTapTimeout);
  });

  testWidgets("a video swipes away as a photo does", (t) async {
    FakePlayer();
    await openVideo(t);
    await t.drag(find.byType(PageView), const Offset(0, -250));
    await t.pumpAndSettle();
    check(viewer).findsNothing();
  });

  testWidgets("a video's length has hours only when it lasts one", (t) async {
    FakePlayer().length = const Duration(hours: 1, minutes: 2, seconds: 9);
    await openVideo(t);
    check(find.text("0:00")).findsOne();
    check(find.text("1:02:09")).findsOne();
    await t.pumpWidget(const SizedBox());
  });

  testWidgets("a video that can't be played says so", (t) async {
    _Undecodable();
    await openVideo(t);
    check(find.text("Could not play this video.")).findsOne();
    check(find.byType(CircularProgressIndicator)).findsNothing();
    await t.pumpWidget(const SizedBox());
  });

  // #73: the viewer's page opens on the tap, downloaded or not, so tapping
  // again while it downloads lands on that page and cannot stack a second.
  testWidgets("tapping a photo twice opens one viewer", (t) async {
    final session = _Bytes();
    await t.pumpWidget(
      ProviderScope(
        overrides: [accountProvider.overrideWithBuild((_, _) => session)],
        child: _opener(_photo),
      ),
    );
    final Offset at = t.getCenter(find.text("Photo"));
    await t.tapAt(at);
    await t.pump();
    await t.pump(const Duration(milliseconds: 16));
    // The viewer's page is up straight after the tap; it does not wait for
    // a download (deferred_test covers what the page shows meanwhile).
    check(find.byType(Deferred).evaluate().length).equals(1);
    await t.tapAt(at);
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await t.pump(const Duration(milliseconds: 400));
    check(find.byType(Deferred, skipOffstage: false).evaluate().length)
        .equals(1);
    check(find.byType(Lightbox).evaluate().length).equals(1);
  });
}
