import "dart:async";

import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline_row.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

class _Session extends MockLoom {
  final changes = StreamController<List<Typer>>.broadcast();
  @override
  Stream<List<Typer>> typing({required String roomId}) => changes.stream;
}

void main() {
  testWidgets("history you are reading holds still while messages arrive", (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(440, 500));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final session = _Session();
    addTearDown(session.changes.close);
    final Contact person = session.book.contacts.firstWhere(
      (p) => p.id == "ines",
    );
    final String room = person.routes.first.roomId;
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: MaterialApp(
          home: Conversation(
            session: session,
            person: person,
            initialRoom: room,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    final Finder list = find.byWidgetPredicate(
      (w) => w is ScrollView && w.reverse,
    );
    final ScrollController scroll = t.widget<ScrollView>(list).controller!;
    final Rect viewport = t.getRect(list);
    // A message wholly on screen, found again by its words after rebuilds.
    Finder onScreen() => find
        .descendant(of: list, matching: find.byType(Text))
        .evaluate()
        .map(
          (e) =>
              (e.widget as Text).textSpan?.toPlainText() ??
              (e.widget as Text).data,
        )
        .where((s) => s != null && s.length > 12)
        .map((s) => find.text(s!, findRichText: true))
        .firstWhere((f) {
          if (f.evaluate().length != 1) return false;
          final Rect r = t.getRect(f);
          return r.top > viewport.top + 40 && r.bottom < viewport.bottom - 40;
        });

    // A new row arrives between the first drag update and the bounce
    // physics starting to move the list. The finger owns the timeline.
    final Finder anchor = onScreen();
    final double top = t.getTopLeft(anchor).dy;
    final TestGesture drag = await t.startGesture(viewport.center);
    await drag.moveBy(const Offset(0, 2));
    await session.sendText(roomId: room, body: "Arrived at drag start");
    await t.pump();
    await t.pump();
    check(t.getTopLeft(anchor).dy).equals(top);
    session.changes.add(const [
      Typer(userId: "@ines:example.org", name: "Inés"),
    ]);
    await t.pump();
    await t.pump();
    check(t.getTopLeft(anchor).dy).equals(top);
    session.changes.add(const []);
    await t.pump();
    await t.pump();
    check(t.getTopLeft(anchor).dy).equals(top);
    // Past the touch slop: the scroll shares the finger with the sideways
    // swipe for times (#400) until it is clearly a scroll.
    await drag.moveBy(const Offset(0, 30));
    await drag.moveBy(const Offset(0, 12));
    await t.pump();
    check(t.getTopLeft(anchor).dy).isGreaterThan(top);
    await drag.up();
    await t.pumpAndSettle();

    // Scrolled up and reading: a new message below must not move the page.
    scroll.jumpTo(scroll.position.minScrollExtent + 200);
    await t.pumpAndSettle();
    final Finder reading = onScreen();
    final double before = t.getRect(reading).top;
    await session.sendText(roomId: room, body: "Arrived while you read");
    await t.pumpAndSettle();
    check(t.getRect(reading).top).equals(before);

    // Crossing the threshold repaints only the jump button.
    final ProviderContainer scope = ProviderScope.containerOf(
      t.element(list),
      listen: false,
    );
    final TimelineRowsProvider rows = timelineRowsProvider(session, person.id);
    final TimelineViewProvider view = timelineViewProvider(session, person.id);
    final double edge = scroll.position.minScrollExtent + 240;
    scroll.jumpTo(edge - 1);
    await t.pumpAndSettle();
    final TextField composer = t.widget<TextField>(find.byType(TextField));
    final IMap<RowKey, TimelineRow> previous = scope.read(rows);
    check(scope.read(view).jump.up).isFalse();
    scroll.jumpTo(edge + 1);
    await t.pumpAndSettle();
    check(scope.read(view).jump.up).isTrue();
    check(identical(scope.read(rows), previous)).isTrue();
    check(identical(t.widget<TextField>(find.byType(TextField)), composer))
        .isTrue();
    scope.read(view.notifier).received(3);
    await t.pump();
    final Finder latest = find.byTooltip("Jump to latest");
    check(
      find.descendant(of: latest, matching: find.text("3")).evaluate().length,
    ).equals(1);
    await t.tap(latest);
    await t.pumpAndSettle();
    check(scope.read(view).jump).equals((up: false, count: 0));

    // At the newest message: the next one comes into view.
    scroll.jumpTo(scroll.position.minScrollExtent);
    await t.pumpAndSettle();
    await session.sendText(roomId: room, body: "Arrived at the bottom");
    await t.pumpAndSettle();
    final Rect fresh = t.getRect(find.text("Arrived at the bottom"));
    check(fresh.bottom).isLessOrEqual(viewport.bottom);
    check(fresh.top).isGreaterThan(viewport.top);
  });
}
