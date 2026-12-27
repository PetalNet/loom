import "dart:ui" show PathMetric;

import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:legacy_checks/legacy_checks.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_parts.dart";
import "package:material_ui/material_ui.dart";

void main() {
  Widget line({
    required ReplyLine line,
    required Widget Function(Key bubble, Key face) buildRow,
    bool own = true,
    bool gutter = false,
  }) => ThreadLine(
    line: line,
    own: own,
    quotesOwn: true,
    gutter: gutter,
    gap: 2,
    buildRow: buildRow,
  );

  testWidgets("a line that comes or goes leaves the row's state", (t) async {
    Future<void> show({required bool into}) => t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: line(
            line: (
              into: into ? LineSide.start : null,
              onward: null,
              loop: false,
            ),
            buildRow: (key, _) => ClipRRect(key: key, child: const TextField()),
          ),
        ),
      ),
    );
    await show(into: false);
    await t.enterText(find.byType(TextField), "draft");
    await show(into: true);
    check(find.text("draft")).findsOne();
    await show(into: false);
    check(find.text("draft")).findsOne();
  });

  testWidgets("it runs straight by a bubble, or loops once at it", (t) async {
    for (final (gutter, loop) in [
      (true, true),
      (false, true),
      (true, false),
      (false, false),
    ]) {
      await t.pumpWidget(
        MaterialApp(
          home: Center(
            child: line(
              line: (into: LineSide.start, onward: LineSide.start, loop: loop),
              gutter: gutter,
              buildRow: (key, _) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 40),
                child: SizedBox(key: key, width: 100, height: 40),
              ),
            ),
          ),
        ),
      );
      final double x = ThreadLine.x(gutter: gutter);
      check(t.renderObject<RenderBox>(find.byType(ThreadLine))).legacyMatcher(
        (paints..something((method, args) {
              if (method != #drawPath) return false;
              // Only a loop turns back up; it then carries on to the next row.
              final List<PathMetric> runs = (args.first as Path)
                  .computeMetrics()
                  .toList();
              final bool turnsBack = runs.any(
                (run) => [
                  for (double at = 0; at < run.length; at++)
                    run.getTangentForOffset(at)!.vector.dy,
                ].any((dy) => dy < -.5),
              );
              final PathMetric last = runs.last;
              final Offset end = last
                  .getTangentForOffset(last.length)!
                  .position;
              return turnsBack == loop && end.dx == x && end.dy >= 120;
            }))
            as Matcher,
      );
    }
  });

  testWidgets("it ends at a bubble's middle, or above what is in its way", (
    t,
  ) async {
    for (final (own, gutter, faced, side, bottom) in [
      // In a 1:1 chat the bubble on the line's own side is in the way.
      (true, false, false, LineSide.start, 80.0),
      (true, false, false, LineSide.end, 56.0),
      (false, false, false, LineSide.end, 80.0),
      // In a group it is their face.
      (true, true, false, LineSide.start, 80.0),
      (false, true, false, LineSide.start, 80.0),
      (false, true, true, LineSide.start, 68.0),
    ]) {
      await t.pumpWidget(
        MaterialApp(
          home: Center(
            child: line(
              line: (into: side, onward: null, loop: false),
              own: own,
              gutter: gutter,
              buildRow: (key, face) => Padding(
                padding: const EdgeInsets.only(top: 60),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    SizedBox.square(key: faced ? face : null, dimension: 28),
                    SizedBox(key: key, width: 100, height: 40),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      // `paints` has no checks equivalent; its pattern is a Matcher.
      check(t.renderObject<RenderBox>(find.byType(ThreadLine))).legacyMatcher(
        (paints..something(
              (method, args) =>
                  method == #drawPath &&
                  (args.first as Path).getBounds().bottom == bottom,
            ))
            as Matcher,
      );
    }
  });
}
