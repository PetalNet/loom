import "dart:math" as math;

import "package:flutter/semantics.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/leave_swipe.dart";
import "../../../app/loom_theme.dart";
import "../../../app/theme.dart";
import "bar_glass.dart";
import "bubble_style.dart";
import "chat_background.dart";

const _messageWidth = 480.0;

/// Radius 20 with tucked corners on the sender's side inside a run, or the
/// active [LoomChatStyle] geometry when [spec] is supplied.
BorderRadius bubbleCorners({
  required bool own,
  required bool first,
  required bool last,
  BubbleShapeSpec spec = BubbleShapeSpec.defaults,
}) {
  final r = Radius.circular(spec.radius);
  final t = Radius.circular(spec.groupedRadius);
  return own
      ? BorderRadius.only(
          topLeft: r,
          bottomLeft: r,
          topRight: first ? r : t,
          bottomRight: last ? r : t,
        )
      : BorderRadius.only(
          topRight: r,
          bottomRight: r,
          topLeft: first ? r : t,
          bottomLeft: last ? r : t,
        );
}

/// [bubbleCorners] resolved from the active theme's [LoomChatStyle].
BorderRadius bubbleCornersFor(
  BuildContext c, {
  required bool own,
  required bool first,
  required bool last,
}) => bubbleCorners(
  own: own,
  first: first,
  last: last,
  spec: LoomChatStyle.of(c).bubbles,
);

/// The composer's text and hint: 15 px on the same evenly split 18 px line
/// as its strut, so the glyphs sit centred in the line box (#37).
TextStyle _composerText(Color color) => type(
  15,
  FontWeight.w400,
  color,
).copyWith(height: 1.2, leadingDistribution: TextLeadingDistribution.even);

/// The surface of a bar over a list: the page's own while nothing is under it,
/// and lighter as the list goes [behind].
Color headerSurface(BuildContext c, double behind, {bool home = false}) {
  final LoomChatStyle style = LoomChatStyle.of(c);
  final Color scrolled =
      (home
          ? style.homeScrolledHeaderSurface
          : style.chatScrolledHeaderSurface) ??
      Theme.of(c).colorScheme.surfaceContainer;
  return Color.lerp(Theme.of(c).scaffoldBackgroundColor, scrolled, behind)!;
}

/// A bubble's widest: 60% of the pane on a wide window, as Beeper's
/// (Eli 12-09: fewer lines), and never less than 480 dp or 70% of a
/// phone's width.
double bubbleMax(BuildContext c, double paneWidth) {
  final double screen = MediaQuery.sizeOf(c).width;
  final pane = paneWidth > 0 ? paneWidth : screen;
  return math.min(
    screen * .70,
    math.max(math.min(_messageWidth, screen * .70), pane * .6),
  );
}

bool sameRunTime(DateTime a, DateTime b) =>
    DateUtils.isSameDay(a, b) &&
    b.difference(a).abs() < const Duration(minutes: 5);

/// The bubble of someone's message that calls on this account (#239): the
/// received fill under a wash of primary, which the same ink still reads on.
Color mentionFill(ColorScheme colors) => Color.alphaBlend(
  colors.primary.withValues(alpha: .2),
  colors.surfaceContainerHigh,
);

Widget messageBubble(
  BuildContext c, {
  required BorderRadius corners,
  required double maxWidth,
  required bool own,
  required Widget child,
  Key? key,
  bool tile = false,
  bool clip = true,
  bool flush = false,
  bool failed = false,
  bool mention = false,
  bool last = false,
  bool first = true,
}) {
  final ColorScheme colors = Theme.of(c).colorScheme;
  final BubbleShapeSpec spec = LoomChatStyle.of(c).bubbles;
  final EdgeInsets basePad = bubblePaddingOf(c);
  final Color? fill = failed || tile
      ? null
      : own
      ? colors.primaryContainer
      : mention
      ? mentionFill(colors)
      : colors.surfaceContainerHigh;
  final bool tailed =
      spec.style == BubbleStyleKind.tailed && last && !tile && !flush;
  const tailWidth = 6.0;
  if (tailed) {
    final shape = TailedBubbleBorder(
      own: own,
      radius: spec.radius,
      topCorner: first ? spec.radius : spec.groupedRadius,
      side: failed
          ? BorderSide(color: colors.error, width: 1.5)
          : BorderSide.none,
    );
    final tailPad = own
        ? const EdgeInsets.only(right: tailWidth)
        : const EdgeInsets.only(left: tailWidth);
    return ClipPath(
      key: key,
      clipper: ShapeBorderClipper(shape: shape),
      child: Container(
        constraints: BoxConstraints(maxWidth: maxWidth + tailWidth),
        padding: basePad + tailPad,
        decoration: ShapeDecoration(color: fill, shape: shape),
        child: child,
      ),
    );
  }
  final EdgeInsetsGeometry? tailBodyInset =
      spec.style == BubbleStyleKind.tailed && !tile
      ? (own
            ? const EdgeInsets.only(right: tailWidth)
            : const EdgeInsets.only(left: tailWidth))
      : null;
  final bubble = ClipRRect(
    key: key,
    borderRadius: corners,
    clipBehavior: clip ? Clip.antiAlias : Clip.none,
    child: Container(
      constraints: BoxConstraints(maxWidth: maxWidth),
      padding: tile || flush ? EdgeInsets.zero : basePad,
      decoration: BoxDecoration(color: fill, borderRadius: corners),
      // Over the child, which may be a photo that fills the bubble.
      foregroundDecoration: failed
          ? BoxDecoration(
              border: Border.all(color: colors.error, width: 1.5),
              borderRadius: corners,
            )
          : null,
      child: child,
    ),
  );
  return tailBodyInset == null
      ? bubble
      : Padding(padding: tailBodyInset, child: bubble);
}

/// The message bar: one Material 3 surfaceContainer pill with [button] beside
/// it, level with its bottom however tall it grows (#457). History fades
/// through the pill's top edge (#392), so its fill is [BarGlass], not a flat
/// colour. Where [leave] says so, a channel's leave drag may start on it (#466).
Widget composerSurface({
  required Widget child,
  required Widget button,
  bool Function()? leave,
}) => LeaveSwipeArea(
  when: leave ?? () => false,
  child: Row(
    crossAxisAlignment: CrossAxisAlignment.end,
    spacing: 8,
    children: [
      Expanded(
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(24)),
          clipBehavior: Clip.antiAlias,
          child: BarGlass(child: child),
        ),
      ),
      // Part of the field for taps: pressing it keeps the field's focus,
      // which the web and desktops drop on a tap anywhere else.
      TextFieldTapRegion(child: button),
    ],
  ),
);
Widget composerField(
  BuildContext c, {
  required TextEditingController controller,
  required Widget leading,
  required Widget actions,
  FocusNode? focusNode,
  VoidCallback? onTap,
  ValueChanged<String>? onChanged,
  ContentInsertionConfiguration? contentInsertionConfiguration,
  EditableTextContextMenuBuilder? contextMenuBuilder,
  bool readOnly = false,
  String hint = "Message",
  // While something covers the field, its buttons take no keyboard focus.
  bool covered = false,
  Widget Function(Widget field)? cover,
}) {
  final Widget field = _composerField(
    c,
    controller: controller,
    leading: ExcludeFocus(excluding: covered, child: leading),
    actions: ExcludeFocus(excluding: covered, child: actions),
    focusNode: focusNode,
    onTap: onTap,
    onChanged: onChanged,
    contentInsertionConfiguration: contentInsertionConfiguration,
    contextMenuBuilder: contextMenuBuilder,
    readOnly: readOnly,
    hint: hint,
  );
  return cover == null ? field : cover(field);
}

Widget _composerField(
  BuildContext c, {
  required TextEditingController controller,
  required Widget leading,
  required Widget actions,
  required FocusNode? focusNode,
  required VoidCallback? onTap,
  required ValueChanged<String>? onChanged,
  required ContentInsertionConfiguration? contentInsertionConfiguration,
  required EditableTextContextMenuBuilder? contextMenuBuilder,
  required bool readOnly,
  required String hint,
}) => Semantics(
  // Attachments are always read before the text, and the buttons at the end
  // come last by their position. Left to its position too, a field taller
  // than its buttons is read first, and on the web the move drops its focus
  // mid-word.
  sortKey: const OrdinalSortKey(1),
  child: TextField(
    controller: controller,
    focusNode: focusNode,
    onTap: onTap,
    onChanged: onChanged,
    contentInsertionConfiguration: contentInsertionConfiguration,
    contextMenuBuilder: contextMenuBuilder,
    readOnly: readOnly, // About six lines, then it scrolls inside.
    maxLines: 6,
    minLines: 1,
    textAlignVertical: TextAlignVertical.center,
    // Every line is exactly 18 px with its
    // leading split evenly, and the field's
    // padding is (48 - 18) / 2 a side, so one
    // line sits in the middle of the 48 px pill
    // (#37).
    strutStyle: const StrutStyle(
      fontSize: 15,
      height: 1.2,
      leadingDistribution: TextLeadingDistribution.even,
      forceStrutHeight: true,
    ),
    keyboardType: TextInputType.multiline,
    textCapitalization: TextCapitalization.sentences,
    style: _composerText(Theme.of(c).colorScheme.onSurface),
    decoration: InputDecoration(
      hintText: hint,
      hintMaxLines: 1,
      hintStyle: _composerText(c.muted),
      filled: false,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 15),
      // The buttons keep their 48 px targets
      // without making the field taller.
      prefixIconConstraints: const BoxConstraints(minHeight: 48, maxHeight: 48),
      suffixIconConstraints: const BoxConstraints(minHeight: 48, maxHeight: 48),
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      border: InputBorder.none,
      // Attachments at the start; at the end the
      // emoji button only where there is no emoji
      // keyboard, the camera in its place.
      prefixIcon: Semantics(sortKey: const OrdinalSortKey(0), child: leading),
      suffixIcon: actions,
    ),
  ),
);

/// The round button beside the field, as tall as the field's one line: mic,
/// stop or send.
Widget composerButton(
  BuildContext c, {
  required String tip,
  required IconData icon,
  required VoidCallback? action,
  bool destructive = false,
}) {
  final ColorScheme cs = Theme.of(c).colorScheme;
  return IconButton.filled(
    tooltip: tip,
    style: IconButton.styleFrom(
      fixedSize: const Size.square(48),
      backgroundColor: destructive ? cs.errorContainer : cs.primaryContainer,
      foregroundColor: destructive
          ? cs.onErrorContainer
          : cs.onPrimaryContainer,
      disabledBackgroundColor: cs.primaryContainer,
      disabledForegroundColor: cs.onPrimaryContainer.withValues(alpha: .5),
    ),
    onPressed: action,
    // One icon turns into the next (mic, stop, send) rather than
    // swapping in a single frame.
    icon: AnimatedSwitcher(
      duration: c.motion,
      switchInCurve: Curves.easeOutBack,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, t) => FadeTransition(
        opacity: t,
        child: ScaleTransition(scale: t, child: child),
      ),
      child: Icon(icon, key: ValueKey(icon), size: 24),
    ),
  );
}
