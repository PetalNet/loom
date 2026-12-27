import "package:material_ui/material_ui.dart";

import "../../../app/loom_theme.dart";
import "../../../app/theme.dart";

/// A message bubble's text: 16 px on 21 px lines, and its padding, which
/// with one line make Beeper's 41 dp bubble (Parker 12-08).
TextStyle bubbleText(Color color) =>
    type(16, FontWeight.w400, color).copyWith(height: 21 / 16);
const bubblePadding = EdgeInsets.symmetric(horizontal: 14, vertical: 10);

/// Active theme's bubble inner padding, respecting [BubbleDensity].
EdgeInsets bubblePaddingOf(BuildContext c) =>
    LoomChatStyle.of(c).bubbles.density.padding;

/// A message of only emoji: large, and drawn without a bubble.
TextStyle emojiText(Color color) =>
    type(40, FontWeight.w400, color).copyWith(height: 1.2);

// Bubbles use M3 roles, per the mocks: yours primaryContainer, theirs
// surfaceContainerHigh.
Color sentFill(BuildContext c) => Theme.of(c).colorScheme.primaryContainer;
Color receivedFill(BuildContext c) =>
    Theme.of(c).colorScheme.surfaceContainerHigh;
Color receivedInk(BuildContext c) =>
    LoomChatStyle.of(c).receivedInk ?? Theme.of(c).colorScheme.onSurface;
