import "package:checks/checks.dart";
import "package:flutter/gestures.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/body_blocks.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/chat_visuals.dart"
    show mentionFill;
import "package:loom_ui_shell/src/features/conversation/presentation/html_body.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_menu.dart"
    show PlainBubble;
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:material_ui/material_ui.dart";

const _style = TextStyle(fontSize: 15, color: Color(0xff000000));
const _link = Color(0xff0000ff);

List<BodyBlock> _blocks(String html) => htmlBlocks(
  html,
  _style,
  link: _link,
  recognizerFor: (_) => TapGestureRecognizer(),
)!;

/// The text of [html] that needs no quote or list around it.
TextSpan _span(String html) => _blocks(html).single.span;

/// Each block as its blank lines above, quote bars and markers, and text.
List<String> _drawn(String html) => [
  for (final b in _blocks(html))
    "${"\n" * b.gap}${[for (final f in b.frames) switch (f) {
        QuoteFrame() => "| ",
        ListItemFrame(:final marker) => "$marker ",
      }].join()}${b.span.toPlainText()}",
];

/// The leaf span whose text is exactly [text], with the styles of every span
/// above it merged in.
(TextStyle, GestureRecognizer?) _leaf(InlineSpan root, String text) {
  (TextStyle, GestureRecognizer?)? found;
  void walk(InlineSpan s, TextStyle st) {
    if (s is! TextSpan) return;
    final TextStyle here = st.merge(s.style);
    if (s.text == text) found = (here, s.recognizer);
    for (final InlineSpan c in s.children ?? const <InlineSpan>[]) {
      walk(c, here);
    }
  }

  walk(root, const TextStyle());
  return found ?? (throw StateError("no span reads '$text'"));
}

void main() {
  test("Element's Markdown output reads as written, with its blocks", () {
    // What `text_markdown` sends for "Hi **there**\n\n- a\n- b\n\n> q".
    const html =
        "<p>Hi <strong>there</strong></p>\n<ul>\n<li>a</li>\n<li>b</li>\n</ul>\n"
        "<blockquote>\n<p>q</p>\n</blockquote>\n";
    check(_drawn(html)).deepEquals(["Hi there", "\n• a", "• b", "\n| q"]);
    final TextSpan span = _blocks(html).first.span;
    check(_leaf(span, "there").$1.fontWeight).equals(FontWeight.w700);
    check(_leaf(span, "Hi ").$1.fontWeight).isNull();
  });

  test("code keeps its lines and blank lines in the mono face", () {
    final TextSpan span = _span(
      "<pre><code>x = 1\n\n  y\n</code></pre><p>after</p>",
    );
    check(span.toPlainText()).equals("x = 1\n\n  y\n\nafter");
    check(_leaf(span, "  y").$1.fontFamily).equals(monoFamily);
    check(_leaf(span, "after").$1.fontFamily).isNull();
    final TextSpan inline = _span("run <code>ls  -a</code> now");
    check(inline.toPlainText()).equals("run ls -a now");
    check(_leaf(inline, "ls -a").$1.fontFamily).equals(monoFamily);
  });

  test("breaks, numbering and spacing follow the HTML", () {
    check(_span("a<br><br>b").toPlainText()).equals("a\n\nb");
    check(_span("a<br>b").toPlainText()).equals("a\nb");
    check(_span("<p>one\n   two</p>").toPlainText()).equals("one two");
    check(_drawn('<ol start="3"><li>x</li><li>y<ul><li>z</li></ul></li></ol>'))
        .deepEquals(["3. x", "4. y", "4. • z"]);
    check(_span("<del>old</del> <em>new</em>").toPlainText()).equals("old new");
  });

  test("only web links are tappable; their text is not linked twice", () {
    final TextSpan span = _span(
      '<a href="https://example.org/a">the site</a> and '
      '<a href="javascript:alert(1)">bad</a>',
    );
    check(span.toPlainText()).equals("the site and bad");
    final (TextStyle site, GestureRecognizer? tap) = _leaf(span, "the site");
    check(tap).isNotNull();
    check(site.color).equals(_link);
    check(_leaf(span, "bad").$2).isNull();
  });

  test("nothing to show gives null, so the plain body is drawn", () {
    check(htmlBlocks("<mx-reply><a>quote</a></mx-reply> ", _style, link: _link))
        .isNull();
  });

  test("spoilers stay blocked out until revealed, then read normally", () {
    final tap = TapGestureRecognizer();
    const html = 'Ending: <span data-mx-spoiler="">he lives</span>.';
    final TextSpan hidden = htmlBlocks(
      html,
      _style,
      link: _link,
      onSpoiler: tap,
    )!.single.span;
    check(hidden.toPlainText()).equals("Ending: he lives.");
    final (TextStyle style, GestureRecognizer? recognizer) = _leaf(
      hidden,
      "he lives",
    );
    check(style.color!.a).equals(0);
    check(recognizer).identicalTo(tap);
    check(_leaf(hidden, "Ending: ").$1.color).equals(_style.color);
    final TextSpan shown = htmlBlocks(
      html,
      _style,
      link: _link,
      revealSpoilers: true,
    )!.single.span;
    final (TextStyle open, GestureRecognizer? none) = _leaf(shown, "he lives");
    check(open.color).equals(_style.color);
    check(none).isNull();
    tap.dispose();
  });

  test("one quote holds its paragraphs and list", () {
    final List<BodyBlock> blocks = _blocks(
      "<blockquote>a<br><br><ul><li>b</li><li>c</li></ul><br>d</blockquote>"
      "<blockquote>e</blockquote>",
    );
    check(blocks.map((b) => b.gap)).deepEquals([0, 1, 0, 1, 1]);
    final List<BodyFrame> quotes = [for (final b in blocks) b.frames.first];
    check(quotes.take(4).toSet().length).equals(1);
    check(quotes.last).not((it) => it.identicalTo(quotes.first));
  });

  test("Markdown a network left as typed is formatted, around its tags", () {
    // Slack's bridge: code and bare addresses are tags, the rest is text.
    const site = "https://x.org/c";
    final TextSpan span = _span(
      "**CI:** [<code>360f9be</code>](<a href='$site'>$site</a>) is on. "
      "**Stuck at <code>0.1</code>.** "
      "[Its run](https://x.org/r) (see [1])",
    );
    check(span.toPlainText())
        .equals("CI: 360f9be is on. Stuck at 0.1. Its run (see [1])");
    check(_leaf(span, "CI:").$1.fontWeight).equals(FontWeight.w700);
    check(_leaf(span, "0.1").$1.fontWeight).equals(FontWeight.w700);
    check(_leaf(span, "360f9be").$2).isNotNull();
    check(_leaf(span, "Its run").$2).isNotNull();
  });

  test("asterisks and brackets that are not Markdown stay", () {
    for (final text in [
      "2**3 and 4**5",
      "a ** b ** c",
      "src/**/a and lib/**/b",
      "f***** that",
      "**one",
      "[x](y) [z]( )",
    ]) {
      check(_span("<u>.</u>$text").toPlainText()).equals(".$text");
    }
    check(_span("<code>**a** [b]</code>").toPlainText()).equals("**a** [b]");
    check(_span("**a<br>b**").toPlainText()).equals("**a\nb**");
  });

  testWidgets("copying a selection keeps markers and lines", (t) async {
    String? copied;
    await t.pumpWidget(
      MaterialApp(
        home: SelectionArea(
          onSelectionChanged: (s) => copied = s?.plainText,
          child: BodyBlocks(
            _blocks("<p>a</p><ul><li>b</li><li>c</li></ul><p>d</p>"),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    t.state<SelectableRegionState>(find.byType(SelectableRegion)).selectAll();
    await t.pump();
    check(copied).equals("a\n• b\n• c\nd");
  });

  /// The colours [text] is drawn in, in a bubble of [fill] whose own ink is
  /// [ink].
  TextStyle drawn(
    String html,
    String text, {
    Color fill = const Color(0xffffffff),
    Color ink = const Color(0xff000000),
    bool spoilers = false,
  }) => _leaf(
    htmlBlocks(
      html,
      TextStyle(fontSize: 15, color: ink),
      link: _link,
      fill: fill,
      revealSpoilers: spoilers,
      recognizerFor: (_) => TapGestureRecognizer(),
    )!.single.span,
    text,
  ).$1;

  test("a sender's colours are taken only as #rrggbb (#260)", () {
    const red = Color(0xffaa0000);
    check(drawn('<span data-mx-color="#aa0000">a</span>', "a").color)
        .equals(red);
    check(drawn('<font color="#AA0000">a</font>', "a").color).equals(red);
    check(drawn('<font data-mx-color="#aa0000">a</font>', "a").color)
        .equals(red);
    final TextStyle on = drawn(
      '<span data-mx-bg-color="#ffee00">a</span>',
      "a",
    );
    check(on.backgroundColor).equals(const Color(0xffffee00));
    check(on.color).equals(const Color(0xff000000));
    for (final bad in [
      "red",
      "#a00",
      "#aa0000ff",
      "aa0000",
      " #aa0000",
      "#aa00zz",
      "rgb(170,0,0)",
      "#aa0000;",
    ]) {
      final TextStyle st = drawn(
        '<font color="$bad" data-mx-color="$bad" '
            'data-mx-bg-color="$bad">a</font>',
        "a",
      );
      check(because: bad, st.color).equals(const Color(0xff000000));
      check(because: bad, st.backgroundColor).isNull();
    }
    // Only where the spec has them.
    check(drawn('<b data-mx-color="#aa0000">a</b>', "a").color)
        .equals(const Color(0xff000000));
  });

  test("a hidden spoiler hides whatever its colours", () {
    const both = 'data-mx-color="#aa0000" data-mx-bg-color="#ffffff"';
    for (final html in [
      "<span data-mx-spoiler $both>a</span>",
      '<span data-mx-spoiler><font color="#aa0000">a</font></span>',
      '<font color="#aa0000"><span data-mx-spoiler>a</span></font>',
    ]) {
      final TextStyle st = drawn(html, "a");
      check(because: html, st.color).equals(const Color(0x00000000));
      check(
        because: html,
        st.backgroundColor,
      ).equals(const Color(0xff000000).withValues(alpha: .85));
    }
  });

  for (final Brightness look in Brightness.values) {
    testWidgets("coloured text can be read in every bubble, ${look.name}", (
      t,
    ) async {
      final ColorScheme colors = ColorScheme.fromSeed(
        seedColor: const Color(0xff6750a4),
        brightness: look,
      );
      final body = StringBuffer();
      for (final hex in [
        "#ffffff",
        "#000000",
        "#808080",
        "#ffff00",
        "#0000ff",
        "#7f7f00",
      ]) {
        body
          ..write('<font color="$hex">ink$hex</font> ')
          ..write('<span data-mx-bg-color="$hex">on$hex ')
          ..write('<a href="https://x.test">link$hex</a></span> ')
          ..write('<span data-mx-color="$hex" data-mx-bg-color="$hex">')
          ..write("<code>same$hex</code></span> ");
      }
      for (final (bool own, bool mention) in [
        (true, false),
        (false, false),
        (false, true),
      ]) {
        await t.pumpWidget(
          ProviderScope(
            overrides: [...previewOverrides(MockLoom())],
            child: MaterialApp(
              theme: ThemeData(colorScheme: colors),
              home: SingleChildScrollView(
                child: PlainBubble(
                  "x",
                  own: own,
                  html: "$body",
                  mention: mention,
                ),
              ),
            ),
          ),
        );
        final Color fill = own
            ? colors.primaryContainer
            : mention
            ? mentionFill(colors)
            : colors.surfaceContainerHigh;
        var seen = 0;
        void walk(InlineSpan s, TextStyle above) {
          if (s is! TextSpan) return;
          final TextStyle st = above.merge(s.style);
          final String text = s.text ?? "";
          if (text.contains("#")) {
            seen++;
            final Color ground = st.backgroundColor == null
                ? fill
                : Color.alphaBlend(st.backgroundColor!, fill);
            check(
              because: "$text own $own mention $mention",
              contrastOf(Color.alphaBlend(st.color!, ground), ground),
            ).isGreaterOrEqual(4.5);
          }
          for (final InlineSpan c in s.children ?? const <InlineSpan>[]) {
            walk(c, st);
          }
        }

        for (final RichText r in t.widgetList<RichText>(
          find.byType(RichText),
        )) {
          walk(r.text, const TextStyle());
        }
        check(seen).equals(24);
      }
    });
  }
}
