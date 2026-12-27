import "package:material_ui/material_ui.dart";

import "loom_theme.dart";

/// Curated themes that ship with Loom.
///
/// [defaultThemeId] ("loom") stays first and renders Loom's canonical blue
/// palette unchanged.
const List<LoomTheme> curatedThemes = [
  LoomTheme(
    id: defaultThemeId,
    name: "Loom",
    author: "Loom",
    tagline: "Default blue",
    seed: Color(0xff415f91),
    builtIn: true,
  ),
  LoomTheme(
    id: "openbubbles",
    name: "OpenBubbles",
    author: "Loom",
    tagline: "iOS blue · Tailed",
    seed: Color(0xff006ce0),
    style: ThemePaletteStyle.fidelity,
    oled: true,
    topBarScrollTint: TopBarScrollTint.chatsOnly,
    bubbles: BubbleShapeSpec(
      style: BubbleStyleKind.tailed,
      radius: 18,
      groupedRadius: 5,
      density: BubbleDensity.compact,
    ),
    light: ThemeColorOverrides(
      accent: Color(0xff0064d6),
      surface: Color(0xffffffff),
      chrome: Color(0xfff2f2f7),
      activeTab: Color(0xffd6eaff),
      sentBubble: Color(0xff006ce0),
      sentInk: Color(0xffffffff),
      receivedBubble: Color(0xffe9e9eb),
      receivedInk: Color(0xff000000),
      ink: Color(0xff000000),
      mutedInk: Color(0xff5a5a60),
    ),
    dark: ThemeColorOverrides(
      accent: Color(0xff4da3ff),
      surface: Color(0xff000000),
      chrome: Color(0xff141416),
      activeTab: Color(0xff0a3566),
      sentBubble: Color(0xff0870e0),
      sentInk: Color(0xffffffff),
      receivedBubble: Color(0xff262629),
      receivedInk: Color(0xffffffff),
      ink: Color(0xffffffff),
      mutedInk: Color(0xffa1a1a8),
    ),
    builtIn: true,
  ),
  LoomTheme(
    id: "monochrome",
    name: "Monochrome",
    author: "Loom",
    tagline: "Editorial ink · Dots",
    seed: Color(0xff6b6b6b),
    style: ThemePaletteStyle.monochrome,
    contrast: ThemeContrast.medium,
    topBarScrollTint: TopBarScrollTint.chatsOnly,
    bubbles: BubbleShapeSpec(
      style: BubbleStyleKind.sharp,
      radius: 12,
      groupedRadius: 4,
    ),
    background: ChatBackgroundSpec(
      kind: ChatBackgroundKind.dots,
      intensity: 0.22,
    ),
    light: ThemeColorOverrides(
      accent: Color(0xff1b1b1b),
      surface: Color(0xfffafafa),
      chrome: Color(0xffefefef),
      activeTab: Color(0xffdfdfdf),
      sentBubble: Color(0xff1e1e1e),
      sentInk: Color(0xffffffff),
      receivedBubble: Color(0xffe6e6e6),
      receivedInk: Color(0xff141414),
    ),
    dark: ThemeColorOverrides(
      accent: Color(0xffececec),
      surface: Color(0xff0e0e0e),
      chrome: Color(0xff161616),
      activeTab: Color(0xff2c2c2c),
      sentBubble: Color(0xffe8e8e8),
      sentInk: Color(0xff111111),
      receivedBubble: Color(0xff242424),
      receivedInk: Color(0xfff2f2f2),
    ),
    builtIn: true,
  ),
  LoomTheme(
    id: "oled",
    name: "OLED Pitch",
    author: "Loom",
    tagline: "True black · Cobalt",
    seed: Color(0xff3b78ff),
    style: ThemePaletteStyle.vibrant,
    oled: true,
    topBarScrollTint: TopBarScrollTint.chatsOnly,
    dark: ThemeColorOverrides(
      chrome: Color(0xff0b0e14),
      activeTab: Color(0xff0e2b5c),
    ),
    builtIn: true,
  ),
  LoomTheme(
    id: "petal",
    name: "Petal",
    author: "Loom",
    tagline: "Rose · Wash",
    seed: Color(0xffb8537a),
    style: ThemePaletteStyle.fidelity,
    background: ChatBackgroundSpec(
      kind: ChatBackgroundKind.gradient,
      lightTint: Color(0xffe8a7c0),
      darkTint: Color(0xff6d2b47),
      intensity: 0.28,
    ),
    light: ThemeColorOverrides(surface: Color(0xfffcf7f9)),
    dark: ThemeColorOverrides(surface: Color(0xff151014)),
    builtIn: true,
  ),
  LoomTheme(
    id: "matcha",
    name: "Matcha",
    author: "Loom",
    tagline: "Quiet sage · Glow",
    seed: Color(0xff527a50),
    background: ChatBackgroundSpec(
      kind: ChatBackgroundKind.mesh,
      lightTint: Color(0xff9ec298),
      darkTint: Color(0xff2c5130),
      intensity: 0.3,
    ),
    light: ThemeColorOverrides(surface: Color(0xfff7f7ef)),
    dark: ThemeColorOverrides(surface: Color(0xff101511)),
    builtIn: true,
  ),
  LoomTheme(
    id: "paper",
    name: "Warm Paper",
    author: "Loom",
    tagline: "Parchment · Weave",
    seed: Color(0xffb5623d),
    style: ThemePaletteStyle.fidelity,
    bubbles: BubbleShapeSpec(radius: 16, groupedRadius: 5),
    background: ChatBackgroundSpec(
      kind: ChatBackgroundKind.diagonal,
      intensity: 0.24,
    ),
    light: ThemeColorOverrides(surface: Color(0xfff7f2e8)),
    dark: ThemeColorOverrides(surface: Color(0xff171310)),
    builtIn: true,
  ),
];

/// Looks up a built-in theme by [id], or null if it is not curated.
LoomTheme? curatedThemeById(String id) {
  for (final LoomTheme theme in curatedThemes) {
    if (theme.id == id) return theme;
  }
  return null;
}

/// Loom's default curated theme.
LoomTheme get defaultLoomTheme => curatedThemes.first;
