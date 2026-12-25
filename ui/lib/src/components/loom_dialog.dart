import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, StringProperty;
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

/// Centered Material 3 surface for interactive pickers and detail views.
/// Dialog handles the keyboard insets and supplies a bounded layout.
Future<T?> showLoomDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  bool useRootNavigator = false,
  Color? backgroundColor,
  BoxConstraints constraints = const BoxConstraints(maxWidth: 560),
}) => showDialog<T>(
  context: context,
  barrierDismissible: barrierDismissible,
  useRootNavigator: useRootNavigator,
  builder: (_) => Dialog(
    constraints: constraints,
    insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
    clipBehavior: Clip.antiAlias,
    backgroundColor: backgroundColor,
    child: Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Builder(builder: builder),
    ),
  ),
);

/// The title row of a list dialog, on Material's 24 dialog inset. The close
/// button's 48 target holds 12 around its icon, so 12 more lines the icon up.
class LoomDialogHeader extends StatelessWidget {
  const new({required this.title, this.leading, this.action, super.key});
  final String title;
  final Widget? leading;
  final Widget? action;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(StringProperty("title", title));
  }

  @override
  Widget build(BuildContext c) => Padding(
    padding: const EdgeInsetsDirectional.only(start: 24, end: 12),
    child: Row(
      children: [
        if (leading case final leading?) ...[
          leading,
          const SizedBox(width: 16),
        ],
        Expanded(child: Text(title, style: Theme.of(c).textTheme.titleMedium)),
        ?action,
        IconButton(
          // A dialog holding something unsaved asks first, as on Back.
          onPressed: () => Navigator.maybePop(c),
          tooltip: "Close",
          style: IconButton.styleFrom(
            visualDensity: VisualDensity.standard,
            tapTargetSize: MaterialTapTargetSize.padded,
          ),
          icon: const Icon(Symbols.close_rounded),
        ),
      ],
    ),
  );
}
