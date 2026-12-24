import "dart:ui" show AppLifecycleState;

import "package:flutter/foundation.dart";
import "package:flutter/services.dart";
import "package:flutter/widgets.dart" show AppLifecycleListener;
import "package:material_color_utilities/material_color_utilities.dart";
import "package:material_ui/material_ui.dart"
    show Brightness, Color, ColorScheme;
import "package:riverpod_annotation/riverpod_annotation.dart";

part "wallpaper.g.dart";

const _channel = MethodChannel("dev.petalnet.loom/wallpaper");

/// The five tonal palettes Android 12 and later make from the wallpaper, and
/// Loom's colours from them.
///
/// Android gives thirteen tones of each palette, which is every tone Material
/// 3 used before its surface container roles. The tones between them come
/// from the palette's own hue and chroma, so all the roles belong together.
@immutable
class WallpaperPalette {
  new _(this._tones);

  /// Null unless [colors] is what the Android side sends: five palettes of
  /// thirteen opaque colours, each from black to white.
  static WallpaperPalette? of(List<int>? colors) {
    if (colors == null || colors.length != 5 * TonalPalette.commonSize) {
      return null;
    }
    final List<int> tones = [for (final c in colors) c & 0xffffffff];
    return tones.every((c) => c >> 24 == 0xff)
        ? WallpaperPalette._(tones)
        : null;
  }

  final List<int> _tones;

  late final ColorScheme light = _scheme(Brightness.light);
  late final ColorScheme dark = _scheme(Brightness.dark);

  TonalPalette _palette(int i) => TonalPalette.fromList(
    _tones.sublist(
      i * TonalPalette.commonSize,
      (i + 1) * TonalPalette.commonSize,
    ),
  );

  ColorScheme _scheme(Brightness brightness) {
    final night = brightness == Brightness.dark;
    final TonalPalette primary = _palette(0);
    final TonalPalette secondary = _palette(1);
    final scheme = DynamicScheme(
      sourceColorHct: Hct.fromInt(primary.get(40)),
      variant: Variant.tonalSpot,
      isDark: night,
      primaryPalette: primary,
      secondaryPalette: secondary,
      tertiaryPalette: _palette(2),
      neutralPalette: _palette(3),
      neutralVariantPalette: _palette(4),
    );
    Color role(DynamicColor c) => Color(c.getArgb(scheme));
    final full = ColorScheme(
      brightness: brightness,
      primary: role(MaterialDynamicColors.primary),
      onPrimary: role(MaterialDynamicColors.onPrimary),
      primaryContainer: role(MaterialDynamicColors.primaryContainer),
      // A step further from its fill than Material's: a bot's notice and a
      // quote in your bubble are this ink, dimmed, and must stay readable.
      onPrimaryContainer: Color(primary.get(night ? 95 : 10)),
      primaryFixed: role(MaterialDynamicColors.primaryFixed),
      primaryFixedDim: role(MaterialDynamicColors.primaryFixedDim),
      onPrimaryFixed: role(MaterialDynamicColors.onPrimaryFixed),
      onPrimaryFixedVariant: role(MaterialDynamicColors.onPrimaryFixedVariant),
      secondary: role(MaterialDynamicColors.secondary),
      onSecondary: role(MaterialDynamicColors.onSecondary),
      secondaryContainer: role(MaterialDynamicColors.secondaryContainer),
      onSecondaryContainer: role(MaterialDynamicColors.onSecondaryContainer),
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
      onTertiaryFixedVariant: role(
        MaterialDynamicColors.onTertiaryFixedVariant,
      ),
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
      surfaceContainerLowest: role(
        MaterialDynamicColors.surfaceContainerLowest,
      ),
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
    // In light, a red, orange or grey palette leaves your bubbles, your
    // reactions and a selected row all but the colour of what is around them.
    // Those get a darker fill, and an accent that reads on it.
    if (!night && _alike(full.primaryContainer, full.surfaceContainerHigh)) {
      return full.copyWith(
        primary: Color(primary.get(30)),
        primaryContainer: Color(primary.get(82)),
        secondaryContainer: Color(secondary.get(82)),
        onSecondaryContainer: Color(secondary.get(10)),
      );
    }
    // In dark, Material's error is a pale red, the same as a red wallpaper's
    // accent. Errors then take a stronger red, so they still read as errors.
    if (night && _alike(full.error, full.primary)) {
      return full.copyWith(
        error: Color(scheme.errorPalette.get(66)),
        onError: Color(scheme.errorPalette.get(0)),
      );
    }
    return full;
  }

  @override
  bool operator ==(Object other) =>
      other is WallpaperPalette && listEquals(other._tones, _tones);

  @override
  int get hashCode => Object.hashAll(_tones);
}

/// Whether two fills would be taken for the same colour side by side. Loom's
/// own bubbles are 5.7 apart in light and 9.7 in dark.
bool _alike(Color a, Color b) =>
    Cam16.fromInt(a.toARGB32()).distance(Cam16.fromInt(b.toARGB32())) < 5;

/// Whether a colour of this HCT chroma is as good as grey. Material's own
/// colourful palettes start at 16.
bool greyish(double chroma) => chroma < 15;

/// Asks the phone for its wallpaper palette. Null where there is none: on the
/// web, and on Android before 12.
Future<WallpaperPalette?> readWallpaper() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
  try {
    return WallpaperPalette.of(await _channel.invokeListMethod<int>("read"));
  } on Object {
    return null;
  }
}

/// The palette when Loom started. `main` reads it before the first frame, as
/// it does the settings, so Loom never opens in one set of colours and then
/// changes to another.
@Riverpod(keepAlive: true)
WallpaperPalette? launchWallpaper(Ref ref) => null;

/// The phone's wallpaper palette now, or null where it has none.
@Riverpod(keepAlive: true)
class Wallpaper extends _$Wallpaper {
  @override
  WallpaperPalette? build() {
    final WallpaperPalette? launch = ref.watch(launchWallpaperProvider);
    // A phone does not gain or lose the feature while Loom runs.
    if (launch == null) return null;
    _channel.setMethodCallHandler((call) async {
      if (call.method == "changed" && call.arguments is List) {
        _take(
          WallpaperPalette.of((call.arguments as List<Object?>).cast<int>()),
        );
      }
    });
    // In case a change came while Android kept Loom from hearing of it.
    final lifecycle = AppLifecycleListener(
      onStateChange: (s) async {
        if (s == AppLifecycleState.resumed) _take(await readWallpaper());
      },
    );
    ref.onDispose(lifecycle.dispose);
    return launch;
  }

  void _take(WallpaperPalette? next) {
    if (next != null && ref.mounted) state = next;
  }
}
