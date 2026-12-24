import "package:checks/checks.dart";
import "package:flutter/gestures.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/components/collapsing_title.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/settings/presentation/settings_page.dart";
import "package:material_ui/material_ui.dart";

const double _travel = CollapsingTitleScrollView.travel;

Future<void> _settings(
  WidgetTester tester, {
  double width = 390,
  double height = 844,
  bool still = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  addTearDown(tester.view.reset);
  final session = MockLoom();
  await tester.pumpWidget(
    ProviderScope(
      overrides: previewOverrides(session),
      child: MaterialApp(
        builder: (c, child) => MediaQuery(
          data: MediaQuery.of(c).copyWith(disableAnimations: still),
          child: child!,
        ),
        home: SettingsPage(session: session),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder get _title => find.text("Settings");
// Where a finger or pointer lands: the list itself. No one row is sure to be
// above the fold, since the test font wraps the rows' details.
Finder get _list => find.byType(Scrollable).first;
double _offset(WidgetTester t) =>
    t.state<ScrollableState>(find.byType(Scrollable).first).position.pixels;
TextStyle _style(WidgetTester t) => t.widget<Text>(_title).style!;

Future<void> _drag(WidgetTester t, double up) async {
  // Slow enough that the list is left where the finger let go.
  await t.timedDrag(_list, Offset(0, -up), const Duration(seconds: 1));
}

void main() {
  testWidgets("The Settings title is one medium-weight piece of text", (
    t,
  ) async {
    await _settings(t);
    check(_title.evaluate().length).equals(1);
    check(_style(t).fontWeight).equals(FontWeight.w500);
    check(_style(t).fontSize).equals(24);
    // Open, it sits under the bar's own row.
    check(t.getTopLeft(_title).dy)
        .isGreaterThan(CollapsingTitleScrollView.collapsed - 8);

    await _drag(t, 300);
    await t.pumpAndSettle();
    check(_title.evaluate().length).equals(1);
    check(_style(t).fontWeight).equals(FontWeight.w500);
    check(_style(t).fontSize).equals(22);
  });

  testWidgets("The title rides into the bar with the scroll, not on a timer", (
    t,
  ) async {
    await _settings(t);
    final double open = t.getTopLeft(_title).dy;
    final TestGesture g = await t.startGesture(t.getCenter(_list));
    // Past the touch slop, then to the middle of the bar's travel.
    await g.moveBy(const Offset(0, -30));
    await t.pump();
    await g.moveBy(const Offset(0, -24));
    await t.pump();
    final double offset = _offset(t);
    check(offset).isGreaterThan(0);
    check(offset).isLessThan(_travel);
    final double part = t.getTopLeft(_title).dy;
    check(part).isLessThan(open);
    // No time passes: where it is depends on the scroll alone.
    await t.pump(const Duration(seconds: 2));
    check(t.getTopLeft(_title).dy).equals(part);
    check(t.widget<Text>(_title).style!.fontSize!)
      ..isLessThan(24)
      ..isGreaterThan(22);
    await g.moveBy(const Offset(0, -200));
    await g.up();
    // Once the stretch past the end has let go.
    await t.pumpAndSettle();
    final Rect bar = t.getRect(_title);
    check(bar.center.dy).isCloseTo(CollapsingTitleScrollView.collapsed / 2, 1);
  });

  testWidgets(
    "A page too short to scroll still collapses the bar all the way",
    (t) async {
      // Tall enough that every row fits with room to spare.
      await _settings(t, height: 1600);
      await _drag(t, 300);
      await t.pumpAndSettle();
      check(_offset(t)).equals(_travel);
      check(t.getRect(_title).center.dy)
          .isCloseTo(CollapsingTitleScrollView.collapsed / 2, 1);
      // The same in the side-by-side layout.
      await _settings(t, width: 1150, height: 1600);
      await _drag(t, 300);
      await t.pumpAndSettle();
      check(_offset(t)).equals(_travel);
    },
  );

  testWidgets("A scroll that stops part way settles open or collapsed", (
    t,
  ) async {
    await _settings(t);
    await _drag(t, 30);
    check(_offset(t)).isGreaterThan(0);
    await t.pumpAndSettle();
    check(_offset(t)).equals(0);

    await _drag(t, 55);
    check(_offset(t)).isLessThan(_travel);
    await t.pumpAndSettle();
    check(_offset(t)).equals(_travel);
  });

  testWidgets("A mouse wheel or trackpad is never pulled back by the settle", (
    t,
  ) async {
    await _settings(t);
    final pointer = TestPointer(1, PointerDeviceKind.mouse)
      ..hover(t.getCenter(_list));
    // Small steps, each one ending its own scroll short of half way.
    for (final at in [6.0, 12.0, 18.0]) {
      await t.sendEventToBinding(pointer.scroll(const Offset(0, 6)));
      await t.pump();
      check(_offset(t)).equals(at);
      await t.pump(const Duration(milliseconds: 50));
      check(_offset(t)).equals(at);
    }
    await t.pumpAndSettle();
    check(_offset(t)).equals(18);
    // A finger still settles afterwards.
    await _drag(t, 40);
    await t.pumpAndSettle();
    check(_offset(t)).equals(_travel);
  });

  testWidgets("With reduced motion it settles without animating", (t) async {
    await _settings(t, still: true);
    await _drag(t, 55);
    await t.pump();
    await t.pump();
    check(_offset(t)).equals(_travel);
  });
}
