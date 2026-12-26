import "package:flutter/foundation.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/empty_state.dart";
import "../../../components/unfold.dart";

/// The chat screen before there is a chat (#242, #260): what a room this
/// account is not in is known by, and what can be answered to it where the
/// message bar would be. Nothing of the room is loaded.
class AnswerView extends StatelessWidget {
  const new({
    required this.heading,
    required this.icon,
    required this.title,
    required this.line,
    required this.buttons,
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

  /// What goes with the answer, above the [buttons].
  final Widget? field;

  /// Why the last answer did not go through.
  final String? failed;

  /// Side by side, each as wide as the other. None when there is nothing to
  /// answer.
  final List<Widget> buttons;

  /// A button's icon, or its progress ring in the same 18 dp while its
  /// answer is on the way, so the label never moves.
  static Widget busyMark(IconData icon, {required bool busy}) =>
      SizedBox.square(
        dimension: 18,
        child: busy
            ? Builder(
                builder: (c) => CircularProgressIndicator(
                  strokeWidth: 2,
                  color: IconTheme.of(c).color,
                ),
              )
            : Icon(icon, size: 18),
      );

  static final ButtonStyle buttonStyle = FilledButton.styleFrom(
    minimumSize: const Size.fromHeight(48),
  );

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
              alignment: Alignment.topCenter,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ?field,
                  _Failure(failed),
                  if (buttons.isNotEmpty)
                    Row(
                      spacing: 8,
                      children: [for (final b in buttons) Expanded(child: b)],
                    ),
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
      ..add(StringProperty("failed", failed));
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
