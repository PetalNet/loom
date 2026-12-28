// A message's HTML `formatted_body` (#29), drawn as text in Loom's own type.
// The core hands over HTML the SDK has already sanitized to the Matrix spec's
// tags; this draws that subset: bold, italic, underline, strikethrough,
// inline and block code, links, quotes, lists, headings, rules, breaks and
// inline images (custom emoji).
// Text stays in one span tree until a quote or list item changes its indent,
// which starts a new block.
import "dart:math";

import "package:flutter/foundation.dart" show listEquals;
import "package:flutter/gestures.dart";
import "package:html/dom.dart" as dom;
import "package:html/parser.dart" show parseFragment;
import "package:material_ui/material_ui.dart";

import "../../../app/cursors.dart";
import "../../composer/presentation/mentions.dart";
import "../../people/domain/app_profile.dart";
import "../../session/domain/session.dart";
import "body_blocks.dart";
import "body_text.dart";
import "inline_image.dart";
import "mention_pill.dart";

const monoFamily = "IBM Plex Mono";

/// [html] as blocks in [style], or null when it has no text to show. Text
/// outside links goes through [bodySpan], so bare addresses still link and
/// mathematical letters keep their weight and slant.
///
/// Spoilers are blocked out until [revealSpoilers]; [onSpoiler] is the tap
/// on a blocked spoiler that should reveal them.
///
/// `<img>` Matrix media (custom emoji) is drawn in the line; for any other
/// address its alt text stands in.
///
/// A matrix.to link to a person is a mention, drawn as a pill (#239): filled
/// when it names [me], and with the name and face [mentioned] gives them.
/// The link's own words are the sender's and may name someone else, so they
/// are never shown: while [mentioned] has no answer the pill has the Matrix
/// ID, in the space those words would take, which is nearly always the
/// space the name then needs.
///
/// Colours the sender gave text (#260) are drawn on [fill], the bubble's own
/// colour, and are changed as far as it takes to read them there. Without a
/// [fill] they are left out.
List<BodyBlock>? htmlBlocks(
  String html,
  TextStyle style, {
  required Color link,
  TapGestureRecognizer Function(Uri)? recognizerFor,
  bool revealSpoilers = false,
  GestureRecognizer? onSpoiler,
  String? me,
  Typer? Function(String userId)? mentioned,
  Color? fill,
}) {
  final dom.DocumentFragment fragment = parseFragment(html);
  _resolveMarkdown(fragment);
  final w = _Writer(
    style,
    link,
    recognizerFor,
    revealSpoilers,
    onSpoiler,
    me,
    mentioned,
    fill,
  )..children(fragment, const TextStyle());
  return w.blocks.isEmpty ? null : w.blocks;
}

final _rgb = RegExp(r"^#[0-9a-fA-F]{6}$");

/// The colour of [value] when it is written `#rrggbb`, as the spec has it.
Color? _colour(String? value) => value != null && _rgb.hasMatch(value)
    ? Color(0xff000000 | int.parse(value.substring(1), radix: 16))
    : null;

/// How far two solid colours are apart, by WCAG: 1 for none, 21 at most.
double contrastOf(Color a, Color b) {
  final double x = a.computeLuminance() + .05;
  final double y = b.computeLuminance() + .05;
  return x > y ? x / y : y / x;
}

/// [ink], or as little changed towards black or white as lets text in it be
/// read on [ground].
Color _readable(Color ink, Color ground) {
  final Color seen = Color.alphaBlend(ink, ground);
  // WCAG's least for text of this size.
  if (contrastOf(seen, ground) >= 4.5) return ink;
  const white = Color(0xffffffff);
  const black = Color(0xff000000);
  final end = contrastOf(white, ground) > contrastOf(black, ground)
      ? white
      : black;
  for (var part = .1; part < 1; part += .1) {
    final Color mixed = Color.lerp(seen, end, part)!;
    if (contrastOf(mixed, ground) >= 4.5) return mixed;
  }
  return end;
}

/// The Markdown marks [_resolveMarkdown] reads. A longer row of asterisks is
/// a divider or a censored word, not bold.
final _mark = RegExp(r"(?<!\*)\*\*(?!\*)|\[|\]\(|\)");
final _webAddress = RegExp(r"^https?://\S+$", caseSensitive: false);

/// Whether [char] beside asterisks makes them part of a word or path glob.
bool _inWord(String char) =>
    RegExp(r"[\p{L}\p{N}/]", unicode: true).hasMatch(char);

/// Turns `**bold**` and `[label](url)` left as typed into elements. Some
/// networks format code, lists and quotes but not these, and their bridges
/// put tags inside them: `[<code>a1b2</code>](<a href="…">…</a>)`.
void _resolveMarkdown(dom.Node parent) {
  final line = <dom.Node>[];
  final out = <dom.Node>[];
  void endLine() {
    out.addAll(_bold(_links(line)));
    line.clear();
  }

  for (final dom.Node n in parent.nodes.toList()) {
    if (n is dom.Text) {
      n.text.splitMapJoin(
        _mark,
        onMatch: (m) {
          line.add(dom.Text(m[0]));
          return "";
        },
        onNonMatch: (s) {
          if (s.isNotEmpty) line.add(dom.Text(s));
          return "";
        },
      );
      continue;
    }
    if (n is! dom.Element) continue;
    if (!const {"code", "pre", "a"}.contains(n.localName)) _resolveMarkdown(n);
    if (_inline.contains(n.localName)) {
      line.add(n);
    } else {
      endLine();
      out.add(n);
    }
  }
  endLine();
  parent.nodes
    ..clear()
    ..addAll(_merged(out));
}

const _inline = {
  "a", "b", "strong", "i", "em", "u", "ins", "del", "s", "strike", //
  "code", "span", "font", "sub", "sup", "cite", "img",
};

bool _isMark(dom.Node n, String mark) => n is dom.Text && n.data == mark;

List<dom.Node> _links(List<dom.Node> line) {
  final out = <dom.Node>[];
  for (var i = 0; i < line.length; i++) {
    if (_isMark(line[i], "](") &&
        i + 2 < line.length &&
        _isMark(line[i + 2], ")")) {
      final dom.Node target = line[i + 1];
      final String? href = switch (target) {
        dom.Element(localName: "a") => target.attributes["href"],
        dom.Text(:final data) when _webAddress.hasMatch(data) => data,
        _ => null,
      };
      final int open = out.lastIndexWhere((n) => _isMark(n, "["));
      final List<dom.Node> label = open < 0
          ? const <dom.Node>[]
          : out.sublist(open + 1);
      if (href != null &&
          label.isNotEmpty &&
          !label.any((n) => n is dom.Element && n.localName == "a")) {
        out
          ..length = open
          ..add(
            dom.Element.tag("a")
              ..attributes["href"] = href
              ..nodes.addAll(label),
          );
        i += 2;
        continue;
      }
    }
    out.add(line[i]);
  }
  return out;
}

List<dom.Node> _bold(List<dom.Node> line) {
  final out = <dom.Node>[];
  int? open;
  for (final (i, n) in line.indexed) {
    if (_isMark(n, "**")) {
      final String before = i == 0 ? "" : line[i - 1].text ?? "";
      final String after = i + 1 == line.length ? "" : line[i + 1].text ?? "";
      final String last = before.isEmpty
          ? " "
          : before.substring(before.length - 1);
      final String next = after.isEmpty ? " " : after.substring(0, 1);
      if (open != null && last.trim().isNotEmpty && !_inWord(next)) {
        final List<dom.Node> words = out.sublist(open + 1);
        out
          ..length = open
          ..add(dom.Element.tag("strong")..nodes.addAll(words));
        open = null;
        continue;
      }
      if (open == null && next.trim().isNotEmpty && !_inWord(last)) {
        open = out.length;
      }
    }
    out.add(n);
  }
  return out;
}

/// [nodes] with neighbouring texts joined, so an address or link that the
/// marks split reaches [bodySpan] whole.
List<dom.Node> _merged(List<dom.Node> nodes) {
  final out = <dom.Node>[];
  for (final n in nodes) {
    if (n is dom.Element && const {"a", "strong"}.contains(n.localName)) {
      final List<dom.Node> inner = _merged(n.nodes.toList());
      n.nodes
        ..clear()
        ..addAll(inner);
    }
    final dom.Node? last = out.lastOrNull;
    if (n is dom.Text && last is dom.Text) {
      last.data += n.data;
    } else {
      out.add(n);
    }
  }
  return out;
}

class _Writer {
  new(
    this.base,
    this.link,
    this.recognizerFor,
    this.revealSpoilers,
    this.onSpoiler,
    this.me,
    this.mentioned,
    this.fill,
  );
  final Color? fill;

  /// Inside text the sender gave a colour or a background.
  bool _coloured = false;
  final String? me;
  final Typer? Function(String userId)? mentioned;
  final TextStyle base;
  final Color link;
  final TapGestureRecognizer Function(Uri)? recognizerFor;
  final bool revealSpoilers;
  final GestureRecognizer? onSpoiler;

  /// The elements whose colours are in their text's style already.
  final _dyed = <dom.Element>{};

  /// Inside a spoiler that is still blocked out.
  bool _hidden = false;
  final blocks = <BodyBlock>[];

  /// The last block's spans.
  var _out = <InlineSpan>[];

  /// The quotes and list items around the next text, outermost first.
  final _frames = <BodyFrame>[];

  /// Line breaks owed before the next text, so blocks never leave a
  /// leading or trailing blank line: the ones written, or a block's margin
  /// when that is more.
  int _breaks = 0;
  int _margin = 0;
  int get _owed => max(_breaks, _margin);
  bool _lineStart = true;
  bool _space = false;
  bool _pre = false;
  Uri? _href;

  /// null for a bulleted list, else the next number.
  final _lists = <({int? next, int chars})>[];

  Color get _ink => base.color ?? link;

  void children(dom.Node n, TextStyle st) {
    for (final dom.Node c in n.nodes) {
      node(c, st);
    }
  }

  void _block(int lines) {
    if (blocks.isEmpty) return;
    _breaks = max(_breaks, 1);
    _margin = max(_margin, lines);
  }

  void _break() {
    if (blocks.isNotEmpty) _breaks++;
  }

  /// Blank line between blocks, a plain break inside lists.
  int get _gap => _lists.isEmpty ? 2 : 1;

  /// Pays the owed line breaks, in a new block when the text's quotes or
  /// list item changed.
  void _open() {
    if (blocks.isEmpty || !listEquals(blocks.last.frames, _frames)) {
      _out = [];
      blocks.add(
        BodyBlock(
          TextSpan(style: base, children: _out),
          frames: [..._frames],
          gap: max(0, _owed - 1),
        ),
      );
    } else if (_owed > 0) {
      _out.add(TextSpan(text: "\n" * _owed));
    }
    _breaks = _margin = 0;
    _lineStart = false;
  }

  void _raw(String s, TextStyle st) {
    _open();
    _out.add(TextSpan(text: s, style: _read(st)));
  }

  /// What is behind text in [st].
  Color _ground(TextStyle st) => switch (st.backgroundColor) {
    null => fill!,
    final Color over => Color.alphaBlend(over, fill!),
  };

  /// [st], in ink that can be read where the sender chose colours. A blocked
  /// spoiler is meant not to be.
  TextStyle _read(TextStyle st) => !_coloured || _hidden
      ? st
      : st.copyWith(color: _readable(st.color ?? _ink, _ground(st)));

  void _text(String text, TextStyle st) {
    if (_pre) {
      final List<String> lines = text.split("\n");
      for (var i = 0; i < lines.length; i++) {
        if (i > 0) _break();
        if (lines[i].isNotEmpty) _raw(lines[i], st);
      }
      return;
    }
    String s = text.replaceAll(RegExp(r"\s+"), " ");
    if ((_lineStart || _owed > 0 || _space) && s.startsWith(" ")) {
      s = s.substring(1);
    }
    if (s.isEmpty) return;
    _open();
    final Uri? href = _href;
    final Color links = _coloured && !_hidden
        ? _readable(link, _ground(st))
        : link;
    if (_hidden) {
      // A solid block in the text's own colour; the words stay in the span
      // for layout but can't be read until the message is tapped.
      _out.add(
        TextSpan(
          text: s,
          style: st.merge(
            TextStyle(
              color: const Color(0x00000000),
              backgroundColor: _ink.withValues(alpha: .85),
              decoration: TextDecoration.none,
            ),
          ),
          recognizer: onSpoiler,
        ),
      );
    } else if (href == null) {
      _out.add(
        bodySpan(s, _read(st), link: links, recognizerFor: recognizerFor),
      );
    } else {
      final TapGestureRecognizer? tap = href.host.isNotEmpty
          ? recognizerFor?.call(href)
          : null;
      _out.add(
        TextSpan(
          text: s,
          style: st.merge(
            TextStyle(
              color: links,
              decoration: tap != null ? TextDecoration.underline : null,
              decorationColor: links,
            ),
          ),
          recognizer: tap,
          mouseCursor: tap != null ? linkCursor : null,
        ),
      );
    }
    _space = s.endsWith(" ");
  }

  void node(dom.Node n, TextStyle st) {
    if (n is dom.Text) return _text(n.text, st);
    if (n is! dom.Element) return;
    final String? tag = n.localName;
    if (fill != null &&
        !_dyed.contains(n) &&
        (tag == "span" || tag == "font")) {
      final Color? ink =
          _colour(n.attributes["data-mx-color"]) ??
          (tag == "font" ? _colour(n.attributes["color"]) : null);
      final Color? ground = _colour(n.attributes["data-mx-bg-color"]);
      if (ink != null || ground != null) {
        final bool outer = _coloured;
        _coloured = true;
        _dyed.add(n);
        node(n, st.merge(TextStyle(color: ink, backgroundColor: ground)));
        _coloured = outer;
        return;
      }
    }
    switch (tag) {
      case "mx-reply" || "script" || "style":
        return;
      case "br":
        // Each break counts, so two in a row leave a blank line.
        _break();
        _space = false;
      case "b" || "strong":
        children(n, st.merge(const TextStyle(fontWeight: FontWeight.w700)));
      case "i" || "em" || "cite":
        children(n, st.merge(const TextStyle(fontStyle: FontStyle.italic)));
      case "u" || "ins":
        children(
          n,
          st.merge(const TextStyle(decoration: TextDecoration.underline)),
        );
      case "del" || "s" || "strike":
        children(
          n,
          st.merge(const TextStyle(decoration: TextDecoration.lineThrough)),
        );
      case "code" when !_pre:
        children(n, st.merge(_code));
      case "pre":
        _block(_gap);
        _pre = true;
        children(n, st.merge(_code));
        _pre = false;
        _block(_gap);
      case "a" when !_hidden && mentionedUser(n.attributes["href"]) != null:
        final String user = mentionedUser(n.attributes["href"])!;
        final Typer? who = mentioned?.call(user);
        final String written = n.text.trim().replaceFirst(RegExp("^@"), "");
        final TextStyle around = base.merge(st);
        final double fontSize = around.fontSize ?? 14;
        _open();
        _out.add(
          MentionSpan(
            userId: user,
            label: who == null ? user : mentionLabel(who.name, user),
            reserve: mentioned != null && who == null && written.isNotEmpty
                ? mentionLabel(written, user)
                : null,
            avatar: who?.avatar,
            me: user == me,
            line: fontSize * (around.height ?? 1.2),
            fontSize: fontSize,
          ),
        );
        _space = false;
      case "a":
        final Uri? href = Uri.tryParse(n.attributes["href"] ?? "");
        final Uri? outer = _href;
        _href =
            href != null &&
                const {"http", "https", "mailto"}.contains(href.scheme)
            ? href
            : null;
        // A room's matrix.to link or a link we can't open still reads as one.
        children(
          n,
          _href == null && href != null
              ? st.merge(TextStyle(color: link, fontWeight: FontWeight.w600))
              : st,
        );
        _href = outer;
      case "h1" || "h2" || "h3" || "h4" || "h5" || "h6":
        _block(_gap);
        final double scale = switch (tag) {
          "h1" => 1.3,
          "h2" => 1.2,
          "h3" => 1.1,
          _ => 1.0,
        };
        children(
          n,
          st.merge(
            TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: (base.fontSize ?? 14) * scale,
            ),
          ),
        );
        _block(_gap);
      case "blockquote":
        _block(_gap);
        _frames.add(QuoteFrame(_ink.withValues(alpha: .45)));
        children(n, st.merge(TextStyle(color: _ink.withValues(alpha: .8))));
        _frames.removeLast();
        _block(_gap);
      case "ul" || "ol":
        _block(_gap);
        final int? start = tag == "ol"
            ? int.tryParse(n.attributes["start"] ?? "") ?? 1
            : null;
        final int items = n.children.where((e) => e.localName == "li").length;
        _lists.add((
          next: start,
          chars: start == null
              ? 1
              : max("$start.".length, "${start + items - 1}.".length),
        ));
        children(n, st);
        _lists.removeLast();
        _block(_gap);
      case "li":
        _block(1);
        final (next: int? number, :int chars) =
            _lists.lastOrNull ?? (next: null, chars: 1);
        if (number != null) _lists.last = (next: number + 1, chars: chars);
        _frames.add(
          ListItemFrame(
            number == null ? "•" : "$number.",
            base.merge(_read(st)),
            chars: chars,
          ),
        );
        children(n, st);
        _frames.removeLast();
        _block(1);
      case "hr":
        _block(_gap);
        _raw("———", TextStyle(color: _ink.withValues(alpha: .45)));
        _block(_gap);
      case "tr":
        _block(1);
        var first = true;
        for (final dom.Element cell in n.children) {
          if (!first) _raw("   ", st);
          first = false;
          node(cell, st);
        }
        _block(1);
      case "th":
        children(n, st.merge(const TextStyle(fontWeight: FontWeight.w700)));
      case "summary":
        _block(1);
        children(n, st.merge(const TextStyle(fontWeight: FontWeight.w700)));
        _block(1);
      case "img":
        final String alt = n.attributes["alt"] ?? n.attributes["title"] ?? "";
        final String? source = inlineImageSource(n.attributes["src"]);
        // Inside a blocked spoiler the picture stays words, blocked out.
        if (source == null || _hidden) {
          return _text(alt, st);
        }
        final TextStyle around = base.merge(st);
        final double fontSize = around.fontSize ?? 14;
        _open();
        _out.add(
          InlineImageSpan(
            source: source,
            alt: alt,
            fontSize: fontSize,
            size: inlineImageSize(
              line: fontSize * (around.height ?? 1.2),
              emoticon: n.attributes.containsKey("data-mx-emoticon"),
              width: double.tryParse(n.attributes["width"] ?? ""),
              height: double.tryParse(n.attributes["height"] ?? ""),
            ),
          ),
        );
        _space = false;
      case "span" when n.attributes.containsKey("data-mx-spoiler"):
        if (revealSpoilers) {
          children(
            n,
            st.merge(TextStyle(backgroundColor: _ink.withValues(alpha: .14))),
          );
        } else {
          final bool outer = _hidden;
          _hidden = true;
          children(n, st);
          _hidden = outer;
        }
      case "p" || "div" || "table" || "details" || "caption":
        _block(_gap);
        children(n, st);
        _block(_gap);
      default:
        children(n, st);
    }
  }

  TextStyle get _code => TextStyle(
    fontFamily: monoFamily,
    fontSize: (base.fontSize ?? 14) * .92,
    backgroundColor: _ink.withValues(alpha: .1),
  );
}
