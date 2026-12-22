import "dart:async";

import "package:material_ui/material_ui.dart";

import "src/app/theme.dart";

export "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        DoubleProperty,
        EnumProperty,
        FlagProperty,
        IntProperty,
        IterableProperty,
        ObjectFlagProperty,
        StringProperty,
        defaultTargetPlatform,
        kIsWeb;
export "package:material_symbols_icons/symbols.dart";
export "package:material_ui/material_ui.dart";

export "loom.dart";
// Moved to src/app/theme.dart and src/components/; #296 step 10.22 deletes this shim.
export "src/app/theme.dart";
export "src/components/ago.dart" show clock;
export "src/components/avatar.dart";
export "src/components/empty_state.dart";
export "src/components/knot_loader.dart";
export "src/components/network_mark.dart";
export "src/components/scroll_edge_fade.dart";
export "src/components/section.dart";
export "src/components/settings_rows.dart";

// Until #291 lands, conversation.dart and message_parts.dart still call these
// forms; #296 step 10.1 to 10.5 removes them, one box each.
Color muted(BuildContext c) => c.muted;
Color plate(BuildContext c) => c.plate;
bool canHover(BuildContext c) => c.canHover;
Duration motion(BuildContext c) => c.motion;
Future<T?> go<T>(BuildContext c, Widget page) => c.openPage<T>(page);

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

/// A message bubble's text: 16 px on 21 px lines, and its padding, which
/// with one line make Beeper's 41 dp bubble (Parker 12-08).
TextStyle bubbleText(Color color) =>
    type(16, FontWeight.w400, color).copyWith(height: 21 / 16);
const bubblePadding = EdgeInsets.symmetric(horizontal: 14, vertical: 10);
