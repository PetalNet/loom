import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/rendering.dart" show RenderParagraph;
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline.dart";
import "package:loom_ui_shell/src/features/conversation/domain/room_events.dart";
import "package:loom_ui_shell/src/features/conversation/domain/sender_label.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/people/domain/app_profile.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

/// A message as the core sends it; [kind] says emote or notice (#233).
TimelineEntry _entry(
  String id,
  String kind,
  String body, {
  String? name = "Noor",
  String sender = "@noor:x",
  String? html,
}) => TimelineEntry(
  id: id,
  sender: sender,
  senderName: name,
  body: body,
  html: html,
  ts: BigInt.from(1741003200000),
  isOwn: false,
  kind: kind,
  edited: false,
  eventId: "\$$id",
  reactions: {},
  myReactions: [],
  reactionStates: {},
  reactionBridge: {},
  tapbacks: {},
  readBy: [],
  readReceipts: [],
);

void main() {
  test("an emote reads as one line with its sender", () {
    final List<Event> events = RoomEvents("@me:x", "!room:x")([
      _entry("a", "emote", "waves"),
      _entry("b", "emote", "shrugs", name: null, sender: "@tavi:x"),
      _entry("c", "text", "waves"),
      _entry("d", "notice", "Build 12 passed"),
    ]);
    check(
      events.map((e) => e.body),
    ).deepEquals(["* Noor waves", "* tavi shrugs", "waves", "Build 12 passed"]);
    // Still messages: they can be replied to and reacted to.
    check(events.map((e) => e.delivery))
        .every((d) => d.equals(Delivery.received));
    check(events.map((e) => e.kind))
        .deepEquals(["emote", "emote", "text", "notice"]);
  });

  test("an emote's formatted body gets the same lead", () {
    final List<Event> events = RoomEvents("@me:x", "!room:x")([
      _entry("a", "emote", "waves", html: "<em>waves</em>"),
      _entry("b", "emote", "waves", html: "<p>waves</p><p>twice</p>"),
      _entry("c", "emote", "waves", name: "A <b> & co", html: "waves"),
      _entry("d", "text", "waves", html: "<em>waves</em>"),
    ]);
    check(events.map((e) => e.html)).deepEquals([
      "* Noor <em>waves</em>",
      "<p>* Noor waves</p><p>twice</p>",
      "* A &lt;b&gt; &amp; co waves",
      "<em>waves</em>",
    ]);
    check(emoteHtml("Noor", "waves")).equals("* Noor waves");
  });

  test("an emote names a saved contact as the rest of the chat does", () {
    final profiles = Profiles(
      {"@noor:x": (contactId: "c1", name: "Aunt <N>", avatar: null)}.lock,
    );
    final List<Event> events = RoomEvents("@me:x", "!room:x")([
      _entry("a", "emote", "waves", name: "Noor A (Chat)"),
      _entry(
        "b",
        "emote",
        "waves",
        name: "Noor A (Chat)",
        html: "<p><em>waves</em></p><p>twice</p>",
      ),
      _entry("c", "emote", "waves", html: "<em>waves</em>"),
      // Not an emote: only words that look like one.
      _entry("d", "text", "* Noor waves"),
      _entry("e", "emote", "shrugs", name: null, sender: "@tavi:x"),
    ]).map(profiles.event).toList();
    check(events.map((e) => e.senderName))
        .deepEquals(["Aunt <N>", "Aunt <N>", "Aunt <N>", "Aunt <N>", null]);
    check(events.map((e) => e.body)).deepEquals([
      "* Aunt <N> waves",
      "* Aunt <N> waves",
      "* Aunt <N> waves",
      "* Noor waves",
      "* tavi shrugs",
    ]);
    check(events.map((e) => e.html)).deepEquals([
      null,
      "<p>* Aunt &lt;N&gt; <em>waves</em></p><p>twice</p>",
      "* Aunt &lt;N&gt; <em>waves</em>",
      null,
      null,
    ]);
  });

  testWidgets("an emote is in italics and a notice is muted", (t) async {
    await t.binding.setSurfaceSize(const Size(420, 1200));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final session = MockLoom();
    final Contact person = session.book.contacts.firstWhere(
      (p) => p.id == "ines",
    );
    final String room = person.routes.first.roomId;
    final List<Event> events = RoomEvents("@me:x", room)([
      _entry("a", "text", "Plain words"),
      _entry("b", "emote", "waves"),
      _entry("c", "notice", "Build 12 passed"),
    ]);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: ProviderContainer.test(
          overrides: [
            ...previewOverrides(session),
            mergedConversationProvider(
              session,
              person.id,
            ).overrideWith((ref) => AsyncData(events.toIList())),
          ],
        ),
        child: MaterialApp(
          home: Conversation(
            session: session,
            person: person,
            initialRoom: room,
          ),
        ),
      ),
    );
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    TextStyle styleOf(String body) {
      final Finder found = find.textContaining(body, findRichText: true);
      check(because: body, found.evaluate()).isNotEmpty();
      final InlineSpan span = t.renderObject<RenderParagraph>(found.first).text;
      TextStyle? style;
      span.visitChildren((s) {
        if (s is TextSpan && (s.text ?? "").contains(body)) {
          style = s.style;
          return false;
        }
        return true;
      });
      return (span.style ?? const TextStyle()).merge(style);
    }

    final ColorScheme scheme = Theme.of(t.element(find.byType(Conversation)))
        .colorScheme;
    final TextStyle plainStyle = styleOf("Plain words");
    final TextStyle emote = styleOf("* Noor waves");
    final TextStyle notice = styleOf("Build 12 passed");
    check(plainStyle.fontStyle).not((s) => s.equals(FontStyle.italic));
    check(plainStyle.color).equals(scheme.onSurface);
    check(emote.fontStyle).equals(FontStyle.italic);
    check(emote.color).equals(scheme.onSurface);
    check(notice.fontStyle).not((s) => s.equals(FontStyle.italic));
    check(notice.color).equals(scheme.onSurfaceVariant);
  });
}
