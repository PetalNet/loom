import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/components/network_mark.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

Widget _app({required bool beeper, bool still = false}) => MaterialApp(
  home: MediaQuery(
    data: MediaQueryData(disableAnimations: still),
    child: Center(
      child: HostedMark(
        const Mark(Network.messages),
        size: 20,
        beeper: beeper,
      ),
    ),
  ),
);

Finder get glyph => find.bySemanticsLabel("Hosted by Beeper");

void main() {
  // #427: two bridges to one network draw the same mark.
  testWidgets("a Beeper-hosted bridge's mark carries Beeper's own", (t) async {
    await t.pumpWidget(_app(beeper: false));
    check(glyph.evaluate()).isEmpty();
    check(t.getSize(find.byType(HostedMark))).equals(const Size.square(20));

    await t.pumpWidget(_app(beeper: true));
    await t.pumpAndSettle();
    check(glyph.evaluate()).length.equals(1);
    // The network's own mark keeps its size and place under it.
    check(t.getSize(find.byType(HostedMark))).equals(const Size.square(20));
    final mark = t.getRect(find.byType(Mark));
    final small = t.getRect(glyph);
    check(mark.size).equals(const Size.square(20));
    check(small.left).equals(mark.left);
    check(small.bottom).equals(mark.bottom);
    check(small.width).isLessThan(mark.width);
  });

  testWidgets("it grows out of its corner, and not under reduced motion", (
    t,
  ) async {
    await t.pumpWidget(_app(beeper: false));
    await t.pumpWidget(_app(beeper: true));
    await t.pump(const Duration(milliseconds: 40));
    const full = Size.square(12);
    final growing = t.getRect(glyph);
    check(growing.width).isLessThan(full.width);
    // Pinned to the corner the whole way, so the mark never jumps.
    final mark = t.getRect(find.byType(Mark));
    check(growing.left).isCloseTo(mark.left, .01);
    check(growing.bottom).isCloseTo(mark.bottom, .01);
    await t.pumpAndSettle();
    check(t.getSize(glyph)).equals(full);

    // Reduced motion: there at once and gone at once.
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(_app(beeper: false, still: true));
    await t.pumpWidget(_app(beeper: true, still: true));
    check(t.getRect(glyph).size).equals(full);
    await t.pumpWidget(_app(beeper: false, still: true));
    check(glyph.evaluate()).isEmpty();
  });
}
