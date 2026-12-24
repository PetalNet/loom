import "package:checks/checks.dart";
import "package:flutter/gestures.dart" show PointerDeviceKind;
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart";
import "package:loom_ui_shell/src/components/unfold.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

/// Nothing in the inbox pops in or jumps (#390): what opens, closes or moves
/// is caught part of the way there.
void main() {
  Future<void> app(
    WidgetTester t, {
    Size size = const Size(420, 900),
    bool still = false,
    MockLoom? session,
  }) async {
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session ?? MockLoom())],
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

  Finder key(String name) => find.byKey(ValueKey(name));
  const part = Duration(milliseconds: 60);

  group("Unfold", () {
    Future<void> show(
      WidgetTester t, {
      required bool open,
      bool still = false,
    }) => t.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: still),
          child: Column(
            children: [
              Unfold(
                open: open,
                child: const SizedBox(key: ValueKey("content"), height: 100),
              ),
              const SizedBox(key: ValueKey("after"), height: 10),
            ],
          ),
        ),
      ),
    );
    double after(WidgetTester t) => t.getTopLeft(key("after")).dy;
    double seen(WidgetTester t) => t
        .widget<Opacity>(
          find.ancestor(of: key("content"), matching: find.byType(Opacity)),
        )
        .opacity;

    testWidgets("opens and closes with what follows it, content and all", (
      t,
    ) async {
      await show(t, open: false);
      check(key("content")).findsNothing();
      check(after(t)).equals(0);

      await show(t, open: true);
      await t.pump(part);
      check(after(t))
        ..isGreaterThan(0)
        ..isLessThan(100);
      // One value: as much of it shows as has opened.
      check(seen(t)).isCloseTo(after(t) / 100, 1e-9);
      await t.pumpAndSettle();
      check(after(t)).equals(100);

      // Closing, the content is still there over the shrinking gap.
      await show(t, open: false);
      await t.pump(part);
      check(key("content")).findsOne();
      check(after(t))
        ..isGreaterThan(0)
        ..isLessThan(100);
      check(seen(t)).isCloseTo(after(t) / 100, 1e-9);
      await t.pumpAndSettle();
      check(key("content")).findsNothing();
      check(after(t)).equals(0);
    });

    testWidgets("is at once with reduced motion", (t) async {
      await show(t, open: false, still: true);
      await show(t, open: true, still: true);
      await t.pump();
      check(after(t)).equals(100);
      await show(t, open: false, still: true);
      await t.pump();
      check(key("content")).findsNothing();
      check(t.hasRunningAnimations).isFalse();
    });
  });

  testWidgets("a folding server card keeps its channels while it closes", (
    t,
  ) async {
    await app(t, size: const Size(420, 2400));
    await t.tap(find.byTooltip("Channels"));
    await t.pumpAndSettle();
    final Finder header = find.descendant(
      of: key("server Cutting Room"),
      matching: find.text("Cutting Room"),
    );
    final double open = t.getSize(key("server Cutting Room")).height;
    await t.tap(header);
    await t.pump();
    await t.pump(part);
    check(key("card edits")).findsOne();
    check(t.getSize(key("server Cutting Room")).height).isLessThan(open);
    await t.pumpAndSettle();
    check(key("card edits")).findsNothing();
  });

  testWidgets("More unfolds inside the chat menu", (t) async {
    await app(t, size: const Size(420, 1000));
    await t.longPress(find.text("Remy Diaz"));
    await t.pumpAndSettle();
    final Finder menu = find
        .ancestor(of: find.text("More"), matching: find.byType(Container))
        .first;
    final double closed = t.getSize(menu).height;
    await t.tap(find.text("More"));
    await t.pump();
    await t.pump(part);
    final double partly = t.getSize(menu).height;
    check(find.text("Move to Low")).findsOne();
    await t.pumpAndSettle();
    final double open = t.getSize(menu).height;
    check(partly)
      ..isGreaterThan(closed)
      ..isLessThan(open);

    // And folds away the same way.
    await t.tap(find.text("More"));
    await t.pump();
    await t.pump(part);
    check(find.text("Move to Low")).findsOne();
    check(t.getSize(menu).height)
      ..isGreaterThan(closed)
      ..isLessThan(open);
    await t.pumpAndSettle();
    check(find.text("Move to Low")).findsNothing();
    check(t.getSize(menu).height).equals(closed);
  });

  testWidgets("a row's hover actions fade over its time", (t) async {
    final session = MockLoom();
    await app(t, size: const Size(1280, 800), session: session);
    // The swipe actions are what a row offers a mouse.
    await ProviderScope.containerOf(t.element(find.byType(LoomApp)))
        .read(controlProvider(session))
        .set("swipe.left", "archive");
    await t.pumpAndSettle();
    final TestGesture mouse = await t.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(t.getCenter(find.text("Remy Diaz")));
    await t.pump();
    await t.pump(part);
    double fade() => t
        .widget<FadeTransition>(
          find
              .ancestor(
                of: key("hover actions"),
                matching: find.byType(FadeTransition),
              )
              .first,
        )
        .opacity
        .value;
    check(fade())
      ..isGreaterThan(0)
      ..isLessThan(1);
    await t.pumpAndSettle();
    check(fade()).equals(1);

    // Leaving, they fade out rather than vanish.
    await mouse.moveTo(Offset.zero);
    await t.pump();
    await t.pump(part);
    check(key("hover actions")).findsOne();
    check(fade()).isLessThan(1);
    await t.pumpAndSettle();
    check(key("hover actions")).findsNothing();
  });

  group("the tab you are on", () {
    Future<ScrollPosition> scrolled(WidgetTester t) async {
      final Finder list = find.byType(CustomScrollView);
      final ScrollPosition at = t
          .state<ScrollableState>(
            find.descendant(of: list, matching: find.byType(Scrollable)).first,
          )
          .position;
      at.jumpTo(at.maxScrollExtent);
      await t.pumpAndSettle();
      check(at.pixels).isGreaterThan(0);
      return at;
    }

    testWidgets("rolls back to the top", (t) async {
      await app(t, size: const Size(420, 500));
      final ScrollPosition at = await scrolled(t);
      final double from = at.pixels;
      await t.tap(find.byTooltip("Chats"));
      await t.pump();
      await t.pump(part);
      check(at.pixels)
        ..isGreaterThan(0)
        ..isLessThan(from);
      await t.pumpAndSettle();
      check(at.pixels).equals(0);
    });

    testWidgets("goes to the top at once with reduced motion", (t) async {
      await app(t, size: const Size(420, 500), still: true);
      final ScrollPosition at = await scrolled(t);
      await t.tap(find.byTooltip("Chats"));
      await t.pump();
      check(at.pixels).equals(0);
    });
  });
}
