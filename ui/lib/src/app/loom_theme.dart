import "dart:convert";
import "dart:ui" show lerpDouble;

import "package:material_color_utilities/material_color_utilities.dart";
import "package:material_ui/material_ui.dart";

/// Versioned identifier written into exported Loom theme JSON documents.
const loomThemeFormatVersion = "loom.theme.v1";

/// Built-in identifier for the default Loom theme.
const defaultThemeId = "loom";

/// Built-in identifier for Android 12+ dynamic wallpaper colors.
const wallpaperThemeId = "wallpaper";

/// How Material 3 derives tonal palettes from a theme's seed color.
enum ThemePaletteStyle {
  tonalSpot("Tonal", "Balanced Material palette"),
  vibrant("Vibrant", "Higher chroma accents"),
  expressive("Expressive", "Playful shifted harmonies"),
  neutral("Neutral", "Restrained low-chroma tones"),
  monochrome("Monochrome", "Pure greyscale surfaces"),
  fidelity("Fidelity", "Stays closest to the seed hue");

  new(this.label, this.description);
  final String label;
  final String description;
}

/// Contrast stepping fed into Material's dynamic color engine.
enum ThemeContrast {
  standard("Standard", 0),
  medium("Medium", 0.5),
  high("High", 1);

  new(this.label, this.level);
  final String label;
  final double level;
}

/// Shape family for chat message bubbles.
enum BubbleStyleKind {
  rounded("Rounded", "Loom tucked corners"),
  tailed("Tailed", "Curved speech tails"),
  sharp("Crisp", "Tight editorial corners");

  new(this.label, this.description);
  final String label;
  final String description;
}

/// Inner padding density for chat message bubbles.
enum BubbleDensity {
  compact("Compact", EdgeInsets.symmetric(horizontal: 12, vertical: 7)),
  standard("Standard", EdgeInsets.symmetric(horizontal: 14, vertical: 10)),
  cozy("Cozy", EdgeInsets.symmetric(horizontal: 16, vertical: 12));

  new(this.label, this.padding);
  final String label;
  final EdgeInsets padding;
}

/// Where top bars shift color when content scrolls underneath them.
enum TopBarScrollTint {
  off("Off", "Flat canvas on home and in chats"),
  chatsOnly("Chats", "Flat on home, tinted in chats"),
  everywhere("All", "Tinted on home and in chats");

  new(this.label, this.description);
  final String label;
  final String description;
}

/// Subtle surface treatment behind messages in a conversation.
enum ChatBackgroundKind {
  solid("Solid", "Plain canvas"),
  gradient("Wash", "Soft atmospheric gradient"),
  mesh("Glow", "Ambient tonal orbs"),
  dots("Dots", "Fine geometric grid"),
  diagonal("Weave", "Subtle diagonal threads");

  new(this.label, this.description);
  final String label;
  final String description;
}

/// Bubble geometry settings carried by a [LoomTheme].
@immutable
class BubbleShapeSpec {
  const new({
    this.style = BubbleStyleKind.rounded,
    this.radius = 20,
    this.groupedRadius = 6,
    this.density = BubbleDensity.standard,
  });

  new lerp(BubbleShapeSpec a, BubbleShapeSpec b, double t)
    : style = t < .5 ? a.style : b.style,
      radius = lerpDouble(a.radius, b.radius, t)!,
      groupedRadius = lerpDouble(a.groupedRadius, b.groupedRadius, t)!,
      density = t < .5 ? a.density : b.density;

  static const defaults = BubbleShapeSpec();

  final BubbleStyleKind style;
  final double radius;
  final double groupedRadius;
  final BubbleDensity density;

  BubbleShapeSpec copyWith({
    BubbleStyleKind? style,
    double? radius,
    double? groupedRadius,
    BubbleDensity? density,
  }) => BubbleShapeSpec(
    style: style ?? this.style,
    radius: radius ?? this.radius,
    groupedRadius: groupedRadius ?? this.groupedRadius,
    density: density ?? this.density,
  );

  bool get isDefault => this == defaults;

  @override
  bool operator ==(Object other) =>
      other is BubbleShapeSpec &&
      other.style == style &&
      other.radius == radius &&
      other.groupedRadius == groupedRadius &&
      other.density == density;

  @override
  int get hashCode => Object.hash(style, radius, groupedRadius, density);
}

/// Conversation canvas background settings carried by a [LoomTheme].
@immutable
class ChatBackgroundSpec {
  const new({
    this.kind = ChatBackgroundKind.solid,
    this.lightTint,
    this.darkTint,
    this.intensity = 0.32,
  });

  new lerp(ChatBackgroundSpec a, ChatBackgroundSpec b, double t)
    : kind = t < .5 ? a.kind : b.kind,
      lightTint = Color.lerp(a.lightTint, b.lightTint, t),
      darkTint = Color.lerp(a.darkTint, b.darkTint, t),
      intensity = lerpDouble(a.intensity, b.intensity, t)!;

  static const defaults = ChatBackgroundSpec();

  final ChatBackgroundKind kind;
  final Color? lightTint;
  final Color? darkTint;
  final double intensity;

  Color? tintFor({required bool night}) => night ? darkTint : lightTint;

  ChatBackgroundSpec copyWith({
    ChatBackgroundKind? kind,
    Color? lightTint,
    bool clearLightTint = false,
    Color? darkTint,
    bool clearDarkTint = false,
    double? intensity,
  }) => ChatBackgroundSpec(
    kind: kind ?? this.kind,
    lightTint: clearLightTint ? null : (lightTint ?? this.lightTint),
    darkTint: clearDarkTint ? null : (darkTint ?? this.darkTint),
    intensity: intensity ?? this.intensity,
  );

  bool get isDefault => this == defaults;

  @override
  bool operator ==(Object other) =>
      other is ChatBackgroundSpec &&
      other.kind == kind &&
      other.lightTint == lightTint &&
      other.darkTint == darkTint &&
      other.intensity == intensity;

  @override
  int get hashCode => Object.hash(kind, lightTint, darkTint, intensity);
}

/// Optional per-mode color overrides layered over the derived Material scheme.
/// Omitted inks are derived automatically for legible contrast.
@immutable
class ThemeColorOverrides {
  const new({
    this.accent,
    this.surface,
    this.chrome,
    this.topBarScroll,
    this.activeTab,
    this.sentBubble,
    this.sentInk,
    this.receivedBubble,
    this.receivedInk,
    this.ink,
    this.mutedInk,
  });

  static const empty = ThemeColorOverrides();

  final Color? accent;
  final Color? surface;
  final Color? chrome;
  final Color? topBarScroll;
  final Color? activeTab;
  final Color? sentBubble;
  final Color? sentInk;
  final Color? receivedBubble;
  final Color? receivedInk;
  final Color? ink;
  final Color? mutedInk;

  bool get isEmpty =>
      accent == null &&
      surface == null &&
      chrome == null &&
      topBarScroll == null &&
      activeTab == null &&
      sentBubble == null &&
      sentInk == null &&
      receivedBubble == null &&
      receivedInk == null &&
      ink == null &&
      mutedInk == null;

  ThemeColorOverrides copyWith({
    Color? accent,
    bool clearAccent = false,
    Color? surface,
    bool clearSurface = false,
    Color? chrome,
    bool clearChrome = false,
    Color? topBarScroll,
    bool clearTopBarScroll = false,
    Color? activeTab,
    bool clearActiveTab = false,
    Color? sentBubble,
    bool clearSentBubble = false,
    Color? sentInk,
    bool clearSentInk = false,
    Color? receivedBubble,
    bool clearReceivedBubble = false,
    Color? receivedInk,
    bool clearReceivedInk = false,
    Color? ink,
    bool clearInk = false,
    Color? mutedInk,
    bool clearMutedInk = false,
  }) => ThemeColorOverrides(
    accent: clearAccent ? null : (accent ?? this.accent),
    surface: clearSurface ? null : (surface ?? this.surface),
    chrome: clearChrome ? null : (chrome ?? this.chrome),
    topBarScroll: clearTopBarScroll
        ? null
        : (topBarScroll ?? this.topBarScroll),
    activeTab: clearActiveTab ? null : (activeTab ?? this.activeTab),
    sentBubble: clearSentBubble ? null : (sentBubble ?? this.sentBubble),
    sentInk: clearSentInk ? null : (sentInk ?? this.sentInk),
    receivedBubble: clearReceivedBubble
        ? null
        : (receivedBubble ?? this.receivedBubble),
    receivedInk: clearReceivedInk ? null : (receivedInk ?? this.receivedInk),
    ink: clearInk ? null : (ink ?? this.ink),
    mutedInk: clearMutedInk ? null : (mutedInk ?? this.mutedInk),
  );

  @override
  bool operator ==(Object other) =>
      other is ThemeColorOverrides &&
      other.accent == accent &&
      other.surface == surface &&
      other.chrome == chrome &&
      other.topBarScroll == topBarScroll &&
      other.activeTab == activeTab &&
      other.sentBubble == sentBubble &&
      other.sentInk == sentInk &&
      other.receivedBubble == receivedBubble &&
      other.receivedInk == receivedInk &&
      other.ink == ink &&
      other.mutedInk == mutedInk;

  @override
  int get hashCode => Object.hash(
    accent,
    surface,
    chrome,
    topBarScroll,
    activeTab,
    sentBubble,
    sentInk,
    receivedBubble,
    receivedInk,
    ink,
    mutedInk,
  );
}

/// Complete portable Loom theme specification.
@immutable
class LoomTheme {
  const new({
    required this.id,
    required this.name,
    required this.seed,
    this.author,
    this.tagline,
    this.style = ThemePaletteStyle.tonalSpot,
    this.contrast = ThemeContrast.standard,
    this.oled = false,
    this.topBarScrollTint = TopBarScrollTint.everywhere,
    this.bubbles = BubbleShapeSpec.defaults,
    this.background = ChatBackgroundSpec.defaults,
    this.light = ThemeColorOverrides.empty,
    this.dark = ThemeColorOverrides.empty,
    this.builtIn = false,
  });

  final String id;
  final String name;
  final String? author;
  final String? tagline;
  final Color seed;
  final ThemePaletteStyle style;
  final ThemeContrast contrast;
  final bool oled;
  final TopBarScrollTint topBarScrollTint;
  final BubbleShapeSpec bubbles;
  final ChatBackgroundSpec background;
  final ThemeColorOverrides light;
  final ThemeColorOverrides dark;
  final bool builtIn;

  ThemeColorOverrides overridesFor({required bool night}) =>
      night ? dark : light;

  LoomTheme copyWith({
    String? id,
    String? name,
    String? author,
    bool clearAuthor = false,
    String? tagline,
    bool clearTagline = false,
    Color? seed,
    ThemePaletteStyle? style,
    ThemeContrast? contrast,
    bool? oled,
    TopBarScrollTint? topBarScrollTint,
    BubbleShapeSpec? bubbles,
    ChatBackgroundSpec? background,
    ThemeColorOverrides? light,
    ThemeColorOverrides? dark,
    bool? builtIn,
  }) => LoomTheme(
    id: id ?? this.id,
    name: name ?? this.name,
    author: clearAuthor ? null : (author ?? this.author),
    tagline: clearTagline ? null : (tagline ?? this.tagline),
    seed: seed ?? this.seed,
    style: style ?? this.style,
    contrast: contrast ?? this.contrast,
    oled: oled ?? this.oled,
    topBarScrollTint: topBarScrollTint ?? this.topBarScrollTint,
    bubbles: bubbles ?? this.bubbles,
    background: background ?? this.background,
    light: light ?? this.light,
    dark: dark ?? this.dark,
    builtIn: builtIn ?? this.builtIn,
  );

  LoomTheme withOverrides({
    required bool night,
    required ThemeColorOverrides overrides,
  }) => night ? copyWith(dark: overrides) : copyWith(light: overrides);

  /// Derives the complete Material 3 [ColorScheme] for [night], applying
  /// Loom's contrast guards, optional OLED dark surfaces, and any explicit
  /// role overrides.
  ColorScheme colorScheme({required bool night}) {
    final ColorScheme base = _deriveScheme(
      seed: seed,
      style: style,
      contrast: contrast,
      night: night,
    );
    final ColorScheme surfaced = night && oled ? _applyOled(base) : base;
    return _applyOverrides(surfaced, overridesFor(night: night), night: night);
  }

  /// Resolves the [LoomChatStyle] extension values for [night].
  LoomChatStyle chatStyle({required bool night}) {
    final ColorScheme scheme = colorScheme(night: night);
    final ThemeColorOverrides over = overridesFor(night: night);
    final Color receivedInk =
        over.receivedInk ??
        (over.receivedBubble != null
            ? readableInk(
                over.receivedBubble!,
                preferred: over.ink ?? scheme.onSurface,
              )
            : scheme.onSurface);
    final Color scrolledColor = over.topBarScroll ?? scheme.surfaceContainer;
    return LoomChatStyle(
      bubbles: bubbles,
      background: background,
      receivedInk: receivedInk,
      barSurface: scheme.surfaceContainer,
      homeScrolledHeaderSurface: topBarScrollTint == TopBarScrollTint.everywhere
          ? scrolledColor
          : scheme.surface,
      chatScrolledHeaderSurface: topBarScrollTint == TopBarScrollTint.off
          ? scheme.surface
          : scrolledColor,
      night: night,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is LoomTheme &&
      other.id == id &&
      other.name == name &&
      other.author == author &&
      other.tagline == tagline &&
      other.seed == seed &&
      other.style == style &&
      other.contrast == contrast &&
      other.oled == oled &&
      other.topBarScrollTint == topBarScrollTint &&
      other.bubbles == bubbles &&
      other.background == background &&
      other.light == light &&
      other.dark == dark &&
      other.builtIn == builtIn;

  @override
  int get hashCode => Object.hash(
    id,
    name,
    author,
    tagline,
    seed,
    style,
    contrast,
    oled,
    topBarScrollTint,
    bubbles,
    background,
    light,
    dark,
    builtIn,
  );
}

/// ThemeExtension carrying non-ColorScheme chat tokens so bubble geometry,
/// density, received ink overrides, and chat backgrounds animate smoothly
/// alongside Material 3 colors.
@immutable
class LoomChatStyle extends ThemeExtension<LoomChatStyle> {
  const new({
    this.bubbles = BubbleShapeSpec.defaults,
    this.background = ChatBackgroundSpec.defaults,
    this.receivedInk,
    this.barSurface,
    this.homeScrolledHeaderSurface,
    this.chatScrolledHeaderSurface,
    this.night = true,
  });

  static const defaults = LoomChatStyle();

  final BubbleShapeSpec bubbles;
  final ChatBackgroundSpec background;
  final Color? receivedInk;

  /// Surface color for floating chrome bars (such as the inbox bottom bar) on
  /// custom/curated themes; null keeps Loom's default M3 role.
  final Color? barSurface;

  /// Surface color for the Home (inbox) top bar when content scrolls under it;
  /// null falls back to `colorScheme.surfaceContainer`.
  final Color? homeScrolledHeaderSurface;

  /// Surface color for conversation headers when messages scroll under them;
  /// null falls back to `colorScheme.surfaceContainer`.
  final Color? chatScrolledHeaderSurface;
  final bool night;

  static LoomChatStyle of(BuildContext context) =>
      Theme.of(context).extension<LoomChatStyle>() ?? defaults;

  @override
  LoomChatStyle copyWith({
    BubbleShapeSpec? bubbles,
    ChatBackgroundSpec? background,
    Color? receivedInk,
    Color? barSurface,
    Color? homeScrolledHeaderSurface,
    Color? chatScrolledHeaderSurface,
    bool? night,
  }) => LoomChatStyle(
    bubbles: bubbles ?? this.bubbles,
    background: background ?? this.background,
    receivedInk: receivedInk ?? this.receivedInk,
    barSurface: barSurface ?? this.barSurface,
    homeScrolledHeaderSurface:
        homeScrolledHeaderSurface ?? this.homeScrolledHeaderSurface,
    chatScrolledHeaderSurface:
        chatScrolledHeaderSurface ?? this.chatScrolledHeaderSurface,
    night: night ?? this.night,
  );

  @override
  LoomChatStyle lerp(covariant ThemeExtension<LoomChatStyle>? other, double t) {
    if (other is! LoomChatStyle) return this;
    return LoomChatStyle(
      bubbles: BubbleShapeSpec.lerp(bubbles, other.bubbles, t),
      background: ChatBackgroundSpec.lerp(background, other.background, t),
      receivedInk: Color.lerp(receivedInk, other.receivedInk, t),
      barSurface: Color.lerp(barSurface, other.barSurface, t),
      homeScrolledHeaderSurface: Color.lerp(
        homeScrolledHeaderSurface,
        other.homeScrolledHeaderSurface,
        t,
      ),
      chatScrolledHeaderSurface: Color.lerp(
        chatScrolledHeaderSurface,
        other.chatScrolledHeaderSurface,
        t,
      ),
      night: t < .5 ? night : other.night,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is LoomChatStyle &&
      other.bubbles == bubbles &&
      other.background == background &&
      other.receivedInk == receivedInk &&
      other.barSurface == barSurface &&
      other.homeScrolledHeaderSurface == homeScrolledHeaderSurface &&
      other.chatScrolledHeaderSurface == chatScrolledHeaderSurface &&
      other.night == night;

  @override
  int get hashCode => Object.hash(
    bubbles,
    background,
    receivedInk,
    barSurface,
    homeScrolledHeaderSurface,
    chatScrolledHeaderSurface,
    night,
  );
}

/// WCAG contrast ratio between [ink] (alpha-blended) and [ground].
double contrastRatio(Color ink, Color ground) {
  final double a = Color.alphaBlend(ink, ground).computeLuminance() + .05;
  final double b = ground.computeLuminance() + .05;
  return a > b ? a / b : b / a;
}

/// Picks a legible foreground color on [background], keeping [preferred] when
/// it already meets [minContrast].
Color readableInk(
  Color background, {
  Color? preferred,
  double minContrast = 4.5,
}) {
  if (preferred != null &&
      contrastRatio(preferred, background) >= minContrast) {
    return preferred;
  }
  final Hct bg = Hct.fromInt(background.toARGB32());
  final tinted = Color(
    Hct.from(bg.hue, bg.chroma.clamp(0, 14), bg.tone >= 52 ? 8 : 96).toInt(),
  );
  if (contrastRatio(tinted, background) >= minContrast) return tinted;
  const white = Color(0xffffffff);
  const black = Color(0xff000000);
  return contrastRatio(white, background) >= contrastRatio(black, background)
      ? white
      : black;
}

/// One contrast finding reported by [checkThemeContrast].
typedef ContrastIssue = ({String label, double ratio, double target});

/// Checks key readable pairs of [theme] in [night] mode.
List<ContrastIssue> checkThemeContrast(LoomTheme theme, {required bool night}) {
  final ColorScheme s = theme.colorScheme(night: night);
  final LoomChatStyle style = theme.chatStyle(night: night);
  final Color receivedInk = style.receivedInk ?? s.onSurface;
  final checks = <(String, Color, Color, double)>[
    ("Text on canvas", s.onSurface, s.surface, 4.5),
    ("Muted text on canvas", s.onSurfaceVariant, s.surface, 4.5),
    ("Accent on canvas", s.primary, s.surface, 3.0),
    ("Sent bubble text", s.onPrimaryContainer, s.primaryContainer, 4.5),
    ("Received bubble text", receivedInk, s.surfaceContainerHigh, 4.5),
  ];
  return [
    for (final (label, ink, ground, target) in checks)
      if (contrastRatio(ink, ground) case final double r when r < target)
        (label: label, ratio: r, target: target),
  ];
}

/// Adjusts custom overrides in [night] mode so every key pair passes WCAG AA.
LoomTheme fixThemeContrast(LoomTheme theme, {required bool night}) {
  final ColorScheme current = theme.colorScheme(night: night);
  final ThemeColorOverrides over = theme.overridesFor(night: night);
  var updated = over;
  final Color surface = current.surface;
  if (over.ink != null && contrastRatio(over.ink!, surface) < 4.5) {
    updated = updated.copyWith(clearInk: true);
  }
  if (over.mutedInk != null && contrastRatio(over.mutedInk!, surface) < 4.5) {
    updated = updated.copyWith(clearMutedInk: true);
  }
  if (over.sentInk != null &&
      contrastRatio(over.sentInk!, current.primaryContainer) < 4.5) {
    updated = updated.copyWith(sentInk: readableInk(current.primaryContainer));
  }
  if (over.receivedInk != null &&
      contrastRatio(over.receivedInk!, current.surfaceContainerHigh) < 4.5) {
    updated = updated.copyWith(
      receivedInk: readableInk(current.surfaceContainerHigh),
    );
  }
  if (over.accent != null && contrastRatio(over.accent!, surface) < 4.5) {
    final Hct hct = Hct.fromInt(over.accent!.toARGB32());
    final double targetTone = night ? 78 : 34;
    updated = updated.copyWith(
      accent: Color(Hct.from(hct.hue, hct.chroma, targetTone).toInt()),
    );
  }
  return theme.withOverrides(night: night, overrides: updated);
}

/// Formats [color] as `#RRGGBB` uppercase hex.
String formatHexColor(Color color) =>
    "#${(color.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, "0").toUpperCase()}";

/// Parses `#RGB`, `#RRGGBB`, `RRGGBB`, or `#AARRGGBB` (opaque) into a [Color].
Color? parseHexColor(String raw) {
  String s = raw.trim();
  if (s.startsWith("#")) s = s.substring(1);
  if (s.startsWith("0x") || s.startsWith("0X")) s = s.substring(2);
  if (s.length == 3) {
    s = "${s[0]}${s[0]}${s[1]}${s[1]}${s[2]}${s[2]}";
  }
  if (s.length == 6) {
    final int? rgb = int.tryParse(s, radix: 16);
    if (rgb == null) return null;
    return Color(0xff000000 | rgb);
  }
  if (s.length == 8) {
    final int? argb = int.tryParse(s, radix: 16);
    if (argb == null) return null;
    return Color(0xff000000 | (argb & 0xffffff));
  }
  return null;
}

/// Encodes [theme] into Loom's portable `loom.theme.v1` JSON format.
String encodeLoomTheme(LoomTheme theme, {bool pretty = true}) {
  final Map<String, Object?> doc = loomThemeToJson(theme);
  return pretty
      ? const JsonEncoder.withIndent("  ").convert(doc)
      : jsonEncode(doc);
}

/// Converts [theme] to a compact JSON-serializable map.
Map<String, Object?> loomThemeToJson(LoomTheme theme) {
  final map = <String, Object?>{
    "format": loomThemeFormatVersion,
    "id": theme.id,
    "name": theme.name.trim(),
    if (theme.author case final String a when a.trim().isNotEmpty)
      "author": a.trim(),
    if (theme.tagline case final String t when t.trim().isNotEmpty)
      "tagline": t.trim(),
    "seed": formatHexColor(theme.seed),
    if (theme.style != ThemePaletteStyle.tonalSpot) "style": theme.style.name,
    if (theme.contrast != ThemeContrast.standard)
      "contrast": theme.contrast.name,
    if (theme.oled) "oled": true,
    if (theme.topBarScrollTint != TopBarScrollTint.everywhere)
      "topBarScrollTint": theme.topBarScrollTint.name,
  };
  if (!theme.bubbles.isDefault) {
    map["bubbles"] = {
      if (theme.bubbles.style != BubbleStyleKind.rounded)
        "style": theme.bubbles.style.name,
      if (theme.bubbles.radius != 20)
        "radius": double.parse(theme.bubbles.radius.toStringAsFixed(1)),
      if (theme.bubbles.groupedRadius != 6)
        "groupedRadius": double.parse(
          theme.bubbles.groupedRadius.toStringAsFixed(1),
        ),
      if (theme.bubbles.density != BubbleDensity.standard)
        "density": theme.bubbles.density.name,
    };
  }
  if (!theme.background.isDefault) {
    map["background"] = {
      "kind": theme.background.kind.name,
      if (theme.background.lightTint case final Color c)
        "lightTint": formatHexColor(c),
      if (theme.background.darkTint case final Color c)
        "darkTint": formatHexColor(c),
      if (theme.background.intensity != 0.32)
        "intensity": double.parse(
          theme.background.intensity.toStringAsFixed(2),
        ),
    };
  }
  if (!theme.light.isEmpty) map["light"] = _overridesToJson(theme.light);
  if (!theme.dark.isEmpty) map["dark"] = _overridesToJson(theme.dark);
  return map;
}

/// Decodes a `loom.theme.v1` JSON string, stripping optional Markdown code
/// fences pasted from chat.
({LoomTheme? theme, String? error}) decodeLoomTheme(
  String source, {
  String? fallbackId,
}) {
  final String cleaned = _stripCodeFence(source.trim());
  if (cleaned.isEmpty) {
    return (theme: null, error: "Paste a Loom theme JSON document.");
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(cleaned);
  } on FormatException catch (e) {
    return (theme: null, error: "Invalid JSON: ${e.message}");
  }
  if (decoded is! Map<String, Object?>) {
    return (theme: null, error: "Theme must be a JSON object.");
  }
  return loomThemeFromJson(decoded, fallbackId: fallbackId);
}

/// Validates and parses a `loom.theme.v1` map into a [LoomTheme].
({LoomTheme? theme, String? error}) loomThemeFromJson(
  Map<String, Object?> map, {
  String? fallbackId,
  bool builtIn = false,
}) {
  final Object? format = map["format"];
  if (format != null && format != loomThemeFormatVersion) {
    return (
      theme: null,
      error:
          "Unsupported theme format “$format”. Expected $loomThemeFormatVersion.",
    );
  }
  final Object? rawName = map["name"];
  if (rawName is! String || rawName.trim().isEmpty) {
    return (theme: null, error: "Missing theme name.");
  }
  final String name = rawName.trim().length > 40
      ? rawName.trim().substring(0, 40)
      : rawName.trim();

  final Object? rawSeed = map["seed"];
  if (rawSeed is! String) {
    return (theme: null, error: "Missing seed color (for example #415F91).");
  }
  final Color? seed = parseHexColor(rawSeed);
  if (seed == null) {
    return (theme: null, error: "Invalid hex color for seed: “$rawSeed”.");
  }

  final Object? rawStyle = map["style"];
  final ThemePaletteStyle style;
  if (rawStyle == null) {
    style = ThemePaletteStyle.tonalSpot;
  } else if (rawStyle is String &&
      ThemePaletteStyle.values.asNameMap().containsKey(rawStyle)) {
    style = ThemePaletteStyle.values.byName(rawStyle);
  } else {
    return (theme: null, error: "Unknown palette style “$rawStyle”.");
  }

  final Object? rawContrast = map["contrast"];
  final ThemeContrast contrast;
  if (rawContrast == null) {
    contrast = ThemeContrast.standard;
  } else if (rawContrast is String &&
      ThemeContrast.values.asNameMap().containsKey(rawContrast)) {
    contrast = ThemeContrast.values.byName(rawContrast);
  } else {
    return (theme: null, error: "Unknown contrast level “$rawContrast”.");
  }

  final Object? rawOled = map["oled"];
  if (rawOled != null && rawOled is! bool) {
    return (theme: null, error: "Field “oled” must be true or false.");
  }

  final Object? rawScrollTint = map["topBarScrollTint"];
  final TopBarScrollTint scrollTint;
  if (rawScrollTint == null) {
    scrollTint = TopBarScrollTint.everywhere;
  } else if (rawScrollTint is bool) {
    scrollTint = rawScrollTint
        ? TopBarScrollTint.everywhere
        : TopBarScrollTint.off;
  } else if (rawScrollTint is String &&
      TopBarScrollTint.values.asNameMap().containsKey(rawScrollTint)) {
    scrollTint = TopBarScrollTint.values.byName(rawScrollTint);
  } else {
    return (theme: null, error: "Unknown topBarScrollTint “$rawScrollTint”.");
  }

  final ({BubbleShapeSpec? value, String? error}) bubbles = _bubblesFromJson(
    map["bubbles"],
  );
  if (bubbles.error != null) return (theme: null, error: bubbles.error);

  final ({ChatBackgroundSpec? value, String? error}) bg = _backgroundFromJson(
    map["background"],
  );
  if (bg.error != null) return (theme: null, error: bg.error);

  final ({ThemeColorOverrides? value, String? error}) light =
      _overridesFromJson(map["light"], "light");
  if (light.error != null) return (theme: null, error: light.error);

  final ({ThemeColorOverrides? value, String? error}) dark = _overridesFromJson(
    map["dark"],
    "dark",
  );
  if (dark.error != null) return (theme: null, error: dark.error);

  final String rawId = map["id"] is String ? (map["id"]! as String).trim() : "";
  final String id = rawId.isNotEmpty
      ? rawId
      : (fallbackId ?? slugifyThemeId(name));

  return (
    theme: LoomTheme(
      id: id,
      name: name,
      author:
          map["author"] is String &&
              (map["author"]! as String).trim().isNotEmpty
          ? (map["author"]! as String).trim()
          : null,
      tagline:
          map["tagline"] is String &&
              (map["tagline"]! as String).trim().isNotEmpty
          ? (map["tagline"]! as String).trim()
          : null,
      seed: seed,
      style: style,
      contrast: contrast,
      oled: rawOled as bool? ?? false,
      topBarScrollTint: scrollTint,
      bubbles: bubbles.value ?? BubbleShapeSpec.defaults,
      background: bg.value ?? ChatBackgroundSpec.defaults,
      light: light.value ?? ThemeColorOverrides.empty,
      dark: dark.value ?? ThemeColorOverrides.empty,
      builtIn: builtIn,
    ),
    error: null,
  );
}

/// Generates a clean custom theme id from [name].
String slugifyThemeId(String name, {int? suffix}) {
  final String base = name
      .toLowerCase()
      .replaceAll(RegExp("[^a-z0-9]+"), "-")
      .replaceAll(RegExp(r"^-+|-+$"), "");
  final clean = base.isEmpty ? "theme" : base;
  return suffix == null ? "custom-$clean" : "custom-$clean-$suffix";
}

String _stripCodeFence(String text) {
  if (!text.startsWith("```")) return text;
  final List<String> lines = text.split("\n");
  if (lines.length < 2) return text;
  final int end = lines.last.trim() == "```" ? lines.length - 1 : lines.length;
  return lines.sublist(1, end).join("\n").trim();
}

Map<String, Object?> _overridesToJson(ThemeColorOverrides o) => {
  if (o.accent case final Color c) "accent": formatHexColor(c),
  if (o.surface case final Color c) "surface": formatHexColor(c),
  if (o.chrome case final Color c) "chrome": formatHexColor(c),
  if (o.topBarScroll case final Color c) "topBarScroll": formatHexColor(c),
  if (o.activeTab case final Color c) "activeTab": formatHexColor(c),
  if (o.sentBubble case final Color c) "sentBubble": formatHexColor(c),
  if (o.sentInk case final Color c) "sentInk": formatHexColor(c),
  if (o.receivedBubble case final Color c) "receivedBubble": formatHexColor(c),
  if (o.receivedInk case final Color c) "receivedInk": formatHexColor(c),
  if (o.ink case final Color c) "ink": formatHexColor(c),
  if (o.mutedInk case final Color c) "mutedInk": formatHexColor(c),
};

({BubbleShapeSpec? value, String? error}) _bubblesFromJson(Object? raw) {
  if (raw == null) return (value: BubbleShapeSpec.defaults, error: null);
  if (raw is! Map<String, Object?>) {
    return (value: null, error: "Field “bubbles” must be an object.");
  }
  final Object? rawStyle = raw["style"];
  final BubbleStyleKind style;
  if (rawStyle == null) {
    style = BubbleStyleKind.rounded;
  } else if (rawStyle is String &&
      BubbleStyleKind.values.asNameMap().containsKey(rawStyle)) {
    style = BubbleStyleKind.values.byName(rawStyle);
  } else {
    return (value: null, error: "Unknown bubble style “$rawStyle”.");
  }
  final Object? rawDensity = raw["density"];
  final BubbleDensity density;
  if (rawDensity == null) {
    density = BubbleDensity.standard;
  } else if (rawDensity is String &&
      BubbleDensity.values.asNameMap().containsKey(rawDensity)) {
    density = BubbleDensity.values.byName(rawDensity);
  } else {
    return (value: null, error: "Unknown bubble density “$rawDensity”.");
  }
  final Object? rawRadius = raw["radius"];
  final double radius = rawRadius is num
      ? rawRadius.toDouble().clamp(8, 26)
      : 20;
  final Object? rawGrouped = raw["groupedRadius"];
  final double groupedRadius = rawGrouped is num
      ? rawGrouped.toDouble().clamp(2, 12)
      : 6;
  return (
    value: BubbleShapeSpec(
      style: style,
      radius: radius,
      groupedRadius: groupedRadius,
      density: density,
    ),
    error: null,
  );
}

({ChatBackgroundSpec? value, String? error}) _backgroundFromJson(Object? raw) {
  if (raw == null) return (value: ChatBackgroundSpec.defaults, error: null);
  if (raw is! Map<String, Object?>) {
    return (value: null, error: "Field “background” must be an object.");
  }
  final Object? rawKind = raw["kind"];
  final ChatBackgroundKind kind;
  if (rawKind == null) {
    kind = ChatBackgroundKind.solid;
  } else if (rawKind is String &&
      ChatBackgroundKind.values.asNameMap().containsKey(rawKind)) {
    kind = ChatBackgroundKind.values.byName(rawKind);
  } else {
    return (value: null, error: "Unknown background kind “$rawKind”.");
  }
  Color? lightTint;
  if (raw["lightTint"] case final Object v) {
    if (v is! String || (lightTint = parseHexColor(v)) == null) {
      return (
        value: null,
        error: "Invalid hex color for background.lightTint.",
      );
    }
  }
  Color? darkTint;
  if (raw["darkTint"] case final Object v) {
    if (v is! String || (darkTint = parseHexColor(v)) == null) {
      return (value: null, error: "Invalid hex color for background.darkTint.");
    }
  }
  final Object? rawIntensity = raw["intensity"];
  final double intensity = rawIntensity is num
      ? rawIntensity.toDouble().clamp(0, 1)
      : 0.32;
  return (
    value: ChatBackgroundSpec(
      kind: kind,
      lightTint: lightTint,
      darkTint: darkTint,
      intensity: intensity,
    ),
    error: null,
  );
}

({ThemeColorOverrides? value, String? error}) _overridesFromJson(
  Object? raw,
  String mode,
) {
  if (raw == null) return (value: ThemeColorOverrides.empty, error: null);
  if (raw is! Map<String, Object?>) {
    return (value: null, error: "Field “$mode” must be an object.");
  }
  Color? read(String key) {
    final Object? v = raw[key];
    if (v == null) return null;
    if (v is! String) {
      throw FormatException("Invalid hex color for $mode.$key.");
    }
    final Color? parsed = parseHexColor(v);
    if (parsed == null) {
      throw FormatException("Invalid hex color for $mode.$key: “$v”.");
    }
    return parsed;
  }

  try {
    return (
      value: ThemeColorOverrides(
        accent: read("accent"),
        surface: read("surface"),
        chrome: read("chrome"),
        topBarScroll: read("topBarScroll"),
        activeTab: read("activeTab"),
        sentBubble: read("sentBubble"),
        sentInk: read("sentInk"),
        receivedBubble: read("receivedBubble"),
        receivedInk: read("receivedInk"),
        ink: read("ink"),
        mutedInk: read("mutedInk"),
      ),
      error: null,
    );
  } on FormatException catch (e) {
    return (value: null, error: e.message);
  }
}

/// Loom's canonical dark scheme from its default blue seed (`#415F91`),
/// matched by [LoomTheme.colorScheme] when using Loom's base palette.
const loomDefaultSeed = Color(0xff415f91);
const _loomDefaultNight = ColorScheme(
  brightness: Brightness.dark,
  primary: Color(0xffadc6ff),
  onPrimary: Color(0xff002e69),
  primaryContainer: Color(0xff284777),
  onPrimaryContainer: Color(0xffd9e2ff),
  secondary: Color(0xffbec6dc),
  onSecondary: Color(0xff283141),
  secondaryContainer: Color(0xff2b3a5c),
  onSecondaryContainer: Color(0xffd9e2ff),
  tertiary: Color(0xffddbce0),
  onTertiary: Color(0xff3f2844),
  error: Color(0xffffb4ab),
  onError: Color(0xff690005),
  errorContainer: Color(0xff93000a),
  onErrorContainer: Color(0xffffdad6),
  surface: Color(0xff111318),
  onSurface: Color(0xffe2e2e9),
  onSurfaceVariant: Color(0xffc4c6cf),
  surfaceContainerLowest: Color(0xff0c0e13),
  surfaceContainerLow: Color(0xff191c20),
  surfaceContainer: Color(0xff1d2024),
  surfaceContainerHigh: Color(0xff282a2f),
  surfaceContainerHighest: Color(0xff33353a),
  outline: Color(0xff8e9099),
  outlineVariant: Color(0xff44474e),
  inverseSurface: Color(0xffe2e2e9),
  onInverseSurface: Color(0xff2e3036),
  inversePrimary: Color(0xff415f91),
);

ColorScheme _deriveScheme({
  required Color seed,
  required ThemePaletteStyle style,
  required ThemeContrast contrast,
  required bool night,
}) {
  if (seed == loomDefaultSeed &&
      style == ThemePaletteStyle.tonalSpot &&
      contrast == ThemeContrast.standard) {
    return night ? _loomDefaultNight : ColorScheme.fromSeed(seedColor: seed);
  }
  final Hct hct = Hct.fromInt(seed.toARGB32());
  final DynamicScheme scheme = switch (style) {
    ThemePaletteStyle.tonalSpot => SchemeTonalSpot(
      sourceColorHct: hct,
      isDark: night,
      contrastLevel: contrast.level,
    ),
    ThemePaletteStyle.vibrant => SchemeVibrant(
      sourceColorHct: hct,
      isDark: night,
      contrastLevel: contrast.level,
    ),
    ThemePaletteStyle.expressive => SchemeExpressive(
      sourceColorHct: hct,
      isDark: night,
      contrastLevel: contrast.level,
    ),
    ThemePaletteStyle.neutral => SchemeNeutral(
      sourceColorHct: hct,
      isDark: night,
      contrastLevel: contrast.level,
    ),
    ThemePaletteStyle.monochrome => SchemeMonochrome(
      sourceColorHct: hct,
      isDark: night,
      contrastLevel: contrast.level,
    ),
    ThemePaletteStyle.fidelity => SchemeFidelity(
      sourceColorHct: hct,
      isDark: night,
      contrastLevel: contrast.level,
    ),
  };

  Color role(DynamicColor c) => Color(c.getArgb(scheme));
  final TonalPalette primary = scheme.primaryPalette;
  final TonalPalette secondary = scheme.secondaryPalette;
  final Color rawPrimaryContainer = role(
    MaterialDynamicColors.primaryContainer,
  );
  final Color rawOnPrimaryContainer = role(
    MaterialDynamicColors.onPrimaryContainer,
  );
  final Color primaryContainerInk = readableInk(
    rawPrimaryContainer,
    preferred:
        contrastRatio(
              Color(primary.get(night ? 95 : 10)),
              rawPrimaryContainer,
            ) >=
            5.5
        ? Color(primary.get(night ? 95 : 10))
        : rawOnPrimaryContainer,
    minContrast: 5.5,
  );

  // Keep the bottom bar's active pill and selected rows faithful to the
  // theme's own primary hue rather than M3's hue-shifted secondary palette.
  final activePill = Color(primary.get(night ? 24 : 88));
  final Color activePillInk = readableInk(
    activePill,
    preferred: Color(primary.get(night ? 92 : 12)),
    minContrast: 5.5,
  );

  final full = ColorScheme(
    brightness: night ? Brightness.dark : Brightness.light,
    primary: role(MaterialDynamicColors.primary),
    onPrimary: role(MaterialDynamicColors.onPrimary),
    primaryContainer: rawPrimaryContainer,
    onPrimaryContainer: primaryContainerInk,
    primaryFixed: role(MaterialDynamicColors.primaryFixed),
    primaryFixedDim: role(MaterialDynamicColors.primaryFixedDim),
    onPrimaryFixed: role(MaterialDynamicColors.onPrimaryFixed),
    onPrimaryFixedVariant: role(MaterialDynamicColors.onPrimaryFixedVariant),
    secondary: role(MaterialDynamicColors.secondary),
    onSecondary: role(MaterialDynamicColors.onSecondary),
    secondaryContainer: activePill,
    onSecondaryContainer: activePillInk,
    secondaryFixed: role(MaterialDynamicColors.secondaryFixed),
    secondaryFixedDim: role(MaterialDynamicColors.secondaryFixedDim),
    onSecondaryFixed: role(MaterialDynamicColors.onSecondaryFixed),
    onSecondaryFixedVariant: role(
      MaterialDynamicColors.onSecondaryFixedVariant,
    ),
    tertiary: role(MaterialDynamicColors.tertiary),
    onTertiary: role(MaterialDynamicColors.onTertiary),
    tertiaryContainer: role(MaterialDynamicColors.tertiaryContainer),
    onTertiaryContainer: role(MaterialDynamicColors.onTertiaryContainer),
    tertiaryFixed: role(MaterialDynamicColors.tertiaryFixed),
    tertiaryFixedDim: role(MaterialDynamicColors.tertiaryFixedDim),
    onTertiaryFixed: role(MaterialDynamicColors.onTertiaryFixed),
    onTertiaryFixedVariant: role(MaterialDynamicColors.onTertiaryFixedVariant),
    error: role(MaterialDynamicColors.error),
    onError: role(MaterialDynamicColors.onError),
    errorContainer: role(MaterialDynamicColors.errorContainer),
    onErrorContainer: role(MaterialDynamicColors.onErrorContainer),
    outline: role(MaterialDynamicColors.outline),
    outlineVariant: role(MaterialDynamicColors.outlineVariant),
    surface: role(MaterialDynamicColors.surface),
    onSurface: role(MaterialDynamicColors.onSurface),
    surfaceDim: role(MaterialDynamicColors.surfaceDim),
    surfaceBright: role(MaterialDynamicColors.surfaceBright),
    surfaceContainerLowest: role(MaterialDynamicColors.surfaceContainerLowest),
    surfaceContainerLow: role(MaterialDynamicColors.surfaceContainerLow),
    surfaceContainer: role(MaterialDynamicColors.surfaceContainer),
    surfaceContainerHigh: role(MaterialDynamicColors.surfaceContainerHigh),
    surfaceContainerHighest: role(
      MaterialDynamicColors.surfaceContainerHighest,
    ),
    onSurfaceVariant: role(MaterialDynamicColors.onSurfaceVariant),
    inverseSurface: role(MaterialDynamicColors.inverseSurface),
    onInverseSurface: role(MaterialDynamicColors.inverseOnSurface),
    inversePrimary: role(MaterialDynamicColors.inversePrimary),
    shadow: role(MaterialDynamicColors.shadow),
    scrim: role(MaterialDynamicColors.scrim),
    surfaceTint: role(MaterialDynamicColors.primary),
  );

  var guarded = full;
  // Same bubble-separation guard as WallpaperPalette: in light mode, warm or
  // grey palettes can leave primaryContainer nearly identical to
  // surfaceContainerHigh.
  if (!night &&
      _tooAlike(guarded.primaryContainer, guarded.surfaceContainerHigh)) {
    guarded = guarded.copyWith(
      primary: Color(primary.get(30)),
      primaryContainer: Color(primary.get(82)),
      onPrimaryContainer: Color(primary.get(10)),
      secondaryContainer: Color(secondary.get(82)),
      onSecondaryContainer: Color(secondary.get(10)),
    );
  }
  // In dark mode, keep error visually distinct from red accents.
  if (night && _tooAlike(guarded.error, guarded.primary)) {
    guarded = guarded.copyWith(
      error: Color(scheme.errorPalette.get(66)),
      onError: Color(scheme.errorPalette.get(0)),
    );
  }
  return guarded;
}

ColorScheme _applyOled(ColorScheme s) {
  final Hct base = Hct.fromInt(s.surface.toARGB32());
  final double chroma = base.chroma.clamp(0, 4);
  Color tone(double t) => Color(Hct.from(base.hue, chroma, t).toInt());
  return s.copyWith(
    surface: const Color(0xff000000),
    surfaceDim: const Color(0xff000000),
    surfaceContainerLowest: const Color(0xff000000),
    surfaceContainerLow: tone(4),
    surfaceContainer: tone(6),
    surfaceContainerHigh: tone(11),
    surfaceContainerHighest: tone(15),
    surfaceBright: tone(18),
    outlineVariant: tone(20),
  );
}

ColorScheme _applyOverrides(
  ColorScheme base,
  ThemeColorOverrides over, {
  required bool night,
}) {
  if (over.isEmpty) return base;
  var s = base;

  if (over.surface case final Color surface) {
    final Hct hct = Hct.fromInt(surface.toARGB32());
    final double c = hct.chroma.clamp(0, 12);
    Color step(double delta) =>
        Color(Hct.from(hct.hue, c, (hct.tone + delta).clamp(0, 100)).toInt());
    s = s.copyWith(
      surface: surface,
      surfaceDim: night ? surface : step(-6),
      surfaceBright: night ? step(18) : surface,
      surfaceContainerLowest: night ? step(-3) : step(2),
      surfaceContainerLow: night ? step(4) : step(-2),
      surfaceContainer: over.chrome ?? (night ? step(8) : step(-4.5)),
      surfaceContainerHigh:
          over.receivedBubble ?? (night ? step(13) : step(-8)),
      surfaceContainerHighest: night ? step(18) : step(-11),
      outlineVariant: night ? step(22) : step(-16),
    );
  }

  if (over.chrome case final Color chrome) {
    final Hct hct = Hct.fromInt(chrome.toARGB32());
    final double c = hct.chroma.clamp(0, 14);
    Color step(double delta) =>
        Color(Hct.from(hct.hue, c, (hct.tone + delta).clamp(0, 100)).toInt());
    s = s.copyWith(
      surfaceContainer: chrome,
      surfaceContainerLow: over.surface != null
          ? Color.lerp(s.surface, chrome, .55)!
          : step(night ? -4 : 3),
      surfaceContainerHigh: over.receivedBubble ?? step(night ? 5 : -4),
      surfaceContainerHighest: step(night ? 10 : -7),
    );
  }

  if (over.ink case final Color ink) {
    s = s.copyWith(onSurface: ink);
  } else if (over.surface != null) {
    s = s.copyWith(onSurface: readableInk(s.surface, preferred: s.onSurface));
  }

  if (over.mutedInk case final Color muted) {
    s = s.copyWith(onSurfaceVariant: muted);
  } else if (over.surface != null) {
    final Color blended = Color.lerp(s.onSurface, s.surface, .28)!;
    s = s.copyWith(
      onSurfaceVariant: readableInk(s.surfaceContainer, preferred: blended),
    );
  }

  if (over.accent case final Color accent) {
    final Hct hct = Hct.fromInt(accent.toARGB32());
    final selBg = Color(
      Hct.from(hct.hue, hct.chroma.clamp(0, 48), night ? 25 : 88).toInt(),
    );
    s = s.copyWith(
      primary: accent,
      surfaceTint: accent,
      onPrimary: readableInk(accent),
      secondaryContainer: over.activeTab ?? selBg,
      onSecondaryContainer: readableInk(over.activeTab ?? selBg),
    );
  }

  if (over.activeTab case final Color tab) {
    s = s.copyWith(
      secondaryContainer: tab,
      onSecondaryContainer: readableInk(tab),
    );
  }

  if (over.sentBubble case final Color sent) {
    final Color sentInk =
        over.sentInk ?? readableInk(sent, preferred: s.onPrimaryContainer);
    s = s.copyWith(primaryContainer: sent, onPrimaryContainer: sentInk);
  } else if (over.sentInk case final Color sentInk) {
    s = s.copyWith(onPrimaryContainer: sentInk);
  }

  if (over.receivedBubble case final Color received) {
    s = s.copyWith(surfaceContainerHigh: received);
  }

  return s;
}

bool _tooAlike(Color a, Color b) =>
    Cam16.fromInt(a.toARGB32()).distance(Cam16.fromInt(b.toARGB32())) < 5;
