import "dart:ui" show Tristate;

import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart";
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
                  data: MediaQueryData.fromView(
                    View.of(c),
                  ).copyWith(disableAnimations: true),
                  child: const LoomApp(),
                ),
              )
            : const LoomApp(),
      ),
    );
    await t.pumpAndSettle();
  }

  final marker = find.byKey(const ValueKey("tab marker"));
  final channels = find.byKey(const ValueKey("channel pins"));
  final field = find.byType(TextField);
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

  testWidgets("a short drag that is let go returns to the tab it left", (
    t,
  ) async {
    await open(t);
    final finger = await t.startGesture(t.getCenter(find.byTooltip("Chats")));
    await finger.moveBy(const Offset(30, 0));
    await finger.moveBy(const Offset(-8, 0));
    await t.pump();
    // The page fades as far as the finger has gone, and no further.
    check(shown(t)).isGreaterThan(0.5);
    check(shown(t)).isLessThan(1);
    await t.pump(const Duration(seconds: 1));
    await finger.up();
    await t.pumpAndSettle();
    check(selected(t)).equals("Chats");
    check(channels).findsNothing();
    check(shown(t)).equals(1);
  });

  testWidgets("the marker and the page move together, with no jump", (
    t,
  ) async {
    await open(t);
    final start = t.getRect(marker);
    await t.tap(find.byTooltip("Channels"));
    await t.pump();
    final lefts = <double>[];
    final fades = <double>[];
    final swapped = <bool>[];
    for (var i = 0; i < 40; i++) {
      await t.pump(const Duration(milliseconds: 8));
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
    final change = swapped.indexOf(true);
    check(change).isGreaterThan(0);
    check(fades[change]).isLessThan(0.2);
    for (var i = 1; i < change; i++) {
      check(fades[i]).isLessOrEqual(fades[i - 1]);
    }
    for (var i = change + 1; i < fades.length; i++) {
      check(fades[i]).isGreaterOrEqual(fades[i - 1]);
    }
    // They land on the same frame.
    final landed = t.getRect(marker).left;
    final markerDone = lefts.indexWhere((x) => (x - landed).abs() < 0.01);
    final pageDone = fades.indexOf(1);
    check((markerDone - pageDone).abs()).isLessOrEqual(1);
    check(selected(t)).equals("Channels");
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

  testWidgets("with reduced motion a tab changes at once", (t) async {
    await open(t, still: true);
    await t.tap(find.byTooltip("Channels"));
    await t.pump();
    await t.pump();
    check(channels).findsOne();
    check(shown(t)).equals(1);
    check(selected(t)).equals("Channels");
  });
}
