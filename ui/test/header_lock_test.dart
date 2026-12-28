// The header's lock is a badge on the face's lower right corner, which
// leaves its room in the header to the name.
import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/shell.dart" show Shell;
import "package:loom_ui_shell/src/components/avatar.dart";
import "package:loom_ui_shell/src/components/network_mark.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/trust_lock.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:material_ui/material_ui.dart";

void main() {
  Future<void> open(WidgetTester t, String name, {double width = 420}) async {
    t.view.physicalSize = Size(width, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(MockLoom())],
        child: const MaterialApp(home: Shell()),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text(name).first);
    await t.pumpAndSettle();
  }

  final Finder header = find.ancestor(
    of: find.byType(TrustLock),
    matching: find.byType(AppBar),
  );
  Finder inHeader(Type type) =>
      find.descendant(of: header, matching: find.byType(type));
  Rect face(WidgetTester t) => t.getRect(inHeader(Avatar));
  Rect glyph(WidgetTester t) => t.getRect(
    find.descendant(of: find.byType(TrustLock), matching: find.byType(Icon)),
  );

  for (final width in [320.0, 420.0, 700.0, 1220.0]) {
    testWidgets("the lock sits on the face's lower right corner, $width wide", (
      t,
    ) async {
      await open(t, "Theo", width: width);
      final Rect avatar = face(t);
      final Offset lock = glyph(t).center;
      check(lock.dx).isGreaterThan(avatar.center.dx);
      check(lock.dy).isGreaterThan(avatar.center.dy);
      check((lock - avatar.bottomRight).distance).isLessThan(14);
    });
  }

  testWidgets("the name and status stay centred on the face", (t) async {
    await open(t, "Theo");
    Finder text(Pattern words) =>
        find.descendant(of: header, matching: find.textContaining(words));
    final Rect both = t
        .getRect(text("Theo Ellis"))
        .expandToInclude(t.getRect(text("Active on")));
    check((both.center.dy - face(t).center.dy).abs()).isLessThan(2);
  });

  testWidgets("the lock takes a 40 dp tap, and the face's middle is not part "
      "of it", (t) async {
    await open(t, "Theo");
    final Rect target = t.getRect(find.byType(TrustLock));
    check(target.width).isGreaterOrEqual(40);
    check(target.height).isGreaterOrEqual(40);
    check(target.contains(face(t).center)).isFalse();
    final Rect name = t.getRect(
      find.descendant(of: header, matching: find.text("Theo Ellis")),
    );
    check(target.right).isLessOrEqual(name.left);
    check(t.getRect(header).bottom).isGreaterOrEqual(target.bottom);
  });

  testWidgets("a tap on the badge opens the encryption card", (t) async {
    await open(t, "Theo");
    await t.tapAt(glyph(t).center);
    await t.pumpAndSettle();
    check(find.text("Who is in between")).findsOne();
  });

  testWidgets("a tap on the face's middle still opens the profile", (t) async {
    await open(t, "Theo");
    await t.tapAt(face(t).center);
    await t.pumpAndSettle();
    check(find.text("Who is in between")).findsNothing();
    check(header.hitTestable()).findsNothing();
  });

  testWidgets("a network's mark moves to the face's upper left corner, clear "
      "of the lock", (t) async {
    await open(t, "Milo");
    final Rect mark = t.getRect(inHeader(Mark));
    check(mark.center.dx).isLessThan(face(t).center.dx);
    check(mark.center.dy).isLessThan(face(t).center.dy);
    check(mark.overlaps(glyph(t))).isFalse();
  });

  testWidgets("the mark crosses to the other corner without popping", (
    t,
  ) async {
    await open(t, "Milo");
    await t.pageBack();
    await t.pumpAndSettle();
    await t.tap(find.text("Milo").first);
    await t.pump();
    double smallest = double.infinity;
    for (var i = 0; i < 40; i++) {
      await t.pump(const Duration(milliseconds: 8));
      for (final Element e in find.byType(Mark).evaluate()) {
        final box = e.renderObject! as RenderBox;
        final double width = MatrixUtils.transformRect(
          box.getTransformTo(null),
          Offset.zero & box.size,
        ).width;
        if (width < smallest) smallest = width;
      }
    }
    // It shrinks away at one corner before it grows at the other.
    check(smallest).isLessThan(7);
    await t.pumpAndSettle();
  });
}
