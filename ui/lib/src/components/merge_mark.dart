import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DoubleProperty,
        IterableProperty,
        StringProperty;
import "package:material_ui/material_ui.dart";

import "../features/session/domain/session.dart";
import "identity.dart";
import "network_mark.dart";

/// What stands for a merge of networks: the icon chosen for it, or else its
/// networks' marks side by side.
class MergeMark extends StatelessWidget {
  const new({
    required this.networks,
    this.icon = "",
    this.size = 20,
    super.key,
  });
  final Iterable<Network> networks;
  final String icon;
  final double size;

  @override
  Widget build(BuildContext c) => icon.isNotEmpty
      ? customMark(icon, networks.first, size)
      : Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 2,
          children: [for (final n in networks) Mark(n, size: size)],
        );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(IterableProperty<Network>("networks", networks))
      ..add(StringProperty("icon", icon))
      ..add(DoubleProperty("size", size));
  }
}
