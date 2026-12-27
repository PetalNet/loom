import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        EnumProperty,
        FlagProperty,
        StringProperty;
import "package:material_ui/material_ui.dart";

import "../app/theme.dart";
import "unfold.dart";

/// How the setup steps suit the display. The keyboard changes neither.
extension SetupRoom on BuildContext {
  /// Too short for a step's mark and large title beside what it asks.
  bool get setupShort => MediaQuery.sizeOf(this).height < 700;

  /// Wide and short, as a phone on its side: a step's two halves then go
  /// beside each other, where one under the other neither would fit.
  bool get setupBeside {
    final Size size = MediaQuery.sizeOf(this);
    return size.width >= 600 && size.height < 560;
  }
}

/// What every step between opening Loom signed out and the inbox opens with:
/// a mark, what the step is, and one line about it.
class SetupHeading extends StatelessWidget {
  const new({
    required this.title,
    required this.line,
    this.mark,
    this.typing = false,
    super.key,
  });
  final Widget? mark;
  final String title;
  final String line;

  /// Whether the keyboard is up. The mark then gives its room to the field
  /// and the button under it, which the keyboard would otherwise cover.
  final bool typing;

  @override
  Widget build(BuildContext c) {
    final ColorScheme colors = Theme.of(c).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (mark case final mark?)
          Unfold(
            open: !typing && !c.setupShort,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 24),
              child: SizedBox.square(
                dimension: 64,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.primaryContainer,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: IconTheme.merge(
                    data: IconThemeData(
                      size: 32,
                      color: colors.onPrimaryContainer,
                    ),
                    child: Center(child: mark),
                  ),
                ),
              ),
            ),
          ),
        Semantics(
          header: true,
          child: Text(
            title,
            style: type(c.setupShort ? 28 : 32, FontWeight.w600),
          ),
        ),
        const SizedBox(height: 8),
        Text(line, style: type(16, FontWeight.w400, c.muted)),
      ],
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("title", title))
      ..add(StringProperty("line", line))
      ..add(FlagProperty("typing", value: typing, ifTrue: "typing"));
  }
}

enum SetupTone {
  /// Something to know, on the page itself.
  plain,

  /// Something to read before going on.
  raised,

  /// Something went wrong.
  error,
}

/// A line of text beside an icon, under a step's fields or buttons.
class SetupNote extends StatelessWidget {
  const new(
    this.icon,
    this.text, {
    this.tone = SetupTone.plain,
    this.action,
    super.key,
  });
  final IconData icon;
  final String text;
  final SetupTone tone;

  /// A button at the end of the line.
  final Widget? action;

  @override
  Widget build(BuildContext c) {
    final ColorScheme colors = Theme.of(c).colorScheme;
    final (Color? fill, Color ink) = switch (tone) {
      SetupTone.plain => (null, colors.onSurfaceVariant),
      SetupTone.raised => (colors.surfaceContainerHigh, colors.onSurface),
      SetupTone.error => (colors.errorContainer, colors.onErrorContainer),
    };
    final row = Row(
      crossAxisAlignment: action == null
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      children: [
        Icon(icon, size: 20, color: ink),
        const SizedBox(width: 12),
        Expanded(child: Text(text, style: type(14, FontWeight.w400, ink))),
        ?action,
      ],
    );
    return fill == null
        ? row
        : DecoratedBox(
            decoration: BoxDecoration(
              color: fill,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Padding(
              padding: EdgeInsetsDirectional.fromSTEB(
                16,
                action == null ? 14 : 6,
                action == null ? 16 : 8,
                action == null ? 14 : 6,
              ),
              child: row,
            ),
          );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<IconData>("icon", icon))
      ..add(StringProperty("text", text))
      ..add(EnumProperty<SetupTone>("tone", tone));
  }
}

/// A step's buttons: the full width, and taller than those inside the app.
final ButtonStyle setupButton = ButtonStyle(
  minimumSize: const WidgetStatePropertyAll(Size(0, 56)),
  padding: const WidgetStatePropertyAll(
    EdgeInsets.symmetric(horizontal: 24, vertical: 8),
  ),
  shape: const WidgetStatePropertyAll(StadiumBorder()),
  textStyle: WidgetStatePropertyAll(
    type(16, FontWeight.w600).copyWith(fontFamily: textFamily),
  ),
);
