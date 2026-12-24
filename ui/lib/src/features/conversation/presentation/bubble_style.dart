import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";

/// A message bubble's text: 16 px on 21 px lines, and its padding, which
/// with one line make Beeper's 41 dp bubble (Parker 12-08).
TextStyle bubbleText(Color color) =>
    type(16, FontWeight.w400, color).copyWith(height: 21 / 16);
const bubblePadding = EdgeInsets.symmetric(horizontal: 14, vertical: 10);

// Bubbles use M3 roles, per the mocks: yours primaryContainer, theirs
// surfaceContainerHigh.
Color sentFill(BuildContext c) => Theme.of(c).colorScheme.primaryContainer;
Color receivedFill(BuildContext c) =>
    Theme.of(c).colorScheme.surfaceContainerHigh;
