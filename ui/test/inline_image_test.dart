import "dart:async";
import "dart:convert";

import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart" hide expect;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/body_blocks.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/expandable_body.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/html_body.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/inline_image.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:material_ui/material_ui.dart";

const _style = TextStyle(fontSize: 16, height: 21 / 16);
const _link = Color(0xff0000ff);
const _parrot = '{"url":"mxc://example.test/parrot"}';

/// Serves one pixel for the parrot emoji, fails every other inline image,
/// and counts what was asked for.
class _Emoji extends MockLoom {
  final asked = <String>[];
  @override
  Future<List<int>> mediaBytes({
    required String source,
    int? width,
    int? height,
    Completer<void>? cancellation,
  }) async {
    asked.add(source);
    if (source != _parrot) throw StateError("no such media");
    return base64Decode(
      "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=",
    );
  }
}

List<InlineImageSpan> _images(InlineSpan span) {
  final out = <InlineImageSpan>[];
  span.visitChildren((s) {
    if (s is InlineImageSpan) out.add(s);
    return true;
  });
  return out;
}

void main() {
  test("only a whole mxc address is a source", () {
    check(inlineImageSource("mxc://example.test/parrot")).equals(_parrot);
    check(inlineImageSource("https://example.test/parrot.png")).isNull();
    check(inlineImageSource("mxc://example.test")).isNull();
    check(inlineImageSource("mxc://example.test/a/b")).isNull();
    check(inlineImageSource("mxc:///parrot")).isNull();
    check(inlineImageSource(null)).isNull();
  });

  test(
    "an emoji is a line tall; a picture stays small and keeps its shape",
    () {
      Size size({bool emoticon = false, double? w, double? h}) =>
          inlineImageSize(line: 21, emoticon: emoticon, width: w, height: h);
      check(size()).equals(const Size(21, 21));
      check(size(emoticon: true, w: 32, h: 32)).equals(const Size(21, 21));
      check(size(emoticon: true, w: 64, h: 32)).equals(const Size(42, 21));
      // A banner sent as an emoji can't stretch the line.
      check(size(emoticon: true, w: 900, h: 30)).equals(const Size(63, 21));
      check(size(w: 480, h: 480)).equals(const Size(120, 120));
      check(size(w: 960, h: 240)).equals(const Size(240, 60));
      check(size(w: 60, h: 40)).equals(const Size(60, 40));
      check(size(w: 0, h: 40)).equals(const Size(21, 21));
    },
  );

  test("an mxc image in a message is drawn in the line", () {
    final s = _Emoji();
    final TextSpan span = htmlBlocks(
      'Nice <img data-mx-emoticon src="mxc://example.test/parrot" '
      'alt=":parrot:" title=":parrot:" height="32"> one',
      _style,
      link: _link,
      session: s,
    )!.single.span;
    final InlineImageSpan image = _images(span).single;
    check(image.source).equals(_parrot);
    check(image.alt).equals(":parrot:");
    check(image.size).equals(const Size(21, 21));
    check(span.toPlainText(includePlaceholders: false)).equals("Nice  one");
  });

  test("alt text stands in for what can't or shouldn't be drawn", () {
    final s = _Emoji();
    String? text(String html, {bool session = true}) => htmlBlocks(
      html,
      _style,
      link: _link,
      session: session ? s : null,
    )?.single.span.toPlainText();
    // No session to fetch with.
    check(
      text(
        '<img src="mxc://example.test/parrot" alt=":parrot:">',
        session: false,
      ),
    ).equals(":parrot:");
    // Never a web address: that would tell its server who read the message.
    check(text('<img src="https://example.test/a.png" alt="chart">'))
        .equals("chart");
    // A blocked spoiler keeps its picture hidden as blocked words.
    check(
      text(
        '<span data-mx-spoiler=""><img src="mxc://example.test/parrot" '
        'alt="the twist"></span>',
      ),
    ).equals("the twist");
    check(s.asked).isEmpty();
  });

  testWidgets("holds its space, then shows the image; a failed one stays a "
      "quiet block", (t) async {
    final s = _Emoji();
    final List<BodyBlock> blocks = htmlBlocks(
      'Look <img data-mx-emoticon src="mxc://example.test/parrot" '
      'alt=":parrot:"> and '
      '<img src="mxc://example.test/gone" alt="a lost chart" width="480" '
      'height="480">',
      _style,
      link: _link,
      session: s,
    )!;
    await t.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Center(
            child: DefaultTextStyle(
              style: _style,
              child: SizedBox(width: 300, child: ExpandableBody(blocks)),
            ),
          ),
        ),
      ),
    );
    final Size before = t.getSize(find.byType(ExpandableBody));
    final List<Size?> sizes = [
      for (final e in find.byType(InlineImage).evaluate()) e.size,
    ];
    check(sizes).deepEquals([const Size(21, 21), const Size(120, 120)]);
    check(find.byType(Image)).findsNothing();
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pumpAndSettle();
    check(find.byType(Image)).findsOne();
    check(find.bySemanticsLabel(":parrot:")).findsOne();
    check(find.bySemanticsLabel("a lost chart")).findsOne();
    // Nothing moved when they arrived.
    check(t.getSize(find.byType(ExpandableBody))).equals(before);
    check(s.asked)
        .unorderedEquals([_parrot, '{"url":"mxc://example.test/gone"}']);
    check(t.takeException()).isNull();
  });
}
