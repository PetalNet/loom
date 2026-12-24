import "package:flutter/foundation.dart";
import "package:material_ui/material_ui.dart";

import "../app/theme.dart";

class Section extends StatelessWidget {
  const new(this.label, {this.detail, this.inset = 20, super.key});
  final String label;
  final String? detail;

  /// The space on each side, to line the label up with the rows below it.
  final double inset;

  @override
  Widget build(BuildContext c) => Padding(
    padding: EdgeInsets.fromLTRB(inset, 20, inset, 10),
    child: Row(
      children: [
        Text(label, style: type(13, FontWeight.w600, c.muted)),
        const SizedBox(width: 12),
        const Spacer(),
        if (detail != null) ...[
          const SizedBox(width: 12),
          Text(
            detail!,
            style: type(12, FontWeight.w400, c.muted).merge(figures),
          ),
        ],
      ],
    ),
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("label", label))
      ..add(StringProperty("detail", detail))
      ..add(DoubleProperty("inset", inset));
  }
}
