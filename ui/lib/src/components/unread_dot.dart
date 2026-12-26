import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, StringProperty;
import "package:material_ui/material_ui.dart";

/// Something here is unread, where there is no room or need for a number.
class UnreadDot extends StatelessWidget {
  const new({this.label = "Unread", super.key});

  /// What a screen reader says.
  final String label;

  @override
  Widget build(BuildContext c) => Semantics(
    label: label,
    child: Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(
        color: Theme.of(c).colorScheme.primary,
        shape: BoxShape.circle,
      ),
    ),
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(StringProperty("label", label));
  }
}
