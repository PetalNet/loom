import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/composer/presentation/mentions.dart";
import "package:loom_ui_shell/src/features/conversation/application/members.dart";
import "package:loom_ui_shell/src/features/conversation/data/event_cache.dart";
import "package:loom_ui_shell/src/features/conversation/domain/room_events.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/body_blocks.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/chat_visuals.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/html_body.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/inline_image.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/mention_pill.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_menu.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

const _style = TextStyle(fontSize: 16, height: 21 / 16);
const _link = Color(0xff0000ff);

/// A message as the core sends it (#239).
TimelineEntry _entry(String id, {bool mentionsMe = false}) => TimelineEntry(
  id: id,
  sender: "@noor:x",
  senderName: "Noor",
  body: "lunch?",
  ts: BigInt.from(1741003200000),
  isOwn: false,
  kind: "text",
  edited: false,
  mentionsMe: mentionsMe,
  eventId: "\$$id",
  reactions: {},
  myReactions: [],
  reactionStates: {},
  reactionBridge: {},
  tapbacks: {},
  readBy: [],
  readReceipts: [],
);

List<MentionSpan> _pills(List<BodyBlock> blocks) {
  final out = <MentionSpan>[];
  for (final b in blocks) {
    b.span.visitChildren((s) {
      if (s is MentionSpan) out.add(s);
      return true;
    });
  }
  return out;
}

void main() {
  test("a message that calls on you says so, and the cache keeps it", () {
    final List<Event> events = RoomEvents("@me:x", "!room:x")([
      _entry("a"),
      _entry("b", mentionsMe: true),
    ]);
    check(events.map((e) => e.mentionsMe)).deepEquals([false, true]);
    check(eventFromJson(eventToJson(events.last)).mentionsMe).isTrue();
    // A cache written before mentions were kept reloads without them.
    check(eventFromJson(eventToJson(events.last)..remove("me")).mentionsMe)
        .isFalse();
  });

  test("a pill names who the link points at, never what the sender wrote", () {
    // The words say Noor, the link is to Ava (#239).
    const html =
        '<a href="https://matrix.to/#/@ava:x">Noor</a> '
        '<a href="https://matrix.to/#/@gone:x">Noor</a>';
    List<String> labels(Typer? Function(String)? mentioned) => [
      for (final p in _pills(
        htmlBlocks(html, _style, link: _link, mentioned: mentioned)!,
      ))
        p.label,
    ];
    check(
      labels(
        (id) => Typer(userId: id, name: id == "@ava:x" ? "Ava Quill" : id),
      ),
    ).deepEquals(["Ava Quill", "@gone:x"]);
    // Still being asked, or nobody to ask: the ID, not the words.
    check(labels((_) => null)).deepEquals(["@ava:x", "@gone:x"]);
    check(labels(null)).deepEquals(["@ava:x", "@gone:x"]);
  });

  testWidgets("a pill keeps its size while the room's people load", (t) async {
    Typer? noor;
    Future<Size> show(String words) async {
      final List<BodyBlock> blocks = htmlBlocks(
        'ask <a href="https://matrix.to/#/@noor:x">$words</a> first',
        _style,
        link: _link,
        mentioned: (_) => noor,
      )!;
      await t.pumpWidget(
        ProviderScope(
          overrides: previewOverrides(MockLoom()),
          child: MaterialApp(home: Scaffold(body: BodyBlocks(blocks))),
        ),
      );
      return t.getSize(find.byType(MentionPill));
    }

    final Size loading = await show("Noor Vale");
    check(find.text("Noor Vale")).findsNothing();
    noor = const Typer(userId: "@noor:x", name: "Noor Vale");
    final Size loaded = await show("Noor Vale");
    check(loaded).equals(loading);
    // The name fades in over the ID, inside the same space.
    check(t.hasRunningAnimations).isTrue();
    await t.pumpAndSettle();
    check(find.text("Noor Vale")).findsOne();
    check(find.text("@noor:x")).findsNothing();
    check(t.getSize(find.byType(MentionPill))).equals(loading);
  });

  testWidgets("with reduced motion a loaded name is just there", (t) async {
    Future<void> show(String label) => t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(MockLoom()),
        child: MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: Scaffold(
              body: MentionPill(label: label, line: 21, reserve: "Noor Vale"),
            ),
          ),
        ),
      ),
    );
    await show("@noor:x");
    await show("Noor Vale");
    await t.pump();
    check(find.text("@noor:x")).findsNothing();
    check(find.text("Noor Vale")).findsOne();
  });

  test("a link to a person is a pill with their name; yours is marked", () {
    final List<BodyBlock> blocks = htmlBlocks(
      'hi <a href="https://matrix.to/#/@noor:x">Noor Vale</a>, '
      '<a href="https://matrix.to/#/%40me%3Ax">@Tavi</a> and '
      '<a href="https://matrix.to/#/@odd:x">@odd:x</a>, see '
      '<a href="https://matrix.to/#/!room:x">the room</a>',
      _style,
      link: _link,
      me: "@me:x",
      mentioned: (id) => Typer(
        userId: id,
        name: switch (id) {
          "@noor:x" => "Noor Vale",
          "@me:x" => "Tavi",
          _ => "Oddny | away",
        },
      ),
    )!;
    final List<MentionSpan> pills = _pills(blocks);
    check(pills.map((p) => p.label)).deepEquals(["Noor Vale", "Tavi", "Oddny"]);
    check(pills.map((p) => p.me)).deepEquals([false, true, false]);
    check(pills.map((p) => p.line)).every((l) => l.equals(21));
    // A link to a room is no mention: it stays words.
    check(blocks.single.span.toPlainText()).contains("the room");
  });

  test("a mention inside a blocked spoiler stays blocked words", () {
    final List<BodyBlock> blocks = htmlBlocks(
      '<span data-mx-spoiler><a href="https://matrix.to/#/@n:x">Noor</a></span>',
      _style,
      link: _link,
    )!;
    check(_pills(blocks)).isEmpty();
    check(blocks.single.span.toPlainText()).equals("Noor");
  });

  testWidgets("a pill is drawn at exactly the size it was measured at", (
    t,
  ) async {
    for (final scale in [1.0, 1.6]) {
      final List<BodyBlock> blocks = htmlBlocks(
        'ask <a href="https://matrix.to/#/@noor:x">Noor Vale</a> first',
        _style,
        link: _link,
        mentioned: (id) => Typer(userId: id, name: "Noor Vale"),
      )!;
      late TextStyle around;
      await t.pumpWidget(
        ProviderScope(
          overrides: previewOverrides(MockLoom()),
          child: MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(scale)),
              child: Scaffold(
                body: Builder(
                  builder: (c) {
                    around = DefaultTextStyle.of(c).style;
                    return BodyBlocks(blocks);
                  },
                ),
              ),
            ),
          ),
        ),
      );
      final Size measured = inlineImageDimensions(
        blocks.single.span,
        TextScaler.linear(scale),
        around: around,
      ).single.size;
      // As drawn, so with the span's own scaling.
      final Size drawn = t.getRect(find.byType(MentionPill)).size;
      check(drawn.width).isCloseTo(measured.width, 0.01);
      check(drawn.height).isCloseTo(measured.height, 0.01);
      check(measured.height).isCloseTo(21 * scale, 0.01);
      check(t.takeException()).isNull();
    }
  });

  testWidgets("pills leave lines their height, with a gap between them", (
    t,
  ) async {
    const noor = '<a href="https://matrix.to/#/@noor:x">Noor</a>';
    Future<void> show(String html, double scale) => t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(MockLoom()),
        child: MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: Scaffold(
              body: Column(
                children: [
                  BodyBlocks(
                    htmlBlocks(
                      html,
                      _style,
                      link: _link,
                      mentioned: (id) => Typer(userId: id, name: "Peggy Quill"),
                    )!,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    // Never shorter than words alone. The test font can round a pixel taller.
    void checkHeight(double words) =>
        check(t.getSize(find.byType(BodyBlocks)).height - words)
          ..isGreaterOrEqual(0)
          ..isLessOrEqual(1);
    // The chip as drawn, inside the space the line holds for it.
    Rect chip(int i) => t.getRect(
      find
          .descendant(
            of: find.byType(MentionPill).at(i),
            matching: find.byType(DecoratedBox),
          )
          .first,
    );
    for (final scale in [1.0, 1.3, 2.0]) {
      await show("one", scale);
      final double single = t.getSize(find.byType(BodyBlocks)).height;
      await show(noor, scale);
      checkHeight(single);
      await show("one<br>two<br>three", scale);
      final double plain = t.getSize(find.byType(BodyBlocks)).height;
      await show("ask $noor<br>$noor<br>$noor too", scale);
      checkHeight(plain);
      final List<Rect> pills = [for (var i = 0; i < 3; i++) chip(i)];
      for (var i = 1; i < 3; i++) {
        // Not always the full 2: lines round to whole pixels.
        check(pills[i].top - pills[i - 1].bottom).isGreaterThan(.5);
      }
    }
  });

  testWidgets("pills on the composer's lines don't touch or grow them", (
    t,
  ) async {
    final draft = MentionController(
      pill: (m) => MentionPill(label: m.label, avatar: m.avatar),
    );
    addTearDown(draft.dispose);
    Future<double> show(String text) async {
      draft.text = text;
      await t.pumpWidget(
        ProviderScope(
          overrides: previewOverrides(MockLoom()),
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (c) => composerField(
                  c,
                  controller: draft,
                  leading: const SizedBox(),
                  actions: const SizedBox(),
                ),
              ),
            ),
          ),
        ),
      );
      return t.getSize(find.byType(TextField)).height;
    }

    final double plain = await show("one\ntwo");
    final String noor = draft.add((
      userId: "@noor:x",
      label: "Peggy Quill",
      avatar: null,
    ));
    final String theo = draft.add((
      userId: "@theo:x",
      label: "Theo",
      avatar: null,
    ));
    check(await show("$noor\n$theo")).equals(plain);
    check(
      t.getRect(find.byType(MentionPill).last).top -
          t.getRect(find.byType(MentionPill).first).bottom,
    ).isGreaterThan(1);
  });

  testWidgets("a name is as large as the text around it", (t) async {
    final List<BodyBlock> blocks = htmlBlocks(
      '<a href="https://matrix.to/#/@noor:x">Noor</a>',
      _style,
      link: _link,
      mentioned: (id) => Typer(userId: id, name: "Noor Vale"),
    )!;
    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(MockLoom()),
        child: MaterialApp(home: Scaffold(body: BodyBlocks(blocks))),
      ),
    );
    final Text name = t.widget<Text>(
      find.descendant(
        of: find.byType(MentionPill),
        matching: find.text("Noor Vale"),
      ),
    );
    check(name.style?.fontSize).equals(_style.fontSize);
  });

  testWidgets("a long name is cut short, never wrapped or overflowed", (
    t,
  ) async {
    final List<BodyBlock> blocks = htmlBlocks(
      '<a href="https://matrix.to/#/@noor:x">Noor</a>',
      _style,
      link: _link,
      mentioned: (id) => Typer(userId: id, name: "Noor Vale of the long " * 4),
    )!;
    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(MockLoom()),
        child: MaterialApp(home: Scaffold(body: BodyBlocks(blocks))),
      ),
    );
    check(t.getSize(find.byType(MentionPill)).width).isLessThan(240);
    check(t.takeException()).isNull();
  });

  test("the picker offers the whole room for a matching query", () {
    check(roomMentionMatches("")).isTrue();
    check(roomMentionMatches("ro")).isTrue();
    check(roomMentionMatches("Every")).isTrue();
    check(roomMentionMatches("noor")).isFalse();
  });

  test("a picked room goes out as the link the core reads as @room", () {
    final draft = MentionController(pill: (_) => const SizedBox());
    addTearDown(draft.dispose);
    final String room = draft.add((
      userId: roomMention,
      label: "room",
      avatar: null,
    ));
    check(draft.toMarkdown("$room lunch?"))
        .equals("[room](https://matrix.to/#/@room) lunch?");
  });

  testWidgets("the bubble of a message that calls on you is tinted", (t) async {
    late ColorScheme colors;
    Widget bubble({required bool mention, bool own = false}) => Builder(
      builder: (c) {
        colors = Theme.of(c).colorScheme;
        return messageBubble(
          c,
          corners: BorderRadius.circular(20),
          maxWidth: 300,
          own: own,
          mention: mention,
          child: const Text("lunch?"),
        );
      },
    );
    Color? fill() =>
        (t.widget<Container>(find.byType(Container)).decoration!
                as BoxDecoration)
            .color;
    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(MockLoom()),
        child: MaterialApp(home: bubble(mention: true)),
      ),
    );
    check(fill()).equals(mentionFill(colors));
    check(fill()).not((it) => it.equals(colors.surfaceContainerHigh));
    final Size tinted = t.getSize(find.byType(Container));
    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(MockLoom()),
        child: MaterialApp(home: bubble(mention: false)),
      ),
    );
    check(fill()).equals(colors.surfaceContainerHigh);
    // The tint changes nothing about the bubble's size.
    check(t.getSize(find.byType(Container))).equals(tinted);
  });

  testWidgets("held, a message that calls on you lifts as the bubble it was", (
    t,
  ) async {
    final session = MockLoom();
    final String me = session.userId();
    late ColorScheme colors;
    // The timeline's own words for the message, for the lift to match.
    late List<MentionSpan> inTimeline;
    final people = [
      Typer(userId: me, name: "Tavi"),
      const Typer(userId: "@odd:x", name: "Oddny | away"),
    ];
    Typer? known(String id) => people.firstWhere((p) => p.userId == id);
    final html =
        'ask <a href="https://matrix.to/#/$me">you</a> or '
        '<a href="https://matrix.to/#/@odd:x">@odd:x</a>';
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          mentionNamesProvider((session, "!room:x")).overrideWithValue(known),
          accountProvider.overrideWithBuild((_, _) => session),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (c) {
              colors = Theme.of(c).colorScheme;
              inTimeline = _pills(
                htmlBlocks(
                  html,
                  _style,
                  link: _link,
                  me: me,
                  mentioned: known,
                )!,
              );
              return Center(
                child: PlainBubble(
                  "ask you or Oddny",
                  own: false,
                  html: html,
                  room: "!room:x",
                  mention: true,
                  shadow: true,
                ),
              );
            },
          ),
        ),
      ),
    );
    await t.pump();
    final Color? fill =
        (t
                    .widget<Container>(
                      find
                          .descendant(
                            of: find.byType(PlainBubble),
                            matching: find.byType(Container),
                          )
                          .first,
                    )
                    .decoration!
                as BoxDecoration)
            .color;
    check(fill).equals(mentionFill(colors));
    final List<MentionPill> pills = t
        .widgetList<MentionPill>(find.byType(MentionPill))
        .toList();
    // The same names and the same marked pill as in the timeline, so the
    // line wraps where it did.
    check(pills.map((p) => p.label)).deepEquals(inTimeline.map((p) => p.label));
    check(pills.map((p) => p.label)).deepEquals(["Tavi", "Oddny"]);
    check(pills.map((p) => p.me)).deepEquals([true, false]);
    check(t.takeException()).isNull();
  });
}
