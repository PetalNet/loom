import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/composer/presentation/mentions.dart";
import "package:loom_ui_shell/src/features/conversation/data/event_cache.dart";
import "package:loom_ui_shell/src/features/conversation/domain/room_events.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/body_blocks.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/chat_visuals.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/html_body.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/inline_image.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/mention_pill.dart";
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
    final events = RoomEvents("@me:x", "!room:x")([
      _entry("a"),
      _entry("b", mentionsMe: true),
    ]);
    check(events.map((e) => e.mentionsMe)).deepEquals([false, true]);
    check(eventFromJson(eventToJson(events.last)).mentionsMe).isTrue();
    // A cache written before mentions were kept reloads without them.
    check(eventFromJson(eventToJson(events.last)..remove("me")).mentionsMe)
        .isFalse();
  });

  test("a link to a person is a pill with their name; yours is marked", () {
    final blocks = htmlBlocks(
      'hi <a href="https://matrix.to/#/@noor:x">Noor Vale</a>, '
      '<a href="https://matrix.to/#/%40me%3Ax">@Tavi</a> and '
      '<a href="https://matrix.to/#/@odd:x">@odd:x</a>, see '
      '<a href="https://matrix.to/#/!room:x">the room</a>',
      _style,
      link: _link,
      me: "@me:x",
      mentioned: (id) => id == "@odd:x"
          ? const Typer(userId: "@odd:x", name: "Oddny | away")
          : null,
    )!;
    final pills = _pills(blocks);
    check(pills.map((p) => p.label)).deepEquals(["Noor Vale", "Tavi", "Oddny"]);
    check(pills.map((p) => p.me)).deepEquals([false, true, false]);
    check(pills.map((p) => p.line)).every((l) => l.equals(21));
    // A link to a room is no mention: it stays words.
    check(blocks.single.span.toPlainText()).contains("the room");
  });

  test("a mention inside a blocked spoiler stays blocked words", () {
    final blocks = htmlBlocks(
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
      final blocks = htmlBlocks(
        'ask <a href="https://matrix.to/#/@noor:x">Noor Vale</a> first',
        _style,
        link: _link,
      )!;
      late TextStyle around;
      await t.pumpWidget(
        MaterialApp(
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
      );
      final measured = inlineImageDimensions(
        blocks.single.span,
        TextScaler.linear(scale),
        around: around,
      ).single.size;
      check(t.getSize(find.byType(MentionPill))).equals(measured);
      check(measured.height).equals(21 * scale);
      check(t.takeException()).isNull();
    }
  });

  testWidgets("a long name is cut short, never wrapped or overflowed", (
    t,
  ) async {
    final blocks = htmlBlocks(
      '<a href="https://matrix.to/#/@noor:x">${"Noor Vale of the long " * 4}'
      "</a>",
      _style,
      link: _link,
    )!;
    await t.pumpWidget(MaterialApp(home: Scaffold(body: BodyBlocks(blocks))));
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
    final room = draft.add((userId: roomMention, label: "room", avatar: null));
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
    await t.pumpWidget(MaterialApp(home: bubble(mention: true)));
    check(fill()).equals(mentionFill(colors));
    check(fill()).not((it) => it.equals(colors.surfaceContainerHigh));
    final tinted = t.getSize(find.byType(Container));
    await t.pumpWidget(MaterialApp(home: bubble(mention: false)));
    check(fill()).equals(colors.surfaceContainerHigh);
    // The tint changes nothing about the bubble's size.
    check(t.getSize(find.byType(Container))).equals(tinted);
  });
}
