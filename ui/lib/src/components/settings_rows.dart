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
    final theme = Theme.of(c);
    final s = theme.colorScheme;
    // The rounded ends belong to the first and last rows on show.
    bool on(Widget r) => r is! SettingsReveal || r.show;
    final first = rows.indexWhere(on);
    final last = rows.lastIndexWhere(on);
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
              for (final (i, r) in rows.indexed)
                _reveal(
                  c,
                  r,
                  Padding(
                    padding: EdgeInsets.only(top: i == first ? 0 : 2),
                    child: Material(
                      color: s.surfaceContainer,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.vertical(
                          top: Radius.circular(i == first ? 22 : 5),
                          bottom: Radius.circular(i == last ? 22 : 5),
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: r,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// A [SettingsReveal] row opens and closes with its surface and gap, so
  /// the rows below move with it.
  static Widget _reveal(BuildContext c, Widget row, Widget surface) {
    if (row is! SettingsReveal) return surface;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: row.show ? 1 : 0),
      duration: MediaQuery.disableAnimationsOf(c)
          ? Duration.zero
          : const Duration(milliseconds: 200),
      curve: Curves.easeInOutCubicEmphasized,
      child: surface,
      builder: (_, t, child) => t == 0
          ? const SizedBox.shrink()
          : ClipRect(
              child: Align(
                alignment: Alignment.topCenter,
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

/// One row in a [SettingsGroup]: title, optional detail line, and a trailing
/// switch or chevron. A switch row toggles from anywhere on the row.
class SettingsRow extends StatelessWidget {
  const new(
    this.title, {
    this.detail,
    this.leading,
    this.value,
    this.onChanged,
    this.onTap,
    super.key,
  });
  final String title;
  final String? detail;
  final Widget? leading;
  final bool? value;
  final ValueChanged<bool>? onChanged;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext c) {
    final s = Theme.of(c).colorScheme;
    final v = value;
    return InkWell(
      onTap: v != null && onChanged != null ? () => onChanged!(!v) : onTap,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: detail == null ? 56 : 72),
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
                      style: Theme.of(c).textTheme.bodyLarge?.copyWith(
                        color: s.onSurface,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (detail case final d?) ...[
                      const SizedBox(height: 3),
                      Text(
                        d,
                        style: Theme.of(c).textTheme.bodyMedium
                            ?.copyWith(color: s.onSurfaceVariant),
                      ),
                    ],
                  ],
                ),
              ),
              if (v != null)
                Switch(value: v, onChanged: onChanged)
              else if (onTap != null)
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
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("title", title))
      ..add(StringProperty("detail", detail))
      ..add(FlagProperty("value", value: value, ifTrue: "on"))
      ..add(ObjectFlagProperty<ValueChanged<bool>?>.has("onChanged", onChanged))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onTap", onTap));
  }
}
