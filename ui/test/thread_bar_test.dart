// The Loom thread at the top of the inbox, in 8 ms frames (docs/motion.md).
import "dart:math" as math;
import "dart:typed_data";
import "dart:ui" as ui;

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart" show FontLoader, rootBundle;
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart";
import "package:loom_ui_shell/src/features/inbox/application/inbox_view.dart";
import "package:loom_ui_shell/src/features/inbox/application/thread_word.dart";
import "package:loom_ui_shell/src/features/inbox/domain/thread_lines.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/inbox_page.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/thread_track.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/view_switcher.dart";
import "package:loom_ui_shell/src/features/networks/down_networks.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/network.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/presentation/settings_page.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:material_ui/material_ui.dart";
import "package:riverpod_annotation/experimental/scope.dart";
import "package:shared_preferences/shared_preferences.dart";

typedef _Seen = ({double at, double run, double depth, double hint});

const _frame = Duration(milliseconds: 8);
const _inset = 36.0;

@Dependencies([inboxView, InboxFilters])
void main() {
  late MockLoom loom;

  Future<void> open(
    WidgetTester t, {
    OpenBubblesNetwork? apple,
    bool still = false,
    double width = 412,
    bool tied = true,
    Map<String, Object> saved = const {},
  }) async {
    t.view
      ..physicalSize = Size(width, 892)
      ..devicePixelRatio = 1
      ..padding = const FakeViewPadding(top: _inset, bottom: 16);
    addTearDown(t.view.reset);
    if (still) {
      t.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
    }
    SharedPreferences.setMockInitialValues(saved);
    final SharedPreferences settings = await SharedPreferences.getInstance();
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          deviceSettingsProvider.overrideWithValue(settings),
          ...previewOverrides(loom, localApple: apple != null),
          if (apple != null) ...[openBubblesProvider.overrideWithValue(apple)],
        ],
        child: const LoomApp(),
      ),
    );
    if (tied) await t.pumpAndSettle();
  }

  // The real face: a test's own is far wider, and leaves the word no room.
  setUpAll(
    () => (FontLoader(
      "Schibsted Grotesk",
    )..addFont(rootBundle.load("assets/SchibstedGrotesk-Regular.ttf"))).load(),
  );
  setUp(() => loom = MockLoom());

  @Dependencies([inboxView, InboxFilters])
  ThreadPainter thread(WidgetTester t) => t
      .widgetList<CustomPaint>(find.byType(CustomPaint))
      .map((p) => p.painter)
      .whereType<ThreadPainter>()
      .single;

  ThreadWord word(WidgetTester t) {
    final ProviderContainer container = ProviderScope.containerOf(
      t.element(find.byType(Inbox)),
    );
    return container.read(
      threadWordProvider(container.read(currentSessionProvider)).notifier,
    );
  }

  /// Every strand on screen is one unbroken line.
  @Dependencies([inboxView, InboxFilters])
  void whole(WidgetTester t, String why) {
    final List<List<Offset>> drawn = thread(t).drawn;
    expect(drawn, isNotEmpty, reason: "$why: the thread is gone");
    for (final line in drawn) {
      for (var i = 1; i < line.length; i++) {
        if (line[i].dx < -5 || line[i].dx > 440) continue;
        expect(
          (line[i] - line[i - 1]).distance,
          lessThan(2.4),
          reason: "$why: a break at ${line[i]}",
        );
      }
    }
  }

  @Dependencies([inboxView, InboxFilters])
  Future<List<_Seen>> watch(WidgetTester t, String why, {int n = 170}) async {
    final all = <_Seen>[thread(t).seen];
    for (var i = 0; i < n; i++) {
      await t.pump(i == 0 ? Duration.zero : _frame);
      whole(t, "$why, frame $i");
      all.add(thread(t).seen);
    }
    return all;
  }

  /// No value jumps, turns back, or lands after the others.
  void smooth(List<_Seen> all, String why, {double step = .12}) {
    final bool up = all.last.at >= all.first.at;
    var atLast = 0;
    var runLast = 0;
    for (var i = 1; i < all.length; i++) {
      final _Seen a = all[i - 1];
      final _Seen b = all[i];
      final reason = "$why, frame $i: $a to $b";
      expect((b.at - a.at).abs(), lessThan(step), reason: reason);
      expect((b.run - a.run).abs(), lessThan(step * 1.7), reason: reason);
      expect(
        up ? b.at - a.at : a.at - b.at,
        greaterThan(-1e-6),
        reason: reason,
      );
      expect(b.depth - a.depth, lessThan(.01), reason: reason);
      expect((b.depth - a.depth).abs(), lessThan(5), reason: reason);
      if (a.at != b.at) atLast = i;
      if (a.run != b.run) runLast = i;
    }
    if (all.first.run != all.last.run) {
      expect(runLast, atLast, reason: "$why: parts land apart");
    }
  }

  /// A pull of [by] dp over [ms], still held.
  @Dependencies([inboxView, InboxFilters])
  Future<TestGesture> pull(WidgetTester t, double by, {int ms = 400}) async {
    final TestGesture g = await t.startGesture(const Offset(200, 420));
    final int n = ms ~/ 8;
    for (var i = 1; i <= n; i++) {
      await g.moveBy(Offset(0, by / n), timeStamp: _frame * i);
      await t.pump(_frame);
      whole(t, "pull $i");
    }
    return g;
  }

  /// The pixels of [box].
  Future<Uint8List> pixels(WidgetTester t, Rect box) async {
    final layer =
        t.binding.rootElement!.renderObject!.debugLayer! as OffsetLayer;
    late Uint8List out;
    await t.runAsync(() async {
      final ui.Image image = await layer.toImage(box);
      out = (await image.toByteData())!.buffer.asUint8List();
      image.dispose();
    });
    return out;
  }

  /// The furthest any point of the thread is from where it was.
  double moved(List<Offset> a, List<Offset> b) =>
      [for (final (i, p) in a.indexed) (p - b[i]).distance].reduce(math.max);

  testWidgets("a pull opens Search and another closes it, with the view's "
      "name still under the finger", (t) async {
    await open(t);
    final List<Offset> rest = [...thread(t).drawn.single];
    const name = Rect.fromLTWH(0, 0, 94, 100);
    final Uint8List before = await pixels(t, name);
    final TestGesture g = await pull(t, 160);
    final Uint8List after = await pixels(t, name);
    // A shade in 255 is how the colours round, and nothing that moved.
    expect(
      [for (final (i, v) in before.indexed) (after[i] - v).abs()]
          .reduce(math.max),
      lessThan(4),
    );
    await g.up(timeStamp: const Duration(milliseconds: 700));
    smooth(await watch(t, "open"), "open");
    expect((thread(t).seen.at, thread(t).seen.run), (1.0, 1.0));
    expect(find.byTooltip("Back"), findsOneWidget);
    final TestGesture h = await pull(t, 160);
    await h.up(timeStamp: const Duration(milliseconds: 700));
    smooth(await watch(t, "close"), "close");
    await t.pumpAndSettle();
    expect((thread(t).seen.at, thread(t).seen.run), (0.0, 0.0));
    expect(moved(rest, thread(t).drawn.single), 0);
  });

  testWidgets("a short pull springs back, a flick opens, and the arrow and "
      "the bottom bar go the same way", (t) async {
    await open(t);
    final TestGesture g = await pull(t, 70);
    await t.pump(const Duration(milliseconds: 200));
    await g.up(timeStamp: const Duration(milliseconds: 900));
    smooth(await watch(t, "spring back"), "spring back");
    final TestGesture f = await pull(t, 110, ms: 56);
    await f.up(timeStamp: const Duration(milliseconds: 60));
    smooth(await watch(t, "flick"), "flick", step: .2);
    expect(thread(t).seen.at, 1);
    await t.tap(find.byTooltip("Back"));
    smooth(await watch(t, "arrow"), "arrow");
    expect(thread(t).seen.at, 0);
    for (final (String tab, double at) in [
      ("Search", 1),
      ("Channels", 0),
      ("Search", 1),
      ("Chats", 0),
    ]) {
      await t.tap(find.byTooltip(tab));
      smooth(await watch(t, "to $tab"), "to $tab");
      expect(thread(t).seen.at, at, reason: tab);
    }
  });

  testWidgets("a finger on the bottom bar takes the view's name along with "
      "the page, and leaves the thread alone", (t) async {
    await open(t);
    final List<Offset> rest = [...thread(t).drawn.single];
    final TestGesture g = await t.startGesture(
      t.getCenter(find.byTooltip("Chats")),
    );
    double shown() => t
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
    double side() => t
        .widget<Transform>(
          find
              .ancestor(
                of: find.byType(CustomScrollView),
                matching: find.byType(Transform),
              )
              .last,
        )
        .transform
        .getTranslation()
        .x;
    final sides = <double>{};
    for (var i = 1; i <= 24; i++) {
      await g.moveBy(const Offset(3, 0), timeStamp: _frame * i);
      await t.pump(_frame);
      final ({double shift, double shown}) name = thread(t).name;
      expect(name.shown, closeTo(shown(), 1e-9), reason: "frame $i");
      sides.add(name.shift);
      expect(thread(t).seen.at, 0);
      expect(moved(rest, thread(t).drawn.single), 0);
    }
    // Out to one side, and in from the other.
    expect(sides.reduce(math.min), lessThan(-10));
    expect(sides.reduce(math.max), greaterThan(10));
    expect(side().abs(), lessThan(30));
    await g.up(timeStamp: _frame * 25);
    await t.pumpAndSettle();
    expect(thread(t).name, (shown: 1.0, shift: 0.0));
  });

  testWidgets("a new word follows the old one without touching it", (t) async {
    await open(t);
    for (final String text in [logo, "knit happens", bow, "tied up rn", home]) {
      word(t).say(Line(text));
      await t.pump();
      var both = 0;
      Offset? tip;
      for (var i = 0; i < 400 && (i < 4 || thread(t).moving); i++) {
        await t.pump(_frame);
        whole(t, "$text, frame $i");
        final List<List<Offset>> d = thread(t).drawn;
        if (d.length < 2) {
          if (tip case final Offset before) {
            expect(
              (d.single.last - before).distance,
              lessThan(3.6),
              reason: "$text, frame $i: it jumps into place",
            );
          }
          tip = null;
          continue;
        }
        both++;
        tip = d[1].last;
        bool above(Offset p) => p.dy < _inset + 56 && p.dx < 330;
        final List<double> left = [
          for (final p in d[0])
            if (above(p)) p.dx,
        ];
        final List<double> right = [
          for (final p in d[1])
            if (above(p) && p.dx > 95) p.dx,
        ];
        if (left.isEmpty || right.isEmpty) continue;
        expect(
          left.reduce(math.min) - right.reduce(math.max),
          greaterThan(2),
          reason: "$text, frame $i: they touch",
        );
      }
      expect(both, greaterThan(50));
      await t.pumpAndSettle();
    }
  });

  testWidgets("a pull waits for a word that is changing", (t) async {
    await open(t);
    word(t).say(const Line("one long string"));
    await t.pump();
    for (var i = 0; i < 20; i++) {
      await t.pump(_frame);
    }
    final TestGesture f = await pull(t, 110, ms: 56);
    await f.up(timeStamp: const Duration(milliseconds: 60));
    for (var i = 0; i < 260; i++) {
      await t.pump(_frame);
      whole(t, "caught, frame $i");
    }
    expect(thread(t).seen.at, 1);
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("Back"));
    await t.pumpAndSettle();
    expect(thread(t).seen.at, 0);
  });

  /// Follows what the thread does by itself until it is at rest: it moves by
  /// at least [least], never far in a frame, and ends where it began.
  @Dependencies([inboxView, InboxFilters])
  Future<void> plays(WidgetTester t, String why, double least) async {
    List<Offset> last = [...thread(t).drawn.single];
    final rest = last;
    var most = 0.0;
    for (var i = 0; i < 500 && (i < 3 || thread(t).moving); i++) {
      await t.pump(_frame);
      if (thread(t).drawn.length > 1) break;
      whole(t, "$why, frame $i");
      final List<Offset> now = [...thread(t).drawn.single];
      expect(moved(last, now), lessThan(3.6), reason: "$why, frame $i jumps");
      most = math.max(most, moved(rest, now));
      last = now;
    }
    expect(most, greaterThan(least), reason: why);
    expect(moved(rest, last), lessThan(.01), reason: "$why does not settle");
  }

  testWidgets("what the words do is smooth, and over once", (t) async {
    await open(t);
    for (final (String text, Act act, double least) in [
      ("go to sleep", Act.nod, 5),
      ("string theory", Act.hum, 1.5),
    ]) {
      word(t).say(Line(text, act: act));
      await t.pump();
      for (var i = 0; i < 400 && (i < 4 || thread(t).feeding); i++) {
        await t.pump(_frame);
      }
      expect(thread(t).saying!.text, text);
      await plays(t, text, least);
    }
    await t.pumpAndSettle();
    expect(t.hasRunningAnimations, isFalse);
  });

  testWidgets("a tap plucks it, and more taps while it rings do not jump", (
    t,
  ) async {
    await open(t);
    await t.tapAt(const Offset(230, _inset + 50));
    await plays(t, "a tap", 3);
    await t.tapAt(const Offset(230, _inset + 50));
    List<Offset> last = [...thread(t).drawn.single];
    for (var i = 0; i < 60; i++) {
      if (i == 20) await t.tapAt(const Offset(160, _inset + 50));
      await t.pump(_frame);
      final List<Offset> now = [...thread(t).drawn.single];
      expect(moved(last, now), lessThan(4), reason: "frame $i");
      last = now;
    }
    // Everything left of it, which underlines the view's name, is pinned.
    await t.pumpAndSettle();
  });

  testWidgets("the typing dots say hi", (t) async {
    await open(t);
    word(t).say(threadLines.singleWhere((l) => l.text == dots));
    await t.pumpAndSettle();
    expect(thread(t).saying!.text, "hi");
    expect(thread(t).drawn, hasLength(1));
  });

  testWidgets(
    "failed iMessage registration ties the bridge knot until recovery",
    (t) async {
      final apple = OpenBubblesNetwork()
        ..state = {"stage": "registered", "errorCode": "registration_failed"};
      addTearDown(apple.dispose);
      await open(t, apple: apple);
      await t.pump(DownNetworks.every);
      await t.pumpAndSettle();
      expect(find.bySemanticsLabel("iMessage not connected"), findsOneWidget);
      apple.state = {"stage": "registered", "connected": true};
      await t.pump(DownNetworks.soon);
      await t.pumpAndSettle();
      expect(find.bySemanticsLabel("iMessage not connected"), findsNothing);
    },
  );

  testWidgets("a network that is down ties a knot until it is back", (t) async {
    loom.downBridges = const [
      BridgeDown(
        network: "whatsapp",
        bot: "@sh-whatsappbot:beeper.local",
        signedOut: true,
        code: "wa-logged-out",
        message: "Signed out from the phone",
        since: 1700000000000,
      ),
    ];
    await open(t);
    await t.pump(DownNetworks.every);
    await t.pumpAndSettle();
    expect(thread(t).saying!.knots, [Network.whatsapp].lock);
    final double middle =
        (thread(t).track!.wordLeft + thread(t).track!.wordRight) / 2;
    expect(middle, closeTo(206, 1));
    // It is jammed, and every crossing goes over and under in turn.
    final ThreadRope rope = thread(t).track!.rope!;
    final List<(int, int)> crossings = rope.crossings(1);
    expect(crossings, hasLength(10));
    expect(find.bySemanticsLabel("WhatsApp not connected"), findsOneWidget);
    await t.tapAt(Offset(middle, _inset + 45));
    await t.pumpAndSettle();
    // What is wrong, in plain words and in the bridge's own.
    expect(find.byType(BridgeDownPage), findsOneWidget);
    expect(find.text("WhatsApp is signed out"), findsOneWidget);
    expect(find.text("Signed out from the phone"), findsOneWidget);
    expect(find.textContaining("wa-logged-out"), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    // Back: it comes loose soon, and says so once.
    loom.downBridges = const [];
    await t.pump(DownNetworks.soon);
    for (var i = 0; i < 500; i++) {
      await t.pump(_frame);
      whole(t, "loose, frame $i");
    }
    await t.pumpAndSettle();
    expect(thread(t).saying!.text, mended);
    expect(thread(t).saying!.knots, isEmpty);
  });

  testWidgets("one that only lost its connection gets time to find it", (
    t,
  ) async {
    loom.downBridges = const [
      BridgeDown(
        network: "signal",
        bot: "@sh-signalbot:beeper.local",
        signedOut: false,
      ),
    ];
    await open(t);
    await t.pump(DownNetworks.every);
    await t.pumpAndSettle();
    expect(thread(t).saying!.knots, isEmpty);
    for (var i = 0; i < 7; i++) {
      await t.pump(DownNetworks.every);
    }
    await t.pumpAndSettle();
    expect(thread(t).saying!.knots, [Network.signal].lock);
  });

  testWidgets("it greets once, and then by name", (t) async {
    await open(t);
    expect(thread(t).saying!.text, welcome);
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final String kept = prefs.getString("thread_line")!;
    await t.pumpWidget(const SizedBox());
    await open(t, saved: {"thread_line": kept});
    // The offline preview has no name to go by.
    expect(thread(t).saying!.text, "hey");
  });

  testWidgets("with reduced motion all of it is there on the next frame", (
    t,
  ) async {
    await open(t, still: true);
    for (final (String tip, double at) in [("Search", 1), ("Back", 0)]) {
      await t.tap(find.byTooltip(tip));
      await t.pump();
      await t.pump();
      expect((thread(t).seen.at, thread(t).seen.run), (at, at));
    }
    word(t).say(threadLines.singleWhere((l) => l.text == dots));
    await t.pump();
    await t.pump();
    expect(thread(t).drawn, hasLength(1));
    expect(
      thread(t).track!.wordRight - thread(t).track!.wordLeft,
      lessThan(45),
      reason: "it goes straight to hi",
    );
    await t.tapAt(const Offset(230, _inset + 50));
    await t.pump();
    expect(thread(t).moving, isFalse);
    word(t).torn([Network.telegram].lock);
    await t.pump();
    await t.pump();
    expect(thread(t).moving, isFalse);
  });

  for (final width in [384.0, 412.0]) {
    testWidgets(
      "switching to Low priority never overlaps the knot at ${width.toInt()} dp",
      (t) async {
        loom.downBridges = const [
          BridgeDown(
            network: "whatsapp",
            bot: "@sh-whatsappbot:beeper.local",
            signedOut: true,
            code: "wa-logged-out",
            message: "Signed out from the phone",
            since: 1700000000000,
          ),
          BridgeDown(
            network: "signal",
            bot: "@sh-signalbot:beeper.local",
            signedOut: true,
            code: "sig-logged-out",
            message: "Signed out from the phone",
            since: 1700000000000,
          ),
        ];
        await open(t, width: width);
        await t.pump(DownNetworks.every);
        await t.pumpAndSettle();
        expect(thread(t).saying!.knots, hasLength(2));

        await t.tap(find.byType(InboxViewSwitcher));
        await t.pumpAndSettle();
        await t.tap(find.text("Low priority"));

        // Track every 8 ms frame across the view swap and settle: once "Low
        // priority" is visible, the knot must already sit clear of its right
        // edge (never waiting for a slow feed/untangle reflow).
        var sawLow = false;
        for (var i = 0; i < 120; i++) {
          await t.pump(_frame);
          final InboxViewSwitcher switcher = t.widget<InboxViewSwitcher>(
            find.byType(InboxViewSwitcher),
          );
          if (switcher.view != ChatsView.low) continue;
          sawLow = true;
          if (thread(t).name.shown == 0) continue;
          final double lowRight = t
              .getBottomRight(find.byType(InboxViewSwitcher))
              .dx;
          for (final List<Offset> strand in thread(t).drawn) {
            for (final p in strand) {
              if (p.dx > ThreadTrack.pinned && p.dy < 56) {
                expect(
                  p.dx,
                  greaterThan(lowRight),
                  reason:
                      "frame $i at ${width.toInt()} dp: knot point $p overlaps Low priority (right=$lowRight)",
                );
              }
            }
          }
        }
        expect(sawLow, isTrue);
        await t.pumpAndSettle();
        final double lowRight = t
            .getBottomRight(find.byType(InboxViewSwitcher))
            .dx;
        expect(thread(t).track!.wordLeft, greaterThan(lowRight));
      },
    );

    testWidgets(
      "switching to Low priority never overlaps a thread word at ${width.toInt()} dp",
      (t) async {
        await open(t, width: width);
        word(t).say(const Line("one long string"));
        await t.pumpAndSettle();

        await t.tap(find.byType(InboxViewSwitcher));
        await t.pumpAndSettle();
        await t.tap(find.text("Low priority"));

        for (var i = 0; i < 120; i++) {
          await t.pump(_frame);
          final InboxViewSwitcher switcher = t.widget<InboxViewSwitcher>(
            find.byType(InboxViewSwitcher),
          );
          if (switcher.view != ChatsView.low || thread(t).name.shown == 0) {
            continue;
          }
          final double lowRight = t
              .getBottomRight(find.byType(InboxViewSwitcher))
              .dx;
          for (final List<Offset> strand in thread(t).drawn) {
            for (final p in strand) {
              if (p.dx > ThreadTrack.pinned && p.dy < 56) {
                expect(
                  p.dx,
                  greaterThan(lowRight),
                  reason:
                      "frame $i at ${width.toInt()} dp: word point $p overlaps Low priority (right=$lowRight)",
                );
              }
            }
          }
        }
        await t.pumpAndSettle();
      },
    );
  }
}
