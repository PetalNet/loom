import "package:flutter/foundation.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/empty_state.dart";
import "../../../components/unfold.dart";

/// One thing that can be answered on an [AnswerView], as a button.
@immutable
class Answer {
  const new(
    this.label,
    this.icon, {
    required this.onTap,
    this.main = false,
    this.busy = false,
  });

  /// What it does. Another label is another button.
  final String label;
  final IconData icon;

  /// Null while there is nothing to answer yet.
  final VoidCallback? onTap;

  /// The one that goes ahead, in the stronger colour.
  final bool main;

  /// On its way: its icon is a progress ring in the same 18 dp, so the label
  /// never moves.
  final bool busy;
}

/// The chat screen before there is a chat (#242, #260): what a room this
/// account is not in is known by, and what can be answered to it where the
/// message bar would be. Nothing of the room is loaded.
class AnswerView extends StatelessWidget {
  const new({
    required this.heading,
    required this.icon,
    required this.title,
    required this.line,
    required this.answers,
    this.mark,
    this.menu,
    this.field,
    this.failed,
    super.key,
  });

  /// What the screen is, in the bar at the top, after [mark].
  final String heading;
  final Widget? mark;
  final Widget? menu;
  final IconData icon;

  /// The full address or ID the person decides by, never cut short.
  final String title;
  final String line;

  /// What goes with the answer, above the [answers].
  final Widget? field;

  /// Why the last answer did not go through.
  final String? failed;

  /// Side by side, each as wide as the other. None when there is nothing to
  /// answer.
  final List<Answer> answers;

  @override
  Widget build(BuildContext c) => Scaffold(
    appBar: AppBar(
      toolbarHeight: 64,
      titleSpacing: 0,
      actions: [?menu, const SizedBox(width: 4)],
      title: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
        child: Row(
          children: [
            if (mark case final mark?) ...[mark, const SizedBox(width: 12)],
            Expanded(
              child: Text(
                heading,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: type(20),
              ),
            ),
          ],
        ),
      ),
    ),
    body: SafeArea(
      top: false,
      child: Column(
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (_, box) => SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: box.maxHeight),
                  child: AnimatedSwitcher(
                    duration: c.motion,
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeIn,
                    child: EmptyState(icon, title, line, key: ValueKey(line)),
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: AnimatedSize(
              duration: c.motion,
              curve: Unfold.curve,
              // The buttons stay where they are, and the rest opens above.
              alignment: Alignment.bottomCenter,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ?field,
                  _Failure(failed),
                  if (answers.isNotEmpty) _Answers(title, answers),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("heading", heading))
      ..add(DiagnosticsProperty<IconData>("icon", icon))
      ..add(StringProperty("title", title))
      ..add(StringProperty("line", line))
      ..add(IterableProperty<String>("answers", answers.map((a) => a.label)))
      ..add(StringProperty("failed", failed));
  }
}

/// The buttons of an [AnswerView].
///
/// They can change by themselves while a finger is on its way to them: a
/// lookup ends, or a request is accepted. So a button is only ever pressed
/// for what it said when the press began. Each is its own by its label and
/// what it is about, which ends a press held through a change, and new ones
/// take no press until they have stood there for [_unready], from a finger, a
/// keyboard or a screen reader. They look the same all along.
class _Answers extends StatefulWidget {
  const new(this.about, this.answers);

  /// The address or ID the answers are about.
  final String about;
  final List<Answer> answers;

  /// Longer than the second tap of two takes, and than the screen's fade.
  static const _unready = Duration(milliseconds: 500);

  @override
  State<_Answers> createState() => _AnswersState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("about", about))
      ..add(IterableProperty<String>("answers", answers.map((a) => a.label)));
  }
}

class _AnswersState extends State<_Answers>
    with SingleTickerProviderStateMixin {
  // Runs on the frames that show the buttons, so it can't be over before
  // they are seen, and as long with reduced motion.
  late final AnimationController _shown =
      AnimationController(
        vsync: this,
        duration: _Answers._unready,
        animationBehavior: AnimationBehavior.preserve,
      )..addStatusListener((s) {
        if (s.isCompleted) setState(() {});
      });

  @override
  void initState() {
    super.initState();
    _shown.forward();
  }

  @override
  void didUpdateWidget(_Answers old) {
    super.didUpdateWidget(old);
    if (old.about != widget.about ||
        !listEquals(
          [for (final a in old.answers) a.label],
          [for (final a in widget.answers) a.label],
        )) {
      _shown.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _shown.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) => AbsorbPointer(
    absorbing: !_shown.isCompleted,
    child: Row(
      spacing: 8,
      children: [
        for (final a in widget.answers)
          Expanded(
            key: ValueKey((widget.about, a.label)),
            child: _button(c, a),
          ),
      ],
    ),
  );

  Widget _button(BuildContext c, Answer a) {
    final ColorScheme s = Theme.of(c).colorScheme;
    // One that can't be pressed yet is about to be another: it keeps the
    // colours rather than flash grey.
    final ButtonStyle style = FilledButton.styleFrom(
      minimumSize: const Size.fromHeight(48),
      disabledBackgroundColor: a.main ? s.primary : s.secondaryContainer,
      disabledForegroundColor: a.main ? s.onPrimary : s.onSecondaryContainer,
    );
    final VoidCallback? onTap = a.onTap == null
        ? null
        : () {
            if (_shown.isCompleted) a.onTap!();
          };
    final Widget icon = SizedBox.square(
      dimension: 18,
      child: a.busy
          ? Builder(
              builder: (c) => CircularProgressIndicator(
                strokeWidth: 2,
                color: IconTheme.of(c).color,
              ),
            )
          : Icon(a.icon, size: 18),
    );
    return a.main
        ? FilledButton.icon(
            onPressed: onTap,
            icon: icon,
            label: Text(a.label),
            style: style,
          )
        : FilledButton.tonalIcon(
            onPressed: onTap,
            icon: icon,
            label: Text(a.label),
            style: style,
          );
  }
}

/// Unfolds above the buttons, and keeps its words while it folds away.
class _Failure extends StatefulWidget {
  const new(this.text);
  final String? text;

  @override
  State<_Failure> createState() => _FailureState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(StringProperty("text", text));
  }
}

class _FailureState extends State<_Failure> {
  late String _last = widget.text ?? "";

  @override
  void didUpdateWidget(_Failure old) {
    super.didUpdateWidget(old);
    _last = widget.text ?? _last;
  }

  @override
  Widget build(BuildContext c) => Unfold(
    open: widget.text != null,
    child: Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Semantics(
        liveRegion: true,
        child: Text(
          _last,
          textAlign: TextAlign.center,
          style: type(13, FontWeight.w400, Theme.of(c).colorScheme.error),
        ),
      ),
    ),
  );
}
