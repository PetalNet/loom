import "dart:ui" show lerpDouble;

import "package:flutter/foundation.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

/// Grouped Material surfaces with a shared shape and 48 dp minimum controls.
/// A null [title] leaves the heading out.
class SettingsGroup extends StatelessWidget {
  const new(this.title, this.rows, {super.key});
  final String? title;
  final List<Widget> rows;

  @override
  Widget build(BuildContext c) {
    final ThemeData theme = Theme.of(c);
    final ColorScheme s = theme.colorScheme;
    // The rounded ends belong to the first and last rows on show.
    bool on(Widget r) => r is! SettingsReveal || r.show;
    final bool moves = rows.any((r) => r is SettingsReveal);
    // The rows a link into this page came for (#421): the whole group when
    // the link names its heading, otherwise the row with that title.
    final _HighlightScope? link = c
        .dependOnInheritedWidgetOfExactType<_HighlightScope>();
    final String? target = link?.target;
    bool lit(Widget r) =>
        target != null &&
        on(r) &&
        (title == target ||
            switch (r) {
              SettingsRow(:final title) ||
              SettingsReveal(
                child: SettingsRow(:final title),
              ) => title == target,
              _ => false,
            });
    final int lead = rows.lastIndexWhere(lit);
    final bool reduce = MediaQuery.disableAnimationsOf(c);
    // [above] and [below] run from 0, nothing on show on that side of the
    // row, to 1.
    Widget surface(int i, Widget r, double above, double below) {
      final bool selected = switch (r) {
        SettingsRow(:final selected) ||
        SettingsReveal(
          child: SettingsRow(:final selected),
        ) => selected ?? false,
        _ => false,
      };
      Widget material([Color? color]) => SettingsSurface(
        above: above,
        below: below,
        selected: selected,
        color: color,
        child: r,
      );
      if (link == null || !lit(r)) return material();
      final tinted = AnimatedBuilder(
        animation: link.tint,
        builder: (_, _) => material(
          Color.lerp(
            selected ? s.secondaryContainer : s.surfaceContainer,
            s.secondaryContainer,
            link.tint.value,
          ),
        ),
      );
      return i == lead
          ? _BringIntoView(still: reduce, tint: link.tint, child: tinted)
          : tinted;
    }

    Widget row(int i, Widget r) {
      final above = rows.take(i).any(on) ? 1.0 : 0.0;
      final below = rows.skip(i + 1).any(on) ? 1.0 : 0.0;
      Widget spaced(double above, double below) => Padding(
        padding: EdgeInsets.only(top: SettingsSurface.gap * above),
        child: surface(i, r, above, below),
      );
      if (!moves) return spaced(above, below);
      // A neighbour that slides open or shut takes this row's rounded end
      // and gap with it, on the same clock as its slide.
      return _reveal(
        r,
        last: below == 0,
        TweenAnimationBuilder<Offset>(
          tween: Tween(end: Offset(above, below)),
          duration: reduce ? Duration.zero : _slide,
          curve: _curve,
          builder: (_, ends, _) => spaced(ends.dx, ends.dy),
        ),
        still: reduce,
      );
    }

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 22, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (title case final title?)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 12, 9),
                  child: Semantics(
                    header: true,
                    child: Text(
                      title,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: s.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              for (final (i, r) in rows.indexed) row(i, r),
            ],
          ),
        ),
      ),
    );
  }

  static const _slide = Duration(milliseconds: 200);
  static const Curve _curve = Curves.easeInOutCubicEmphasized;

  /// A [SettingsReveal] row opens and closes with its surface and gap, so
  /// the rows below move with it. The [last] row of a group opens from under
  /// the row above, so the group keeps its rounded end the whole way.
  static Widget _reveal(
    Widget row,
    Widget surface, {
    required bool last,
    required bool still,
  }) {
    if (row is! SettingsReveal) return surface;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: row.show ? 1 : 0),
      duration: still ? Duration.zero : _slide,
      curve: _curve,
      child: surface,
      builder: (_, t, child) => t == 0
          ? const SizedBox.shrink()
          : ClipRect(
              child: Align(
                alignment: last ? Alignment.bottomCenter : Alignment.topCenter,
                heightFactor: t,
                child: Opacity(opacity: t, child: child),
              ),
            ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("title", title))
      ..add(IterableProperty<Widget>("rows", rows));
  }
}

/// The surface of one settings tile: its colour, tinted while [selected], and
/// its corners, round at the ends of a group and small between two tiles,
/// which stand [gap] apart. [SettingsGroup] draws its rows on it; a list that
/// builds its own tiles, such as the Settings list, uses it directly.
class SettingsSurface extends StatelessWidget {
  const new({
    required this.above,
    required this.below,
    required this.child,
    this.selected = false,
    this.color,
    super.key,
  });

  /// The space between two tiles of a group.
  static const gap = 2.0;

  /// From 0, no tile on that side in the group, to 1.
  final double above;
  final double below;
  final bool selected;

  /// In place of the surface's own colour.
  final Color? color;
  final Widget child;

  @override
  Widget build(BuildContext c) {
    final ColorScheme s = Theme.of(c).colorScheme;
    return Material(
      color: color ?? (selected ? s.secondaryContainer : s.surfaceContainer),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(lerpDouble(22, 5, above)!),
          bottom: Radius.circular(lerpDouble(22, 5, below)!),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DoubleProperty("above", above))
      ..add(DoubleProperty("below", below))
      ..add(FlagProperty("selected", value: selected, ifTrue: "selected"))
      ..add(ColorProperty("color", color));
  }
}

/// Says where a setting's value comes from: an arrow to the place it follows,
/// or, for one that is [own] to this page, the tune icon in the accent colour.
class SettingsMark extends StatelessWidget {
  const new(this.label, {required this.own, super.key});
  final String label;
  final bool own;

  @override
  Widget build(BuildContext c) {
    final ThemeData theme = Theme.of(c);
    final Color ink = own
        ? theme.colorScheme.primary
        : theme.colorScheme.onSurfaceVariant;
    return Row(
      spacing: 6,
      children: [
        Icon(
          own ? Symbols.tune_rounded : Symbols.subdirectory_arrow_right_rounded,
          size: 16,
          color: ink,
        ),
        Expanded(
          child: Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(color: ink),
          ),
        ),
      ],
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("label", label))
      ..add(FlagProperty("own", value: own, ifTrue: "own"));
  }
}

/// Marks what a link into a settings page came for. The row of a
/// [SettingsGroup] titled [target], or every row of the group with that
/// heading, arrives in the tint of the selected row in the Settings list,
/// holds it long enough to be found, then lets it go. Nothing is marked while
/// [target] is null.
class SettingsHighlight extends StatefulWidget {
  const new({required this.target, required this.child, super.key});
  final String? target;
  final Widget child;

  /// How long the tint stays, the fade at its end included.
  static const shown = Duration(milliseconds: 3000);

  static String? targetOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_HighlightScope>()?.target;

  @override
  State<SettingsHighlight> createState() => _SettingsHighlightState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(StringProperty("target", target));
  }
}

class _SettingsHighlightState extends State<SettingsHighlight>
    with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(
    vsync: this,
    duration: SettingsHighlight.shown,
    // Reduced motion changes how the tint leaves, not how long it stays.
    animationBehavior: AnimationBehavior.preserve,
  );
  // Full for most of the time on show, then a fade out.
  late final _fade = ReverseAnimation(
    CurvedAnimation(
      parent: _clock,
      curve: const Interval(0.8, 1, curve: Curves.easeInOut),
    ),
  );
  // With reduced motion the tint leaves in one step.
  late final _step = ReverseAnimation(
    CurvedAnimation(parent: _clock, curve: const Threshold(1)),
  );

  @override
  void initState() {
    super.initState();
    if (widget.target != null) _clock.forward();
  }

  @override
  void didUpdateWidget(SettingsHighlight old) {
    super.didUpdateWidget(old);
    if (widget.target != old.target && widget.target != null) {
      _clock.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) => _HighlightScope(
    target: widget.target,
    tint: MediaQuery.disableAnimationsOf(c) ? _step : _fade,
    child: widget.child,
  );
}

class _HighlightScope extends InheritedWidget {
  const new({required this.target, required this.tint, required super.child});
  final String? target;
  final Animation<double> tint;

  @override
  bool updateShouldNotify(_HighlightScope old) =>
      target != old.target || tint != old.tint;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("target", target))
      ..add(DiagnosticsProperty<Animation<double>>("tint", tint));
  }
}

/// Scrolls the page just far enough to show the highlighted row, once, and
/// only while the highlight is still on show.
class _BringIntoView extends StatefulWidget {
  const new({required this.still, required this.tint, required this.child});
  final bool still;
  final Animation<double> tint;
  final Widget child;

  @override
  State<_BringIntoView> createState() => _BringIntoViewState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(FlagProperty("still", value: still, ifTrue: "still"))
      ..add(DiagnosticsProperty<Animation<double>>("tint", tint));
  }
}

class _BringIntoViewState extends State<_BringIntoView> {
  @override
  void initState() {
    super.initState();
    if (widget.tint.value == 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Scrollable.ensureVisible(
        context,
        duration: widget.still
            ? Duration.zero
            : const Duration(milliseconds: 300),
        curve: Curves.easeInOutCubicEmphasized,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
  }

  @override
  Widget build(BuildContext c) => widget.child;
}

/// A row of a [SettingsGroup] that is only there while [show] is true. The
/// group slides it open and shut.
class SettingsReveal extends StatelessWidget {
  const new({required this.show, required this.child, super.key});
  final bool show;
  final Widget child;

  @override
  Widget build(BuildContext c) => child;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(FlagProperty("show", value: show, ifTrue: "shown"));
  }
}

/// One of the values a [SettingsRow] stands for, with where it comes from.
typedef SettingsPart = ({String detail, String? source, bool own});

/// One row in a [SettingsGroup]: title, optional detail line, and a trailing
/// switch or chevron. A switch row toggles from anywhere on the row.
class SettingsRow extends StatelessWidget {
  const new(
    this.title, {
    this.detail,
    this.detailWidget,
    this.source,
    this.own = false,
    this.parts = const [],
    this.failed = false,
    this.selected,
    this.leading,
    this.trailing,
    this.chevron = true,
    this.value,
    this.onChanged,
    this.onTap,
    super.key,
  });
  final String title;
  final String? detail;
  final Widget? detailWidget;

  /// Where the value comes from, on a page that can set its own: the place
  /// it follows, or that it is [own] to this page.
  final String? source;
  final bool own;

  /// For a row that stands for more than one value: each with its own mark.
  final List<SettingsPart> parts;

  /// Whether [detail] says what is wrong, in the error colour.
  final bool failed;

  /// Whether this is the choice in effect, among rows to choose from. The
  /// group tints its surface. Null for a row that is no such choice.
  final bool? selected;
  final Widget? leading;

  /// In place of the switch or chevron.
  final Widget? trailing;

  /// Whether a row with [onTap] opens something, and so points on.
  final bool chevron;
  final bool? value;
  final ValueChanged<bool>? onChanged;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext c) {
    final ColorScheme s = Theme.of(c).colorScheme;
    final TextTheme text = Theme.of(c).textTheme;
    final bool? v = value;
    final bool selected = this.selected ?? false;
    final Color quiet = selected ? s.onSecondaryContainer : s.onSurfaceVariant;
    final TextStyle? detailStyle = text.bodyMedium?.copyWith(
      color: failed ? s.error : quiet,
    );
    final row = InkWell(
      onTap: v != null && onChanged != null ? () => onChanged!(!v) : onTap,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight:
              detail == null &&
                  detailWidget == null &&
                  source == null &&
                  parts.isEmpty
              ? 56
              : 72,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          child: Row(
            spacing: 14,
            children: [
              ?leading,
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: text.bodyLarge?.copyWith(
                        color: selected ? s.onSecondaryContainer : s.onSurface,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (detail != null || detailWidget != null) ...[
                      const SizedBox(height: 3),
                      if (detailWidget case final child?)
                        DefaultTextStyle.merge(style: detailStyle, child: child)
                      else
                        Text(detail!, style: detailStyle),
                    ],
                    if (source case final from?) ...[
                      const SizedBox(height: 4),
                      SettingsMark(from, own: own),
                    ],
                    for (final (i, p) in parts.indexed) ...[
                      SizedBox(height: i == 0 ? 3 : 8),
                      Text(
                        p.detail,
                        style: text.bodyMedium?.copyWith(color: quiet),
                      ),
                      if (p.source case final from?) ...[
                        const SizedBox(height: 4),
                        SettingsMark(from, own: p.own),
                      ],
                    ],
                  ],
                ),
              ),
              if (trailing case final trailing?)
                trailing
              else if (v != null)
                Switch(value: v, onChanged: onChanged)
              else if (onTap != null && chevron)
                Icon(
                  Symbols.chevron_right_rounded,
                  size: 20,
                  color: s.onSurfaceVariant,
                ),
            ],
          ),
        ),
      ),
    );
    // A switch says what it is itself.
    return Semantics(
      button: v == null && onTap != null ? true : null,
      selected: this.selected,
      child: row,
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("title", title))
      ..add(IterableProperty<SettingsPart>("parts", parts))
      ..add(FlagProperty("failed", value: failed, ifTrue: "failed"))
      ..add(FlagProperty("selected", value: selected, ifTrue: "selected"))
      ..add(FlagProperty("chevron", value: chevron, ifFalse: "no chevron"))
      ..add(StringProperty("detail", detail))
      ..add(StringProperty("source", source))
      ..add(FlagProperty("own", value: own, ifTrue: "own"))
      ..add(FlagProperty("value", value: value, ifTrue: "on"))
      ..add(ObjectFlagProperty<ValueChanged<bool>?>.has("onChanged", onChanged))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onTap", onTap));
  }
}

/// A line of explanation between groups: an icon and small text.
class SettingsNote extends StatelessWidget {
  const new(this.icon, this.text, {super.key});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext c) {
    final ThemeData theme = Theme.of(c);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 14, 24, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 19, color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  text,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<IconData>("icon", icon))
      ..add(StringProperty("text", text));
  }
}
