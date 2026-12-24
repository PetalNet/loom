import "package:flutter/services.dart";
import "package:flutter/widgets.dart";

import "../../composer/presentation/mentions.dart";
import "../../people/domain/app_profile.dart";
import "../../session/domain/session.dart";
import "body_text.dart";

/// The message field's text and what follows from it as it is typed: the
/// ":shortcode" and "@name" pickers and the trackers stripped from links.
class ComposerText {
  new({required Widget Function(Mention) pill, required this.mentions})
    : draft = MentionController(pill: pill);

  final MentionController draft;
  final field = FocusNode();

  /// Whether the network in use can mention people.
  final bool Function() mentions;

  /// Whether anything is typed, and the shortcode at the caret.
  final input = ValueNotifier<(bool, String?)>((false, null));

  /// The "@name" being typed (#140), and the highlighted row of its picker.
  final mention = ValueNotifier<String?>(null);
  final mentionRow = ValueNotifier<int>(0);

  /// Starts following the text. A draft put in the field before this keeps
  /// its links as they were saved.
  void follow() {
    _follow();
    draft
      ..addListener(_stripTrackers)
      ..addListener(_follow);
  }

  void _follow() {
    input.value = (draft.text.trim().isNotEmpty, shortcode);
    final String? q = mentions() && _caretOk
        ? mentionQuery(draft.text, draft.selection.start)
        : null;
    if (q != mention.value) mentionRow.value = 0;
    mention.value = q;
  }

  static final _shortcode = RegExp(
    r"(?:^|\s):([a-z0-9_+\-]+)$",
    caseSensitive: false,
  );

  bool get _caretOk {
    final TextEditingValue v = draft.value;
    return field.hasFocus &&
        v.selection.isValid &&
        v.selection.isCollapsed &&
        v.composing.isCollapsed;
  }

  String? get shortcode => !_caretOk
      ? null
      : _shortcode
            .firstMatch(draft.text.substring(0, draft.selection.start))
            ?.group(1);

  void completeEmoji(String prefix, String emoji) {
    final int end = draft.selection.start;
    final int start = end - prefix.length - 1;
    draft.value = TextEditingValue(
      text: draft.text.replaceRange(start, end, emoji),
      selection: TextSelection.collapsed(offset: start + emoji.length),
    );
    field.requestFocus();
  }

  void completeMention(String query, Typer person) {
    final int end = draft.selection.start;
    final int start = end - query.length - 1;
    final String pill = draft.add((
      userId: person.userId,
      label: mentionLabel(person.name, person.userId),
      avatar: person.avatar,
    ));
    draft.value = TextEditingValue(
      text: draft.text.replaceRange(start, end, "$pill "),
      selection: TextSelection.collapsed(offset: start + pill.length + 1),
    );
    field.requestFocus();
  }

  /// Arrows move the picker's highlight and Tab picks, while it shows [rows];
  /// Enter and Esc are in the composer's shortcuts.
  KeyEventResult mentionKey(KeyEvent k, List<Typer> rows) {
    if (rows.isEmpty || k is KeyUpEvent) return KeyEventResult.ignored;
    final int at = mentionRow.value;
    switch (k.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        mentionRow.value = (at + 1) % rows.length;
      case LogicalKeyboardKey.arrowUp:
        mentionRow.value = (at - 1) % rows.length;
      case LogicalKeyboardKey.tab:
        completeMention(mention.value!, rows[at.clamp(0, rows.length - 1)]);
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  /// Types [value] at the caret.
  void insert(String value) {
    final TextSelection selection = draft.selection;
    final int start = selection.isValid ? selection.start : draft.text.length;
    draft.value = TextEditingValue(
      text: draft.text.replaceRange(
        start,
        selection.isValid ? selection.end : start,
        value,
      ),
      selection: TextSelection.collapsed(offset: start + value.length),
    );
  }

  /// Trackers stripped from links as they were typed or pasted (#172):
  /// each cleaned link with the original it came from and the names
  /// removed, for the helper line and its Undo. [_keepTracked] holds the
  /// originals Undo put back, which stay as they are.
  final _stripped = <({String clean, String original, int count})>[];
  final _keepTracked = <String>{};
  bool _stripping = false;

  int get trackersRemoved => _stripped.fold(0, (a, s) => a + s.count);

  void _stripTrackers() {
    if (_stripping) return;
    final String text = draft.text;
    final List<({String clean, int end, List<String> removed, int start})>
    found = trackedLinks(text, keep: _keepTracked);
    _stripped.removeWhere((s) => !text.contains(s.clean));
    if (found.isEmpty) return;
    var out = text;
    TextSelection sel = draft.selection;
    // Right to left, so earlier offsets stay valid; a caret after a link
    // moves left by what was cut from it.
    for (final ({String clean, int end, List<String> removed, int start}) f
        in found.reversed) {
      final int cut = (f.end - f.start) - f.clean.length;
      out = out.replaceRange(f.start, f.end, f.clean);
      int moved(int o) => o >= f.end
          ? o - cut
          : o > f.start + f.clean.length
          ? f.start + f.clean.length
          : o;
      if (sel.isValid) {
        sel = sel.copyWith(
          baseOffset: moved(sel.baseOffset),
          extentOffset: moved(sel.extentOffset),
        );
      }
      _stripped.add((
        clean: f.clean,
        original: text.substring(f.start, f.end),
        count: f.removed.length,
      ));
    }
    _stripping = true;
    draft.value = draft.value.copyWith(
      text: out,
      selection: sel,
      composing: TextRange.empty,
    );
    _stripping = false;
  }

  /// Puts the stripped links back as they were, and leaves them alone.
  void undoStrip() {
    String out = draft.text;
    for (final ({String clean, int count, String original}) s in _stripped) {
      final int i = out.indexOf(s.clean);
      if (i < 0) continue;
      out = out.replaceRange(i, i + s.clean.length, s.original);
      _keepTracked.add(s.original);
    }
    _stripped.clear();
    _stripping = true;
    draft.value = TextEditingValue(
      text: out,
      selection: TextSelection.collapsed(offset: out.length),
    );
    _stripping = false;
  }

  void dispose() {
    draft.dispose();
    field.dispose();
    input.dispose();
    mention.dispose();
    mentionRow.dispose();
  }
}

/// Up to five people whose name, a word of it, or user ID starts with [q],
/// then the whole room where [room] says "@room" can be sent (#239). It is
/// last, so Enter on a bare "@" never calls on everyone. Null [room] is not
/// known yet, and shows no one until it is.
List<Typer> mentionMatches(
  Iterable<Typer> people,
  String q,
  Profiles profiles, {
  bool? room = false,
}) {
  if (room == null) return const [];
  final String l = q.toLowerCase();
  bool hit(Typer p) =>
      p.name.toLowerCase().split(RegExp(r"\s+")).any((w) => w.startsWith(l)) ||
      p.name.toLowerCase().startsWith(l) ||
      p.userId.toLowerCase().startsWith("@$l");
  return [
    ...people.where((p) => hit(p) || hit(profiles.typer(p))).take(5),
    if (room && roomMentionMatches(q))
      const Typer(userId: roomMention, name: "room"),
  ];
}
