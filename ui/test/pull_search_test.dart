// Pulling the inbox down opens Search, and pulling again closes it.
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart";
import "package:loom_ui_shell/src/features/inbox/application/inbox_view.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/view_switcher.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

void main() {
  final Finder bar = find.widgetWithText(TextField, "Search conversations");

  Future<void> start(WidgetTester t) async {
    t.view.physicalSize = const Size(384, 832);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    final SharedPreferences settings = await SharedPreferences.getInstance();
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          deviceSettingsProvider.overrideWithValue(settings),
          ...previewOverrides(MockLoom()),
        ],
        child: const LoomApp(),
      ),
    );
    await t.pumpAndSettle();
    expect(bar, findsNothing);
  }

  Future<void> drag(WidgetTester t, double dy, int ms, {Offset? from}) async {
    final TestGesture g = await t.startGesture(from ?? const Offset(200, 300));
    for (var i = 1; i <= 10; i++) {
      await g.moveBy(
        Offset(0, dy / 10),
        timeStamp: Duration(milliseconds: ms * i ~/ 10),
      );
      await t.pump(Duration(milliseconds: ms ~/ 10));
    }
    await g.up(timeStamp: Duration(milliseconds: ms));
    await t.pumpAndSettle();
  }

  testWidgets("a slow pull past the mark opens", (t) async {
    await start(t);
    await drag(t, 220, 1200);
    expect(bar, findsOneWidget);
  });
  testWidgets("a short slow pull does not", (t) async {
    await start(t);
    await drag(t, 80, 600);
    expect(bar, findsNothing);
  });
  testWidgets("a flick opens, and another closes", (t) async {
    await start(t);
    await drag(t, 120, 60);
    expect(bar, findsOneWidget);
    await drag(t, 120, 60);
    expect(bar, findsNothing);
  });
  testWidgets("a pull is silent until one thud says it will open", (t) async {
    const thud = "HapticFeedbackType.mediumImpact";
    const click = "HapticFeedbackType.selectionClick";
    final felt = <Object?>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == "HapticFeedback.vibrate") felt.add(call.arguments);
        return null;
      },
    );
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await start(t);
    final TestGesture g = await t.startGesture(const Offset(200, 300));
    var ms = 0;
    Future<void> by(double dy) async {
      await g.moveBy(
        Offset(0, dy),
        timeStamp: Duration(milliseconds: ms += 90),
      );
      await t.pump(const Duration(milliseconds: 90));
    }

    for (var i = 0; i < 14; i++) {
      await by(10);
    }
    expect(felt, isEmpty);
    await by(12);
    expect(felt, [thud]);
    // A tremble at the mark, then backing out for real.
    await by(-6);
    await by(6);
    expect(felt, [thud]);
    await by(-40);
    expect(felt, [thud, click]);
    await g.up(timeStamp: Duration(milliseconds: ms + 90));
    await t.pumpAndSettle();
    expect(bar, findsNothing);
    expect(felt, [thud, click]);

    felt.clear();
    await drag(t, 120, 60);
    expect(bar, findsOneWidget);
    expect(felt, [thud], reason: "the page changing adds nothing");

    felt.clear();
    await t.tap(find.byTooltip("Back"));
    await t.pumpAndSettle();
    expect(felt, [click], reason: "Back has no thud of its own");
  });
  testWidgets("flicking the results up only scrolls", (t) async {
    await start(t);
    await drag(t, 120, 60);
    await drag(t, -200, 60, from: const Offset(200, 500));
    expect(bar, findsOneWidget);
  });
  testWidgets("a slow pull closes, from the bar too", (t) async {
    await start(t);
    await drag(t, 120, 60);
    await drag(t, 220, 1200, from: const Offset(200, 60));
    expect(bar, findsNothing);
  });
  testWidgets("a sideways or held drag is not a pull", (t) async {
    await start(t);
    final TestGesture g = await t.startGesture(const Offset(200, 300));
    await t.pump(const Duration(milliseconds: 700));
    await g.moveBy(
      const Offset(0, 200),
      timeStamp: const Duration(milliseconds: 750),
    );
    await g.up(timeStamp: const Duration(milliseconds: 760));
    await t.pumpAndSettle();
    expect(bar, findsNothing);
  });
  testWidgets("reduced motion still opens and closes", (t) async {
    t.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await start(t);
    await drag(t, 220, 1200);
    expect(bar, findsOneWidget);
    await drag(t, 220, 1200);
    expect(bar, findsNothing);
  });
  testWidgets("Back closes, and Search opens again", (t) async {
    await start(t);
    await drag(t, 120, 60);
    await t.tap(find.byTooltip("Back"));
    await t.pumpAndSettle();
    expect(bar, findsNothing);
    await drag(t, 120, 60);
    expect(bar, findsOneWidget);
  });
  // How much of the page the pull shows, and where the bar's marker is.
  double bright(WidgetTester t) => t
      .widget<Opacity>(
        find
            .ancestor(
              of: find.byType(CustomScrollView),
              matching: find.byType(Opacity),
            )
            .first,
      )
      .opacity;
  double marker(WidgetTester t) =>
      t.getRect(find.byKey(const ValueKey("tab marker"))).left;

  // From the next frame on, until both are where they end up.
  Future<void> landTogether(WidgetTester t, {required bool opens}) async {
    final double from = marker(t);
    final marks = <double>[];
    final pages = <double>[];
    for (var i = 0; i < 90; i++) {
      await t.pump(const Duration(milliseconds: 8));
      marks.add(marker(t));
      pages.add(bright(t));
    }
    await t.pumpAndSettle();
    expect(bar, opens ? findsOneWidget : findsNothing);
    final double to = marker(t);
    expect((to - from).abs(), greaterThan(20));
    var before = from;
    for (final x in marks) {
      // One way, with no step.
      expect((x - before) * (to - from).sign, greaterThan(-1e-6));
      expect((x - before).abs(), lessThan((to - from).abs() / 4));
      before = x;
    }
    final int landed = marks.indexWhere((x) => (x - to).abs() < 0.01);
    expect(landed, greaterThan(5));
    expect(pages.lastIndexWhere((p) => p < 1) + 1, landed);
  }

  testWidgets("a pull's page and the bar's marker land together", (t) async {
    await start(t);
    for (final opens in [true, false]) {
      final TestGesture g = await t.startGesture(const Offset(200, 300));
      for (var i = 1; i <= 25; i++) {
        await g.moveBy(
          const Offset(0, 8),
          timeStamp: const Duration(milliseconds: 8) * i,
        );
        await t.pump(const Duration(milliseconds: 8));
      }
      await g.up(timeStamp: const Duration(milliseconds: 200));
      await landTogether(t, opens: opens);
    }
  });
  testWidgets("Back's page and the bar's marker land together", (t) async {
    await start(t);
    await t.tap(find.byTooltip("Search"));
    await t.pumpAndSettle();
    await t.binding.handlePopRoute();
    await landTogether(t, opens: false);
    // From Channels, the marker passes over Chats.
    await t.tap(find.byTooltip("Channels"));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("Search"));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("Back"));
    await landTogether(t, opens: false);
    expect(find.byType(InboxViewSwitcher), findsNothing);
  });
  // Nothing is left over: the page shows fully, with the marker on its tab,
  // and every tab still opens.
  Future<void> allWell(WidgetTester t, String on) async {
    await t.pumpAndSettle();
    void shows(String tab) {
      expect(bar, tab == "Search" ? findsOneWidget : findsNothing);
      expect(
        find.byType(InboxViewSwitcher),
        tab == "Chats" ? findsOneWidget : findsNothing,
      );
      expect(bright(t), 1);
      final FadeTransition fade = t.widget(
        find
            .ancestor(
              of: find.byType(CustomScrollView),
              matching: find.byType(FadeTransition),
            )
            .first,
      );
      expect(fade.opacity.value, 1);
    }

    shows(on);
    final double at = marker(t);
    final others = ["Search", "Chats", "Channels"]..remove(on);
    // Others first, and [on] last.
    for (final tab in [...others, on]) {
      await t.tap(find.byTooltip(tab));
      await t.pumpAndSettle();
      shows(tab);
    }
    expect(marker(t), at);
  }

  // A tab picked with Enter, which nothing over the bar stops.
  void enter(WidgetTester t, String tab) => t
      .widget<InkWell>(
        find
            .descendant(
              of: find.byTooltip(tab),
              matching: find.byType(InkWell),
              matchRoot: true,
            )
            .first,
      )
      .onTap!();

  Future<void> frames(WidgetTester t, int n) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 8));
    }
  }

  for (final pulled in [0.0, 90.0, 220.0]) {
    testWidgets("Back wins over a finger that has pulled $pulled dp", (
      t,
    ) async {
      // One that has not pulled and does not move is a tap.
      for (final moves in [true, if (pulled > 0) false]) {
        await start(t);
        await t.tap(find.byTooltip("Search"));
        await t.pumpAndSettle();
        final TestGesture g = await t.startGesture(const Offset(200, 200));
        await g.moveBy(Offset(0, pulled));
        await t.pump();
        await t.binding.handlePopRoute();
        await frames(t, 6);
        if (moves) {
          await g.moveBy(const Offset(0, 40));
          await frames(t, 4);
          await g.moveBy(const Offset(0, 40));
          await frames(t, 4);
        }
        await g.up();
        await allWell(t, "Chats");
        // And the next pull is one like any other.
        await drag(t, 120, 60);
        expect(bar, findsOneWidget);
        await t.pumpWidget(const SizedBox());
      }
    });
  }
  testWidgets("a tab picked while Search opens or closes leaves no trace", (
    t,
  ) async {
    await start(t);
    for (final tab in ["Channels", "Chats", "Search"]) {
      for (final n in [0, 1, 4, 20]) {
        // A pull that opens Search.
        final TestGesture g = await t.startGesture(const Offset(200, 300));
        for (var i = 1; i <= 25; i++) {
          await g.moveBy(
            const Offset(0, 8),
            timeStamp: const Duration(milliseconds: 8) * i,
          );
          await t.pump(const Duration(milliseconds: 8));
        }
        // Nor does one picked while the finger holds the page.
        enter(t, tab);
        await g.up(timeStamp: const Duration(milliseconds: 200));
        await frames(t, n);
        enter(t, tab);
        await allWell(t, "Search");
        // Back, which closes it.
        await t.binding.handlePopRoute();
        await frames(t, n);
        enter(t, tab);
        await allWell(t, "Channels");
        await t.tap(find.byTooltip("Chats"));
        await t.pumpAndSettle();
      }
    }
  });
  testWidgets("a finger on the bar waits for Back to be done", (t) async {
    await start(t);
    for (final n in [0, 1, 4, 20]) {
      await t.tap(find.byTooltip("Chats"));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip("Search"));
      await t.pumpAndSettle();
      final TestGesture g = await t.startGesture(
        t.getCenter(find.byTooltip("Search")),
      );
      await t.binding.handlePopRoute();
      await frames(t, n);
      for (var i = 0; i < 4; i++) {
        await g.moveBy(const Offset(20, 0));
        await frames(t, 1);
      }
      await g.up();
      await allWell(t, "Chats");
      // The next one moves the marker as ever.
      await t.drag(find.byTooltip("Chats"), const Offset(80, 0));
      await allWell(t, "Channels");
    }
  });
  testWidgets("leaving the inbox while Search opens is safe", (t) async {
    await start(t);
    final TestGesture g = await t.startGesture(const Offset(200, 300));
    await g.moveBy(const Offset(0, 220));
    await t.pump();
    await g.up();
    await frames(t, 4);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });
  testWidgets("a pull from a scrolled list only scrolls", (t) async {
    await start(t);
    t.view.physicalSize = const Size(384, 480);
    await t.pumpAndSettle();
    await drag(t, -200, 900);
    final ScrollPosition at = t
        .stateList<ScrollableState>(find.byType(Scrollable))
        .map((s) => s.position)
        .firstWhere((p) => p.axis == Axis.vertical);
    expect(at.pixels, greaterThan(20));
    // One drag that reaches the top and keeps going only scrolls.
    await drag(t, 300, 1200, from: const Offset(200, 120));
    expect(at.pixels, 0);
    expect(bar, findsNothing);
    // The next one starts there.
    await drag(t, 220, 1200, from: const Offset(200, 120));
    expect(bar, findsOneWidget);
  });
  testWidgets("a flick on a scrolled list only scrolls", (t) async {
    await start(t);
    t.view.physicalSize = const Size(384, 480);
    await t.pumpAndSettle();
    await drag(t, -200, 900);
    await drag(t, 120, 60, from: const Offset(200, 120));
    expect(bar, findsNothing);
  });
  testWidgets("Channels opens Search, and closing returns to it", (t) async {
    await start(t);
    await t.tap(find.byTooltip("Channels"));
    await t.pumpAndSettle();
    await drag(t, 220, 1200);
    expect(bar, findsOneWidget);
    await drag(t, 120, 60);
    expect(bar, findsNothing);
    expect(find.byType(InboxViewSwitcher), findsNothing);
  });
  testWidgets("Archive opens Search, and closing returns to it", (t) async {
    await start(t);
    t
        .widget<InboxViewSwitcher>(find.byType(InboxViewSwitcher))
        .onPick(ChatsView.archive);
    await t.pumpAndSettle();
    await drag(t, 220, 1200);
    expect(bar, findsOneWidget);
    await drag(t, 120, 60);
    expect(bar, findsNothing);
    expect(
      t.widget<InboxViewSwitcher>(find.byType(InboxViewSwitcher)).view,
      ChatsView.archive,
    );
  });
}
