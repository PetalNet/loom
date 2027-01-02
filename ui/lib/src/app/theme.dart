import "dart:async";

import "package:flutter/foundation.dart";
import "package:flutter/physics.dart";
import "package:material_ui/material_ui.dart";

import "../features/session/domain/session.dart";
import "loom_theme.dart";
import "wallpaper.dart";

const blue = Color(0xff2d6cf6);
const chipInk = Color(0xff111111);
const textFamily = "Schibsted Grotesk";
// Bundled Noto Color Emoji subset for quick reactions; other emoji use the
// renderer or platform's color emoji fallback.
const emojiFamily = "Loom Reaction Emoji";
const figures = TextStyle(
  fontFamily: textFamily,
  fontFeatures: [FontFeature.tabularFigures()],
);

/// M3 Expressive's bouncy spring, near enough: goes past the end and back.
const springy = Cubic(.34, 1.56, .64, 1);

/// The design spec's `--ease-swift`: a quick ease-out that settles without
/// going past the end. For changes of colour and small moves.
const swift = Cubic(.22, 1, .36, 1);

// The motion values docs/motion.md specifies, with where each comes from.

/// Moves a small part between two places, such as the bottom bar's marker:
/// M3's default spatial spring, damped so that only the speed a finger gave it
/// ever takes it past the end.
final moveSpring = SpringDescription.withDampingRatio(mass: 1, stiffness: 700);

/// Moves a whole page, such as Search under a pull: M3's slow spatial spring,
/// damped the same way.
final pageSpring = SpringDescription.withDampingRatio(mass: 1, stiffness: 300);

/// Fades and recolours where a spring fits better than a duration. It never
/// goes past the end.
const SpringDescription fadeSpring = Springs.standardDefaultEffects;

/// When a spring from 0 to 1 is over: too near the end for the last step to
/// show. All it moves then lands on that frame.
const springRest = Tolerance(distance: .002, velocity: .05);

/// [spring] from [from] to exactly [to], starting at [speed] a second.
SpringSimulation springTo(
  SpringDescription spring,
  double from,
  double to, {
  double speed = 0,
}) => SpringSimulation(
  spring,
  from,
  to,
  speed,
  snapToEnd: true,
  tolerance: springRest,
);

/// The curves of a fade through nothing: what goes speeds up, over
/// [LoomContext.leaveMotion], and what comes slows down, over
/// [LoomContext.enterMotion].
const Curve easeLeave = Curves.easeIn;
const Curve easeEnter = Curves.easeOutCubic;

/// M3's expanded width class: from here on the inbox and the conversation sit
/// side by side. It decides layout only: what a mouse and keyboard can do goes
/// by [LoomContext.canHover], at every width. A computer's narrower window has
/// a layout of its own, [LoomContext.hasRail].
const wide = 840.0;

/// M3's vertical menu: 16 dp corners, and 48 dp rows whose highlight sits
/// 4 dp inside the menu and 4 dp from the next.
const menuShape = RoundedRectangleBorder(
  borderRadius: BorderRadius.all(Radius.circular(16)),
);
const menuPadding = EdgeInsets.symmetric(horizontal: 4, vertical: 2);

/// The highlight's corners: 4 dp, and 12 dp at the menu's ends to follow its
/// own.
BorderRadius menuItemRadius({bool first = false, bool last = false}) =>
    BorderRadius.vertical(
      top: Radius.circular(first ? 12 : 4),
      bottom: Radius.circular(last ? 12 : 4),
    );

/// Names what a page shows, such as one person's profile, for
/// [LoomContext.openPage] to keep it open only once.
@immutable
class Screen {
  const new(this.kind, this.ids);
  final String kind;

  /// Every id the subject goes by. Two screens are the same when they share
  /// one.
  final Set<String> ids;

  bool sameAs(Screen other) =>
      kind == other.kind && ids.any(other.ids.contains);
}

/// The pages each navigator has open that name their [Screen].
final _screens = Expando<List<(Route<Object?>, Screen)>>();

/// Theme and layout facts read from a context, such as `c.muted`.
extension LoomContext on BuildContext {
  bool get dark => Theme.of(this).brightness == Brightness.dark;
  Color get muted => Theme.of(this).colorScheme.onSurfaceVariant;

  /// Material 3's shadow at elevation [level], 1 or 2: its key and its ambient
  /// light, as in Material Web.
  List<BoxShadow> elevation(int level) {
    final Color shadow = Theme.of(this).colorScheme.shadow;
    return [
      BoxShadow(
        color: shadow.withValues(alpha: .3),
        offset: const Offset(0, 1),
        blurRadius: 2,
      ),
      BoxShadow(
        color: shadow.withValues(alpha: .15),
        offset: Offset(0, level.toDouble()),
        blurRadius: 3.0 * level,
        spreadRadius: level.toDouble(),
      ),
    ];
  }

  /// See [onComputer].
  bool get canHover => onComputer;

  /// What a press, and the press that opens a menu, are called here.
  String get tap => canHover ? "Click" : "Tap";
  String get hold => canHover ? "Right-click" : "Long-press";

  Duration get motion => MediaQuery.disableAnimationsOf(this)
      ? Duration.zero
      : const Duration(milliseconds: 180);

  /// [duration] for an animated widget whose colours come from the theme.
  /// Zero while the theme itself is changing: the widget would chase each
  /// frame's colour and turn only after everything around it.
  Duration withTheme(Duration duration) =>
      dependOnInheritedWidgetOfExactType<_ThemeChanging>()?.changing ?? false
      ? Duration.zero
      : duration;

  /// For [springy] changes of shape, which need time to settle.
  Duration get springMotion => motion * 2;

  /// The two halves of a fade through nothing. See [easeLeave].
  Duration get leaveMotion => motion * .5;
  Duration get enterMotion => motion * 1.2;

  /// At least [wide]: the inbox and the conversation side by side.
  bool get isWide => MediaQuery.sizeOf(this).width >= wide;

  /// A computer's window too narrow for the sidebar: the conversation beside
  /// a rail of faces, with the inbox in a panel over it.
  bool get hasRail => canHover && !isWide;

  /// The conversation has a pane of its own, beside the inbox or the rail,
  /// which a chat opens in. Without one a chat is a page over the inbox.
  bool get hasPane => canHover || isWide;

  /// Pushes [page] with Loom's fade-and-scale route.
  ///
  /// A page that names its [screen] is only ever open once: an earlier page
  /// of the same screen leaves the stack as this one opens, so going back
  /// never passes through a screen twice (#391).
  Future<T?> openPage<T>(Widget page, {Screen? screen}) {
    final NavigatorState nav = Navigator.of(this);
    final route = PageRouteBuilder<T>(
      transitionDuration: MediaQuery.disableAnimationsOf(this)
          ? Duration.zero
          : const Duration(milliseconds: 220),
      reverseTransitionDuration: motion,
      pageBuilder: (_, _, _) => page,
      transitionsBuilder: (_, a, _, child) => FadeTransition(
        opacity: CurvedAnimation(parent: a, curve: Curves.fastOutSlowIn),
        child: ScaleTransition(
          scale: Tween<double>(
            begin: .97,
            end: 1,
          ).animate(CurvedAnimation(parent: a, curve: Curves.easeOutBack)),
          child: child,
        ),
      ),
    );
    final Future<T?> pushed = nav.push<T>(route);
    if (screen != null) {
      final List<(Route<Object?>, Screen)> open = _screens[nav] ??= [];
      // The earlier page is under the one that opened this, so it leaves
      // unseen.
      for (final (old, shown) in open.toList()) {
        if (!old.isActive) {
          open.remove((old, shown));
        } else if (shown.sameAs(screen)) {
          open.remove((old, shown));
          nav.removeRoute(old);
        }
      }
      open.add((route, screen));
    }
    return pushed;
  }
}

/// A person's colour for their name, quotes and fallback avatars.
const _nameHues = [
  Color(0xff8ab4f8), // sky
  Color(0xfff48fb1), // rose
  Color(0xff81c995), // mint
  Color(0xfff6ad7b), // peach
  Color(0xffc58af9), // lavender
  Color(0xfffdd663), // amber
  Color(0xff78d9ec), // cyan
  Color(0xffff8a80), // coral
  Color(0xffaed581), // lime
  Color(0xffe1a6f7), // orchid
];

// Android Contacts' LetterTileDrawable uses the absolute Java String hash
// modulo the palette length. Keep the signed 32-bit wrap on web and native.
Color nameHue(String id) {
  var hash = 0;
  for (final int unit in id.codeUnits) {
    hash = (31 * hash + unit).toSigned(32);
  }
  return _nameHues[hash.abs() % _nameHues.length];
}

const initialInk = Color(0xff111318);

/// A computer, with a pointer that hovers and a keyboard, at any window
/// size: not a phone or tablet (on the web, defaultTargetPlatform is the
/// browser's OS).
bool get onComputer =>
    defaultTargetPlatform != TargetPlatform.android &&
    defaultTargetPlatform != TargetPlatform.iOS;

/// The Material theme of the locked mocks (Parker 12-02 20:06 and 00:56: M3
/// roles, not hand-picked colours). Dark is the mocks' tonal scheme from the
/// Loom blue seed; light is the same seed's M3 light scheme.
const _seed = Color(0xff415f91);
const _night = ColorScheme(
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

/// With [wallpaper], the same theme in the phone's own colours. With [custom],
/// a curated or user-crafted [LoomTheme].
ThemeData theme({
  required bool night,
  WallpaperPalette? wallpaper,
  LoomTheme? custom,
}) {
  final ColorScheme scheme = switch ((wallpaper, custom)) {
    (final WallpaperPalette palette, null) =>
      night ? palette.dark : palette.light,
    (_, final LoomTheme t) when t.id != defaultThemeId => t.colorScheme(
      night: night,
    ),
    _ => night ? _night : ColorScheme.fromSeed(seedColor: _seed),
  };
  final LoomChatStyle chatStyle = custom != null && custom.id != defaultThemeId
      ? custom.chatStyle(night: night)
      : LoomChatStyle(night: night);
  return ThemeData(
    colorScheme: scheme,
    extensions: [chatStyle],
    fontFamily: textFamily,
    fontFamilyFallback: const [emojiFamily],
    scaffoldBackgroundColor: scheme.surface,
    // M3's state layers: onSurface at 8% for hover, 10% for focus and press
    // (buttons use their own content colour through their styles). Left out,
    // the last three are Material 2's greys. Ink clips to each element's own
    // shape; hover never splashes.
    hoverColor: scheme.onSurface.withValues(alpha: .08),
    focusColor: scheme.onSurface.withValues(alpha: .1),
    highlightColor: scheme.onSurface.withValues(alpha: .1),
    splashColor: scheme.onSurface.withValues(alpha: .1),
    // Ripples answer a finger. On a computer a press only fills the element.
    splashFactory: onComputer ? NoSplash.splashFactory : null,
    listTileTheme: ListTileThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
    ),
    // Stock widgets take the locked mocks' shapes (stock1–3): menus in the
    // long-press menu's surface, pill fields like the composer, pill buttons.
    popupMenuTheme: PopupMenuThemeData(
      color: scheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      elevation: 3,
      shape: menuShape,
      menuPadding: menuPadding,
      textStyle: type(14, FontWeight.w400, scheme.onSurface),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainer,
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      hintStyle: type(15, FontWeight.w400, scheme.onSurfaceVariant),
      floatingLabelBehavior: FloatingLabelBehavior.never,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(24),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(24),
        borderSide: BorderSide(color: scheme.primary, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(24),
        borderSide: BorderSide(color: scheme.error),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(24),
        borderSide: BorderSide(color: scheme.error, width: 1.5),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 48),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(
          fontFamily: textFamily,
          fontSize: 14,
          fontWeight: FontWeight.w600,
          height: 1.43,
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(64, 48),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(
          fontFamily: textFamily,
          fontSize: 14,
          fontWeight: FontWeight.w600,
          height: 1.43,
        ),
      ),
    ),
    // Selection as in smartcopy2: a primary wash and primary handles.
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: scheme.primary,
      selectionColor: scheme.primary.withValues(alpha: .35),
      selectionHandleColor: scheme.primary,
    ),
    switchTheme: const SwitchThemeData(
      thumbIcon: WidgetStatePropertyAll(null),
      trackOutlineWidth: WidgetStatePropertyAll(1.5),
    ),
  );
}

/// Knows when the app's own colours are changing, for
/// [LoomContext.withTheme]. Sits right under the app's theme.
class ThemeChange extends StatefulWidget {
  const new({required this.child, super.key});
  final Widget child;

  @override
  State<ThemeChange> createState() => _ThemeChangeState();
}

class _ThemeChangeState extends State<ThemeChange> {
  ColorScheme? _colors;

  /// Whether the colours of this frame differ from the last one's.
  bool _changing = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ColorScheme colors = Theme.of(context).colorScheme;
    final ColorScheme? before = _colors;
    _colors = colors;
    if (before == null || before == colors) return;
    _changing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _changing = false);
    });
  }

  @override
  Widget build(BuildContext c) =>
      _ThemeChanging(changing: _changing, child: widget.child);
}

class _ThemeChanging extends InheritedWidget {
  const new({required this.changing, required super.child});
  final bool changing;

  @override
  bool updateShouldNotify(_ThemeChanging old) => changing != old.changing;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(
      FlagProperty("changing", value: changing, ifTrue: "changing"),
    );
  }
}

TextStyle type(
  double size, [
  FontWeight weight = FontWeight.w400,
  Color? color,
]) => TextStyle(fontSize: size, fontWeight: weight, color: color, height: 1.24);

/// The network's brand colour, used only for its name in the composer label
/// (D4, locked 12-02 23:58); everything else uses ColorScheme roles.
Color ink(Network n) => switch (n) {
  Network.matrix => const Color(0xffe2e2e9),
  Network.chat => const Color(0xff34a853),
  Network.discord => const Color(0xff8c9eff),
  Network.instagram => const Color(0xffe1306c),
  Network.voice => const Color(0xff34a853),
  _ => const Color(0xffc4c6cf),
};
