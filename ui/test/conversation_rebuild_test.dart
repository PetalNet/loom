import "dart:async";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/application/derived.dart";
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

/// The performance audit: typing, another room's update and opening one
/// bubble's time rebuild only what shows them, not the whole chat.
void main() {
  testWidgets("typing, other rooms and one open time rebuild only their part", (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(440, 700));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final session = _Session();
    addTearDown(session.changes.close);
    final person = session.book.contacts.firstWhere((p) => p.id == "ines");
    final other = session.book.contacts.firstWhere((p) => p.id == "milo");
    final room = person.routes.first.roomId;
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: MaterialApp(
          home: Conversation(
            session: session,
            person: person,
            initialRoom: room,
            tick: () {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    final list = find.byWidgetPredicate((w) => w is ScrollView && w.reverse);
    // Each message row's outer widget, keyed by its GlobalKey: a new
    // instance means the row built again.
    Map<Key, Widget> rows() => {
      for (final w in t.widgetList<Padding>(
        find.descendant(
          of: list,
          matching: find.byWidgetPredicate(
            (w) => w is Padding && w.key is GlobalKey,
          ),
        ),
      ))
        w.key!: w,
    };
    Finder bubble() => find.byWidgetPredicate(
      (w) => w.runtimeType.toString() == "_TypingBubble",
    );
    TextField composer() => t.widget<TextField>(find.byType(TextField));
    final before = rows();
    check(before).isNotEmpty();
    final field = composer();

    // Someone starts typing: the header line and the typing bubble show it,
    // and neither the composer nor any row builds again.
    session.changes.add(const [
      Typer(userId: "@ines:example.org", name: "Inés"),
    ]);
    await t.pump();
    await t.pump();
    // The bubble eases open, and later shut (#25).
    await t.pump(const Duration(milliseconds: 300));
    check(
      find.textContaining(RegExp("typing", caseSensitive: false)).evaluate(),
    ).isNotEmpty();
    check(bubble().evaluate()).isNotEmpty();
    check(identical(composer(), field)).isTrue();
    for (final MapEntry(:key, :value) in rows().entries) {
      if (before[key] case final old?) check(identical(value, old)).isTrue();
    }
    session.changes.add(const []);
    await t.pump();
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    await t.pump();
    check(
      find.textContaining(RegExp("typing", caseSensitive: false)).evaluate(),
    ).isEmpty();
    check(bubble().evaluate()).isEmpty();
    check(identical(composer(), field)).isTrue();

    // A message in someone else's room changes the inbox, not this chat.
    await session.sendText(
      roomId: other.routes.first.roomId,
      body: "Elsewhere",
    );
    await t.pumpAndSettle();
    check(identical(composer(), field)).isTrue();
    final settled = rows();
    for (final MapEntry(:key, :value) in settled.entries) {
      if (before[key] case final old?) check(identical(value, old)).isTrue();
    }

    // Opening one bubble's time rebuilds that row and the one below it
    // (whose top corner follows it), never the rest or the composer.
    final scope = ProviderScope.containerOf(t.element(list), listen: false);
    final shown = scope
        .read(timelineListProvider(session, person.id))
        .where((e) => e.delivery != Delivery.system)
        .toList();
    final target = shown[shown.length - 3];
    scope.read(timelineViewProvider(session, person.id).notifier).toggle((
      target.roomId,
      target.id,
    ));
    await t.pump();
    final after = rows();
    final rebuilt = [
      for (final MapEntry(:key, :value) in after.entries)
        if (settled[key] case final old? when !identical(value, old)) key,
    ];
    check(rebuilt.length).isLessOrEqual(2);
    check(rebuilt).isNotEmpty();
    check(identical(composer(), field)).isTrue();
  });
}
