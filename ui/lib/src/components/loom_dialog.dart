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
