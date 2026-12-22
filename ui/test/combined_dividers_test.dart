import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/rendering.dart" show RenderParagraph;
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/chat_visuals.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

Event _event(String id, String room, DateTime time) => (
  id: id,
  roomId: room,
  body: id,
  time: time,
  delivery: Delivery.received,
  uploadPercent: null,
  readAt: null,
  reactions: const {},
  media: null,
  reply: null,
  readers: const [],
  rejected: null,
  myReactions: const {},
  tapbacks: const {},
  eventId: id,
  geo: null,
  html: null,
  sender: "@robin:x",
  senderName: "Robin",
  senderAvatar: null,
  kind: "text",
  edited: false,
);

void main() {
  final monday = DateTime(2025, 3, 3, 12);
  final tuesday = DateTime(2025, 3, 4, 12);

  Future<List<Endpoint>> open(
    WidgetTester t,
    List<Event> Function(List<Endpoint>) events,
  ) async {
    await t.binding.setSurfaceSize(const Size(420, 800));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final session = MockLoom();
    final person = session.book.contacts.firstWhere((p) => p.id == "ines");
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          ...previewOverrides(session),
          mergedConversationProvider(
            session,
            person.id,
          ).overrideWithValue(AsyncData(events(person.routes).toIList())),
        ],
        child: MaterialApp(
          home: Conversation(
            session: session,
            person: person,
            initialRoom: person.routes.first.roomId,
            tick: () {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    return person.routes;
  }

  // Each divider as "network|day", top to bottom.
  List<String> days(WidgetTester t) => [
    for (final d in t.widgetList<DayDivider>(find.byType(DayDivider)))
      "${d.network?.label}|${d.label}",
  ];
  Finder bookend() =>
      find.byWidgetPredicate((w) => "${w.runtimeType}" == "_Bookend");

  testWidgets("a network change on a new day draws one line", (t) async {
    final routes = await open(
      t,
      (r) => [
        _event("first", r[0].roomId, monday),
        _event("second", r[1].roomId, tuesday),
      ],
    );
    check(days(t)).unorderedEquals([
      "${routes[0].network.label}|Mar 3, 2025",
      "${routes[1].network.label}|Mar 4, 2025",
    ]);
    check(bookend()).findsNothing();
  });

  testWidgets("a new day on the same network keeps its plain line", (t) async {
    final routes = await open(
      t,
      (r) => [
        _event("first", r[0].roomId, monday),
        _event("second", r[0].roomId, tuesday),
      ],
    );
    check(days(t)).unorderedEquals([
      "${routes[0].network.label}|Mar 3, 2025",
      "null|Mar 4, 2025",
    ]);
    check(bookend()).findsNothing();
  });

  testWidgets("a network change within a day keeps its own line", (t) async {
    await open(
      t,
      (r) => [
        _event("first", r[0].roomId, monday),
        _event("second", r[1].roomId, monday.add(const Duration(hours: 1))),
      ],
    );
    check(find.byType(DayDivider)).findsOne();
    check(bookend()).findsOne();
  });

  testWidgets("a message between the two changes keeps both lines", (t) async {
    final routes = await open(
      t,
      (r) => [
        _event("first", r[0].roomId, monday),
        _event("second", r[0].roomId, tuesday),
        _event("third", r[1].roomId, tuesday.add(const Duration(hours: 1))),
      ],
    );
    check(days(t)).unorderedEquals([
      "${routes[0].network.label}|Mar 3, 2025",
      "null|Mar 4, 2025",
    ]);
    check(bookend()).findsOne();
  });

  testWidgets("a long network name is cut before the day, and reads as one", (
    t,
  ) async {
    final semantics = t.ensureSemantics();
    const name = "A very long name for a work account on some network";
    await t.pumpWidget(
      const MaterialApp(
        home: Center(
          child: SizedBox(
            width: 280,
            child: DayDivider(
              "Monday",
              network: (mark: SizedBox.square(dimension: 16), label: name),
            ),
          ),
        ),
      ),
    );
    bool cut(String text) => t
        .renderObject<RenderParagraph>(
          find.descendant(
            of: find.text(text),
            matching: find.byType(RichText),
          ),
        )
        .didExceedMaxLines;
    check(cut(name)).isTrue();
    check(cut(" · Monday")).isFalse();
    check(t.takeException()).isNull();
    check(find.bySemanticsLabel("$name, Monday")).findsOne();
    semantics.dispose();
  });
}
