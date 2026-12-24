import "package:flutter/foundation.dart";
import "package:material_ui/material_ui.dart";

import "../app/theme.dart";

/// Empty state (stock3, 10): a 96 dp tonal circle with an icon, a title
/// saying what the screen is, and one line saying how to fill it. A [mark]
/// (a network's logo) takes the icon's place when the state is about one, and
/// [onRetry] adds a button for what failed to load.
class EmptyState extends StatelessWidget {
  const new(
    this.icon,
    this.title,
    this.line, {
    this.mark,
    this.onRetry,
    super.key,
  });
  final IconData icon;
  final Widget? mark;
  final String title;
  final String line;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext c) {
    final ColorScheme s = Theme.of(c).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 96,
                height: 96,
                decoration: BoxDecoration(
                  color: s.surfaceContainerHigh,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: mark ?? Icon(icon, size: 40, color: s.onSurfaceVariant),
              ),
              const SizedBox(height: 24),
              Text(
                title,
                textAlign: TextAlign.center,
                style: type(22, FontWeight.w500, s.onSurface),
              ),
              const SizedBox(height: 10),
              Text(
                line,
                textAlign: TextAlign.center,
                style: type(
                  14,
                  FontWeight.w400,
                  s.onSurfaceVariant,
                ).copyWith(height: 21 / 14),
              ),
              if (onRetry != null) ...[
                const SizedBox(height: 24),
                FilledButton.tonal(
                  onPressed: onRetry,
                  child: const Text("Try again"),
                ),
              ],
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
      ..add(DiagnosticsProperty<Widget?>("mark", mark))
      ..add(StringProperty("title", title))
      ..add(StringProperty("line", line))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onRetry", onRetry));
  }
}
