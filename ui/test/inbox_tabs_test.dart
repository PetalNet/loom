import "dart:ui" show PointerDeviceKind, Tristate;

import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart";
import "package:loom_ui_shell/src/features/inbox/application/inbox_view.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/view_switcher.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:material_ui/material_ui.dart";

void main() {
  Future<void> open(WidgetTester t, {bool still = false}) async {
    t.view.physicalSize = const Size(420, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(MockLoom())],
        child: still
            ? Builder(
                builder: (c) => MediaQuery(
                  data: MediaQueryData.fromView(View.of(c))
                      .copyWith(disableAnimations: true),
                  child: const LoomApp(),
                ),
              )
            : const LoomApp(),
      ),
    );
    await t.pumpAndSettle();
  }

  final Finder marker = find.byKey(const ValueKey("tab marker"));
  final Finder channels = find.byKey(const ValueKey("channel pins"));
  final Finder field = find.byType(TextField);
  // The page's own fade: the nearest one above its list.
  double shown(WidgetTester t) => t
      .widget<FadeTransition>(
        find
            .ancestor(
              of: find.byType(CustomScrollView),
              matching: find.byType(FadeTransition),
            )
            .first,
      )
      .opacity
      .value;
  // Where the marker rests on each tab, and so where it is now, in tabs.
  final rests = <double>[];
  Future<void> openMeasured(WidgetTester t) async {
    await open(t);
    rests.clear();
    for (final name in ["Search", "Channels", "Chats"]) {
      await t.tap(find.byTooltip(name));
      await t.pumpAndSettle();
      rests.add(t.getRect(marker).left);
    }
    rests.sort();
  }

  double at(WidgetTester t) {
    final double x = t.getRect(marker).left;
    return x < rests[1]
        ? (x - rests[0]) / (rests[1] - rests[0])
        : 1 + (x - rests[1]) / (rests[2] - rests[1]);
  }

  // The tab whose page is on screen.
  int page(WidgetTester t) => field.evaluate().isNotEmpty
      ? 0
      : find.byType(InboxViewSwitcher).evaluate().isNotEmpty
      ? 1
      : 2;
  // The page is the one under the marker, as bright as the marker is near.
  void inStep(WidgetTester t) {
    final double x = at(t).clamp(0, 2);
    check(
      because: "the page under the marker at $x",
      page(t),
    ).equals(x.round());
    check(
      because: "its brightness at $x",
      shown(t),
    ).isCloseTo((1 - 2 * (x - x.round()).abs()).clamp(0, 1), .02);
  }

  const frame = Duration(milliseconds: 8);
  // Moves a finger [step] dp a frame from [from], drawing every frame, and
  // lets go. Returns where the marker was on each frame of the drag. With
  // [unseen], the finger goes on for half a frame before it lets go, and no
  // frame draws that.
  Future<List<double>> flick(
    WidgetTester t,
    String from,
    double step, {
    int frames = 6,
    bool unseen = false,
  }) async {
    final lefts = <double>[];
    final TestGesture finger = await t.startGesture(
      t.getCenter(find.byTooltip(from)),
    );
    for (var i = 1; i <= frames; i++) {
      await finger.moveBy(Offset(step, 0), timeStamp: frame * i);
      await t.pump(frame);
      lefts.add(t.getRect(marker).left);
    }
    Duration end = frame * frames;
    if (unseen) {
      end += frame ~/ 2;
      await finger.moveBy(Offset(step / 2, 0), timeStamp: end);
    }
    await finger.up(timeStamp: end);
    return lefts;
  }

  String selected(WidgetTester t) => [
    for (final name in ["Search", "Chats", "Channels"])
      if (t.getSemantics(find.byTooltip(name)).flagsCollection.isSelected
          case Tristate.isTrue)
        name,
  ].single;

  testWidgets("a swipe along the bar goes to the next tab and back", (t) async {
    await open(t);
    check(selected(t)).equals("Chats");
    await t.drag(find.byTooltip("Chats"), const Offset(80, 0));
    await t.pumpAndSettle();
    check(selected(t)).equals("Channels");
    check(channels).findsOne();
    check(shown(t)).equals(1);

    await t.drag(find.byTooltip("Channels"), const Offset(-150, 0));
    await t.pumpAndSettle();
    check(selected(t)).equals("Search");
    check(field).findsOne();
    // The bar stays, so the way back is the same swipe.
    await t.drag(find.byTooltip("Search"), const Offset(80, 0));
    await t.pumpAndSettle();
    check(selected(t)).equals("Chats");
    check(field).findsNothing();
  });

  testWidgets("a mouse dragged along the bar stays on its tab", (t) async {
    await open(t);
    await t.drag(
      find.byTooltip("Chats"),
      const Offset(80, 0),
      kind: PointerDeviceKind.mouse,
    );
    await t.pumpAndSettle();
    check(selected(t)).equals("Chats");
  });

  testWidgets("a short drag that is let go returns to the tab it left", (
    t,
  ) async {
    await open(t);
    final TestGesture finger = await t.startGesture(
      t.getCenter(find.byTooltip("Chats")),
    );
    await finger.moveBy(const Offset(30, 0));
    await finger.moveBy(const Offset(-8, 0));
    await t.pump();
    // The page fades as far as the finger has gone, and no further: it is
    // gone only halfway to the next tab.
    check(shown(t)).isGreaterThan(0.2);
    check(shown(t)).isLessThan(1);
    check(channels).findsNothing();
    await t.pump(const Duration(seconds: 1));
    await finger.up();
    await t.pumpAndSettle();
    check(selected(t)).equals("Chats");
    check(channels).findsNothing();
    check(shown(t)).equals(1);
  });

  testWidgets("a finger held on the bar shows the tab under the marker", (
    t,
  ) async {
    await open(t);
    final TestGesture finger = await t.startGesture(
      t.getCenter(find.byTooltip("Chats")),
    );
    // Past the touch slop, then one tab's travel: the marker is on Channels.
    await finger.moveBy(const Offset(20, 0));
    await finger.moveBy(const Offset(64, 0));
    await t.pump();
    check(channels).findsOne();
    check(shown(t)).isGreaterThan(0.3);
    // Holding still changes nothing: the page does not wait for the lift.
    await t.pump(const Duration(seconds: 1));
    check(channels).findsOne();
    check(shown(t)).isGreaterThan(0.3);

    // Back across Chats toward Search: Chats shows on the way, and the
    // screen is empty only at the halfway point between two tabs.
    await finger.moveBy(const Offset(-64, 0));
    await t.pump();
    check(channels).findsNothing();
    check(field).findsNothing();
    check(shown(t)).isGreaterThan(0.3);
    await finger.moveBy(const Offset(-64, 0));
    await t.pump();
    check(field).findsOne();
    check(shown(t)).isGreaterThan(0.3);

    await finger.up();
    await t.pumpAndSettle();
    check(selected(t)).equals("Search");
    check(shown(t)).equals(1);
  });

  testWidgets("a finger held between two tabs still shows a page", (t) async {
    await openMeasured(t);
    // 32 dp is halfway, where the page is gone.
    for (final double travel in [-32, 20, 29, 32, 35]) {
      await t.tap(find.byTooltip("Chats"));
      await t.pumpAndSettle();
      final TestGesture finger = await t.startGesture(
        t.getCenter(find.byTooltip("Chats")),
      );
      await finger.moveBy(Offset(20 * travel.sign, 0));
      await finger.moveBy(Offset(travel, 0));
      await t.pump(frame);
      if (travel.abs() == 32) check(shown(t)).isLessThan(.01);
      final int under = page(t);
      final double held = at(t);
      double bright = shown(t);
      Future<void> next() async {
        final int was = page(t);
        await t.pump(frame);
        // No step, and the page changes only while nothing shows.
        check((shown(t) - bright).abs()).isLessThan(.2);
        if (page(t) != was) check(shown(t)).isLessThan(.2);
        bright = shown(t);
      }

      for (var i = 0; i < 50; i++) {
        await next();
      }
      check(because: "held at $travel dp", bright).equals(1);
      check(page(t)).equals(under);
      check(at(t)).equals(held);
      // A finger that trembles there changes nothing.
      for (final double dx in [1, -2, 2, -1]) {
        await finger.moveBy(Offset(dx, 0));
        await next();
        check(page(t)).equals(under);
        check(bright).equals(1);
      }
      // Going on to the next tab, and stopping there, shows that one.
      final double on = 64 * travel.sign - travel;
      for (var i = 0; i < 8; i++) {
        await finger.moveBy(Offset(on / 8, 0));
        await next();
      }
      for (var i = 0; i < 60; i++) {
        await next();
      }
      final to = travel > 0 ? 2 : 0;
      check(page(t)).equals(to);
      check(bright).equals(1);
      await finger.up();
      await t.pumpAndSettle();
      check(at(t)).isCloseTo(to.toDouble(), 1e-6);
      check(page(t)).equals(to);
      check(shown(t)).equals(1);
      // The next change is the finger's or the marker's alone again.
      await t.tap(find.byTooltip("Chats"));
      await t.pump();
      for (var i = 0; i < 12; i++) {
        await t.pump(frame);
        inStep(t);
      }
    }
  });

  testWidgets("let go from a hold, either page lands fully shown", (t) async {
    await openMeasured(t);
    for (final (double step, int to) in [(0.0, 2), (6.0, 2), (-6.0, 1)]) {
      await t.tap(find.byTooltip("Chats"));
      await t.pumpAndSettle();
      final TestGesture finger = await t.startGesture(
        t.getCenter(find.byTooltip("Chats")),
      );
      await finger.moveBy(const Offset(20, 0));
      await finger.moveBy(const Offset(33, 0));
      await t.pump(const Duration(milliseconds: 500));
      await t.pump(const Duration(milliseconds: 500));
      check(shown(t)).equals(1);
      for (var i = 1; i <= 4; i++) {
        await finger.moveBy(
          Offset(step, 0),
          timeStamp: const Duration(seconds: 1) + frame * i,
        );
        await t.pump(frame);
      }
      await finger.up(timeStamp: const Duration(seconds: 1) + frame * 4);
      double bright = shown(t);
      for (var i = 0; i < 80; i++) {
        final int was = page(t);
        await t.pump(frame);
        check((shown(t) - bright).abs()).isLessThan(.35);
        if (page(t) != was) check(shown(t)).isLessThan(.35);
        bright = shown(t);
      }
      await t.pumpAndSettle();
      check(page(t)).equals(to);
      check(at(t)).isCloseTo(to.toDouble(), 1e-6);
      check(shown(t)).equals(1);
    }
  });

  testWidgets("the marker and the page move together, with no jump", (t) async {
    await open(t);
    final Rect start = t.getRect(marker);
    await t.tap(find.byTooltip("Channels"));
    await t.pump();
    final lefts = <double>[];
    final fades = <double>[];
    final swapped = <bool>[];
    for (var i = 0; i < 60; i++) {
      await t.pump(frame);
      lefts.add(t.getRect(marker).left);
      fades.add(shown(t));
      swapped.add(channels.evaluate().isNotEmpty);
    }
    await t.pumpAndSettle();
    // The marker slides one way without stepping.
    check(lefts.first - start.left).isLessThan(12);
    for (var i = 1; i < lefts.length; i++) {
      check(lefts[i]).isGreaterOrEqual(lefts[i - 1]);
      check(lefts[i] - lefts[i - 1]).isLessThan(12);
    }
    // The page fades right out, changes while nothing shows, and fades in.
    final int change = swapped.indexOf(true);
    check(change).isGreaterThan(0);
    check(fades[change]).isLessThan(0.2);
    for (var i = 1; i < change; i++) {
      check(fades[i]).isLessOrEqual(fades[i - 1]);
    }
    for (int i = change + 1; i < fades.length; i++) {
      check(fades[i]).isGreaterOrEqual(fades[i - 1]);
    }
    // They land on the same frame.
    final double landed = t.getRect(marker).left;
    final int markerDone = lefts.indexWhere((x) => (x - landed).abs() < 0.01);
    final int pageDone = fades.indexOf(1);
    check(markerDone).isGreaterThan(change);
    check((markerDone - pageDone).abs()).isLessOrEqual(1);
    check(selected(t)).equals("Channels");
  });

  for (final (speed, unseen) in [
    (500, false),
    (1000, false),
    (500, true),
    (1000, true),
  ]) {
    testWidgets("let go at $speed dp a second${unseen ? " between frames" : ""}"
        ", the marker keeps its speed", (t) async {
      await openMeasured(t);
      final double step = speed * .008;
      final List<double> drag = await flick(
        t,
        "Chats",
        step,
        frames: speed == 500 ? 9 : 6,
        unseen: unseen,
      );
      final double finger = drag.last - drag[drag.length - 2];
      check(finger).isGreaterThan(1);
      double last = drag.last;
      var before = finger;
      for (var i = 0; i < 60; i++) {
        await t.pump(frame);
        final double left = t.getRect(marker).left;
        final double now = left - last;
        // docs/motion.md: within 15% on the first frame, and no frame after
        // it changes speed by more than a quarter of the finger's.
        check(
          because: "frame $i after $before",
          now,
        ).isCloseTo(before, finger * (i == 0 ? .15 : .25));
        before = now;
        last = left;
      }
      await t.pumpAndSettle();
      check(selected(t)).equals("Channels");
      check(shown(t)).equals(1);
    });
  }

  testWidgets("a hard flick off either end gives a little and comes back", (
    t,
  ) async {
    await openMeasured(t);
    for (final (from, step, frames, end) in [
      ("Chats", 40.0, 3, 2),
      ("Channels", 40.0, 3, 2),
      // Let go short of Chats, it goes no further than Chats.
      ("Channels", -40.0, 2, 1),
      ("Chats", -40.0, 3, 0),
      ("Search", -40.0, 3, 0),
    ]) {
      await flick(t, from, step, frames: frames);
      for (var i = 0; i < 80; i++) {
        await t.pump(frame);
        // Inside the bar's own 7 dp edge, and never inside out.
        check(at(t))
          ..isGreaterThan(-.11)
          ..isLessThan(2.11);
        check(t.getRect(marker).width).isGreaterThan(37);
      }
      await t.pumpAndSettle();
      check(at(t)).isCloseTo(end.toDouble(), 1e-6);
      check(page(t)).equals(end);
      check(shown(t)).equals(1);
    }
    check(t.takeException()).isNull();
  });

  testWidgets("a finger past the end comes straight back", (t) async {
    await openMeasured(t);
    final TestGesture finger = await t.startGesture(
      t.getCenter(find.byTooltip("Chats")),
    );
    await finger.moveBy(const Offset(20, 0));
    await finger.moveBy(const Offset(400, 0));
    await t.pump();
    check(at(t))
      ..isGreaterThan(2)
      ..isLessThan(2.11);
    check(shown(t)).equals(1);
    await finger.moveBy(const Offset(-64, 0));
    await t.pump();
    check(at(t)).isLessThan(1.5);
    inStep(t);
    await finger.up();
    await t.pumpAndSettle();
    check(shown(t)).equals(1);
  });

  testWidgets("a finger that catches a running change takes the page with it", (
    t,
  ) async {
    await openMeasured(t);
    // Before and after the page has changed.
    for (final frames in [4, 12]) {
      await t.tap(find.byTooltip("Chats"));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip("Channels"));
      await t.pump();
      for (var i = 0; i < frames; i++) {
        await t.pump(frame);
        inStep(t);
      }
      final double caught = at(t);
      final double bright = shown(t);
      check(caught)
        ..isGreaterThan(1)
        ..isLessThan(1.97);
      final TestGesture finger = await t.startGesture(t.getCenter(marker));
      await finger.moveBy(const Offset(20, 0));
      await t.pump(frame);
      // It stays where it was caught.
      check(at(t)).isCloseTo(caught, .001);
      check(shown(t)).isCloseTo(bright, .01);
      inStep(t);
      for (var i = 0; i < 8; i++) {
        await finger.moveBy(const Offset(-4, 0));
        await t.pump(frame);
        inStep(t);
      }
      await finger.up();
      final int to = at(t).round();
      await t.pumpAndSettle();
      check(page(t)).equals(to);
      check(at(t)).isCloseTo(to.toDouble(), 1e-6);
      check(shown(t)).equals(1);
    }
  });

  testWidgets("caught over Chats on the way to Channels, Chats comes in", (
    t,
  ) async {
    await openMeasured(t);
    for (final (from, to) in [("Search", "Channels"), ("Channels", "Search")]) {
      await t.tap(find.byTooltip(from));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip(to));
      await t.pump();
      while (at(t).round() != 1) {
        await t.pump(frame);
      }
      check(shown(t)).equals(0);
      final double caught = at(t);
      final TestGesture finger = await t.startGesture(
        t.getCenter(find.byTooltip("Chats")),
      );
      await finger.moveBy(const Offset(20, 0));
      await t.pump(frame);
      check(at(t)).isCloseTo(caught, .001);
      double before = shown(t);
      for (var i = 0; i < 40; i++) {
        await t.pump(frame);
        check(shown(t)).isGreaterOrEqual(before);
        before = shown(t);
      }
      // The finger is still held.
      check(page(t)).equals(1);
      check(before).isGreaterThan(.3);
      await finger.up();
      await t.pumpAndSettle();
      check(selected(t)).equals("Chats");
      check(shown(t)).equals(1);
    }
  });

  testWidgets("Search to Channels and back passes over Chats unseen", (
    t,
  ) async {
    await openMeasured(t);
    for (final (from, to, way) in [
      ("Search", "Channels", 1),
      ("Channels", "Search", -1),
    ]) {
      await t.tap(find.byTooltip(from));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip(to));
      await t.pump();
      double x = at(t);
      double bright = shown(t);
      var done = false;
      for (var i = 0; i < 60; i++) {
        await t.pump(frame);
        check((at(t) - x) * way).isGreaterThan(-1e-9);
        check(find.byType(InboxViewSwitcher)).findsNothing();
        check((shown(t) - bright).abs()).isLessThan(.35);
        x = at(t);
        bright = shown(t);
        // One lands with the other.
        if (!done) check(bright == 1).equals(x == (way > 0 ? 2 : 0));
        done = bright == 1;
      }
      check(done).isTrue();
      check(selected(t)).equals(to);
    }
  });

  testWidgets("another tab picked on the way turns the marker round", (
    t,
  ) async {
    await openMeasured(t);
    await t.tap(find.byTooltip("Channels"));
    await t.pump();
    for (var i = 0; i < 12; i++) {
      await t.pump(frame);
    }
    double x = at(t);
    double bright = shown(t);
    await t.tap(find.byTooltip("Chats"));
    for (var i = 0; i < 60; i++) {
      await t.pump(frame);
      check((at(t) - x).abs()).isLessThan(.2);
      check((shown(t) - bright).abs()).isLessThan(.4);
      x = at(t);
      bright = shown(t);
    }
    check(selected(t)).equals("Chats");
    check(bright).equals(1);
  });

  testWidgets("Back while Search is still coming in goes back", (t) async {
    await openMeasured(t);
    await t.tap(find.byTooltip("Search"));
    await t.pump();
    while (field.evaluate().isEmpty) {
      await t.pump(frame);
    }
    await t.pump(frame);
    check(shown(t)).isLessThan(1);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    check(selected(t)).equals("Chats");
    check(field).findsNothing();
    check(shown(t)).equals(1);
  });

  testWidgets("a finger that goes to Channels and back finds the same view", (
    t,
  ) async {
    await openMeasured(t);
    ChatsView view() =>
        t.widget<InboxViewSwitcher>(find.byType(InboxViewSwitcher)).view;
    t
        .widget<InboxViewSwitcher>(find.byType(InboxViewSwitcher))
        .onPick(ChatsView.unread);
    await t.pumpAndSettle();
    check(view()).equals(ChatsView.unread);
    final TestGesture finger = await t.startGesture(t.getCenter(marker));
    await finger.moveBy(const Offset(20, 0));
    await finger.moveBy(const Offset(50, 0));
    await t.pump();
    check(page(t)).equals(2);
    await finger.moveBy(const Offset(-50, 0));
    await t.pump();
    check(view()).equals(ChatsView.unread);
    await finger.up();
    await t.pumpAndSettle();
    check(view()).equals(ChatsView.unread);
  });

  testWidgets("Search opens in place and Back returns to the window", (
    t,
  ) async {
    await open(t);
    await t.tap(find.byTooltip("Channels"));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("Search"));
    await t.pumpAndSettle();
    check(field).findsOne();
    check(find.byTooltip("Channels")).findsOne();
    await t.enterText(field, "zzzz");
    await t.pumpAndSettle();
    check(find.text("No matches")).findsOne();
    await t.tap(find.byTooltip("Back"));
    await t.pumpAndSettle();
    check(selected(t)).equals("Channels");
    // What was typed in Search does not filter the window.
    check(find.text("No matches")).findsNothing();
    check(channels).findsOne();
  });

  testWidgets("a finger that brings Search in opens its keyboard on letting "
      "go", (t) async {
    await open(t);
    bool keyboard() => t.testTextInput.hasAnyClients;
    Future<TestGesture> hold(String from, double dx) async {
      final TestGesture finger = await t.startGesture(
        t.getCenter(find.byTooltip(from)),
      );
      await finger.moveBy(Offset(20 * dx.sign, 0));
      for (var i = 0; i < 8; i++) {
        await finger.moveBy(Offset(dx / 8, 0));
        await t.pump(frame);
      }
      await t.pump(const Duration(milliseconds: 500));
      await t.pump(const Duration(milliseconds: 500));
      return finger;
    }

    // Held over Search, then let go there.
    TestGesture finger = await hold("Chats", -64);
    check(field).findsOne();
    check(keyboard()).isFalse();
    await finger.up();
    await t.pumpAndSettle();
    check(selected(t)).equals("Search");
    check(keyboard()).isTrue();

    // Held over Search, then taken back to Chats.
    await t.tap(find.byTooltip("Chats"));
    await t.pumpAndSettle();
    check(keyboard()).isFalse();
    finger = await hold("Chats", -64);
    check(field).findsOne();
    for (var i = 0; i < 8; i++) {
      await finger.moveBy(const Offset(8, 0));
      await t.pump(frame);
      check(keyboard()).isFalse();
    }
    await finger.up();
    await t.pumpAndSettle();
    check(selected(t)).equals("Chats");
    check(keyboard()).isFalse();

    // Flicked: the page comes in after the finger has gone.
    await flick(t, "Chats", -5);
    await t.pumpAndSettle();
    check(selected(t)).equals("Search");
    check(keyboard()).isTrue();

    // A tap opens it as before.
    await t.tap(find.byTooltip("Channels"));
    await t.pumpAndSettle();
    check(keyboard()).isFalse();
    await t.tap(find.byTooltip("Search"));
    await t.pumpAndSettle();
    check(keyboard()).isTrue();
  });

  testWidgets("with reduced motion a tab changes at once", (t) async {
    await open(t, still: true);
    await t.tap(find.byTooltip("Channels"));
    await t.pump();
    await t.pump();
    check(channels).findsOne();
    check(shown(t)).equals(1);
    check(selected(t)).equals("Channels");
  });

  testWidgets("with reduced motion the finger moves only the marker", (
    t,
  ) async {
    await open(t, still: true);
    final Rect start = t.getRect(marker);
    final TestGesture finger = await t.startGesture(
      t.getCenter(find.byTooltip("Chats")),
    );
    await finger.moveBy(const Offset(20, 0));
    await finger.moveBy(const Offset(50, 0));
    await t.pump();
    check(t.getRect(marker).left).isGreaterThan(start.left + 10);
    check(channels).findsNothing();
    check(shown(t)).equals(1);
    await finger.up();
    await t.pump();
    check(channels).findsOne();
    check(shown(t)).equals(1);
    check(t.hasRunningAnimations).isFalse();
  });
}
