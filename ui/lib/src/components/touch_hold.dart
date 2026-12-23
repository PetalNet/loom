import "dart:async";

import "package:flutter/foundation.dart";
import "package:flutter/gestures.dart" show PointerDeviceKind;
import "package:material_ui/material_ui.dart";

/// A long press for a finger or stylus only. A mouse right-clicks instead, so
/// holding its button does nothing here.
class TouchHold extends StatelessWidget {
  const new({required this.onHold, required this.child, super.key});

  /// Null takes no hold.
  final VoidCallback? onHold;
  final Widget child;

  @override
  Widget build(BuildContext context) => GestureDetector(
    supportedDevices: const {
      PointerDeviceKind.touch,
      PointerDeviceKind.stylus,
      PointerDeviceKind.invertedStylus,
      PointerDeviceKind.unknown,
    },
    onLongPress: onHold == null
        ? null
        : () {
            unawaited(Feedback.forLongPress(context));
            onHold!();
          },
    child: child,
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(ObjectFlagProperty<VoidCallback?>.has("onHold", onHold));
  }
}
