import "dart:math" as math;

import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, StringProperty;
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "bubble_style.dart";

const _messageWidth = 480.0;

/// The day a message starts, between two lines. With [network], the chat
/// also moves to that network here: "iMessage · Monday" on the same line.
class DayDivider extends StatelessWidget {
  const new(this.label, {this.network, super.key});
  final String label;
  final ({Widget mark, String label})? network;

  @override
  Widget build(BuildContext c) {
    final line = Expanded(
      child: Divider(height: 1, color: Theme.of(c).colorScheme.outlineVariant),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 16, 8, 12),
      child: switch (network) {
        null => Row(
          spacing: 12,
          children: [
            line,
            Text(label, style: type(12, FontWeight.w500, c.muted)),
            line,
          ],
        ),
        final network => LayoutBuilder(
          builder: (c, box) => Row(
            spacing: 12,
            children: [
              line,
              // A long network name gives way before the day or the lines.
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: math.max(0, box.maxWidth - 2 * (12 + 16)),
                ),
                child: Semantics(
                  label: "${network.label}, $label",
                  excludeSemantics: true,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      network.mark,
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          network.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: type(12, FontWeight.w600, c.muted),
                        ),
                      ),
                      Text(
                        " · $label",
                        style: type(12, FontWeight.w500, c.muted),
                      ),
                    ],
                  ),
                ),
              ),
              line,
            ],
          ),
        ),
      },
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("label", label))
      ..add(StringProperty("network", network?.label));
  }
}

/// Radius 20 with tucked corners on the sender's side inside a run.
BorderRadius bubbleCorners({
  required bool own,
  required bool first,
  required bool last,
}) {
  const r = Radius.circular(20);
  const t = Radius.circular(6);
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

/// The composer's text and hint: 15 px on the same evenly split 18 px line
/// as its strut, so the glyphs sit centred in the line box (#37).
TextStyle _composerText(Color color) => type(
  15,
  FontWeight.w400,
  color,
).copyWith(height: 1.2, leadingDistribution: TextLeadingDistribution.even);

/// A bubble's widest: 60% of the pane on a wide window, as Beeper's
/// (Eli 12-09: fewer lines), and never less than 480 dp or 70% of a
/// phone's width.
double bubbleMax(BuildContext c, double paneWidth) {
  final screen = MediaQuery.sizeOf(c).width;
  final pane = paneWidth > 0 ? paneWidth : screen;
  return math.min(
    screen * .70,
    math.max(math.min(_messageWidth, screen * .70), pane * .6),
  );
}

Widget messageStamp(
  BuildContext context,
  String label,
  String time, [
  String? network,
]) => Text.rich(
  TextSpan(
    style: type(12, FontWeight.w400, context.muted).merge(figures),
    children: [
      TextSpan(
        text: "$label ",
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      TextSpan(text: time),
      if (network != null) TextSpan(text: " · $network"),
    ],
  ),
);

bool sameRunTime(DateTime a, DateTime b) =>
    DateUtils.isSameDay(a, b) &&
    b.difference(a).abs() < const Duration(minutes: 5);

Widget messageBubble(
  BuildContext c, {
  required BorderRadius corners,
  required double maxWidth,
  required bool own,
  required Widget child,
  Key? key,
  bool tile = false,
  bool failed = false,
}) {
  final colors = Theme.of(c).colorScheme;
  return ClipRRect(
    key: key,
    borderRadius: corners,
    child: Container(
      constraints: BoxConstraints(maxWidth: maxWidth),
      padding: tile ? EdgeInsets.zero : bubblePadding,
      decoration: BoxDecoration(
        color: failed || tile
            ? null
            : own
            ? colors.primaryContainer
            : colors.surfaceContainerHigh,
        border: failed ? Border.all(color: colors.error, width: 1.5) : null,
        borderRadius: corners,
      ),
      child: child,
    ),
  );
}

Widget composerSurface(BuildContext c, {required Widget child}) => Container(
  constraints: const BoxConstraints(minHeight: 48),
  decoration: BoxDecoration(
    color: Theme.of(c).colorScheme.surfaceContainer,
    borderRadius: BorderRadius.circular(24),
  ),
  clipBehavior: Clip.antiAlias,
  child: child,
);
Widget composerField(
  BuildContext c, {
  required TextEditingController controller,
  required Widget actions,
  FocusNode? focusNode,
  VoidCallback? onTap,
  ValueChanged<String>? onChanged,
  bool readOnly = false,
  String hint = "Message",
}) => TextField(
  controller: controller,
  focusNode: focusNode,
  onTap: onTap,
  onChanged: onChanged,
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
    hintStyle: _composerText(c.muted),
    filled: false,
    isDense: true,
    contentPadding: const EdgeInsets.fromLTRB(16, 15, 4, 15),
    // The buttons keep their 48 px targets
    // without making the field taller.
    suffixIconConstraints: const BoxConstraints(minHeight: 48, maxHeight: 48),
    enabledBorder: InputBorder.none,
    focusedBorder: InputBorder.none,
    border: InputBorder.none,
    // Beeper's field (Parker 12-08): mic or
    // send inside it; the emoji button only
    // where there is no emoji keyboard.
    suffixIcon: actions,
  ),
);
Widget composerButton(
  BuildContext c, {
  required String tip,
  required IconData icon,
  required VoidCallback? action,
}) {
  final cs = Theme.of(c).colorScheme;
  return SizedBox.square(
    dimension: 48,
    child: Center(
      child: IconButton.filled(
        tooltip: tip,
        style: IconButton.styleFrom(
          fixedSize: const Size.square(40),
          backgroundColor: cs.primaryContainer,
          foregroundColor: cs.onPrimaryContainer,
          disabledBackgroundColor: cs.primaryContainer,
          disabledForegroundColor: cs.onPrimaryContainer.withValues(alpha: .5),
        ),
        onPressed: action,
        icon: Icon(icon, size: 22),
      ),
    ),
  );
}
