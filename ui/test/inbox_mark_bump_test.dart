import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart";
import "package:loom_ui_shell/src/components/network_mark.dart";
import "package:loom_ui_shell/src/features/ghost/ghost_ui.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:material_ui/material_ui.dart";

/// #99: a chat's marks swell when a message arrives unread. The message
/// also lifts the chat's row to the top of the list, and the swell has to
/// survive the move.
void main() {
  testWidgets("a row that moves to the top with a new unread bumps", (t) async {
    t.view.physicalSize = const Size(420, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final session = MockLoom();
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: const LoomApp(),
      ),
    );
    await t.pumpAndSettle();

    // The list's rows, top to bottom, that are read and wear a mark.
    // A list of its own kind, which moves its rows (#390).
    final Finder list = find.byWidgetPredicate((w) => w is SliverList);
    String idOf(Element row) => (row.widget as GhostRowEffect).contact.id;
    List<Element> rows() =>
        find
            .descendant(of: list, matching: find.byType(GhostRowEffect))
            .evaluate()
            .toList()
          ..sort(
            (a, b) => t
                .getTopLeft(find.byWidget(a.widget))
                .dy
                .compareTo(t.getTopLeft(find.byWidget(b.widget)).dy),
          );
    Finder bumpIn(Element row) => find.descendant(
      of: find.byWidget(row.widget),
      matching: find.byType(MarkBump),
    );
    final List<Element> before = rows();
    check(before.length).isGreaterThan(3);
    final Element row = before
        .skip(2)
        .firstWhere(
          (r) =>
              bumpIn(r).evaluate().isNotEmpty &&
              t.widget<MarkBump>(bumpIn(r)).count == 0,
        );
    final String id = idOf(row);
    final State<StatefulWidget> state = t.state(bumpIn(row));
    final String room = session.book.contacts
        .firstWhere((p) => p.id == id)
        .routes
        .first
        .roomId;

    // The fixture account receives nothing by itself. A send lifts the row
    // and marking it unread raises its count: both in one frame, as an
    // arriving message does.
    await session.sendText(roomId: room, body: "Bring the long ladder.");
    await session.markUnread(roomId: room);
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));

    final List<Element> after = rows();
    check(idOf(after.first)).equals(id);
    final Finder bump = bumpIn(after.first);
    check(t.widget<MarkBump>(bump).count).equals(1);
    // The same row, moved: not a new one that starts with the count it has.
    check(identical(t.state(bump), state)).isTrue();
    final ScaleTransition scale = t.widget<ScaleTransition>(
      find.descendant(of: bump, matching: find.byType(ScaleTransition)).first,
    );
    check(scale.scale.value).isGreaterThan(1.05);
    await t.pumpAndSettle();
    check(scale.scale.value).equals(1);
  });
}
