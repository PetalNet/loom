import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/app/wallpaper.dart";
import "package:material_color_utilities/material_color_utilities.dart";

/// What the Android side sends for a wallpaper, in the styles a phone offers.
List<int> wallpaperColors(DynamicScheme s) => [
  for (final p in [
    s.primaryPalette,
    s.secondaryPalette,
    s.tertiaryPalette,
    s.neutralPalette,
    s.neutralVariantPalette,
  ])
    // As signed 32-bit ints, the way Kotlin has them.
    ...p.asList.map((c) => c.toSigned(32)),
];

DynamicScheme _of(
  int seed,
  DynamicScheme Function({
    required Hct sourceColorHct,
    required bool isDark,
    required double contrastLevel,
  })
  style,
) => style(sourceColorHct: Hct.fromInt(seed), isDark: false, contrastLevel: 0);

/// Wallpapers far from Loom's blue and from each other.
final wallpapers = <String, List<int>>{
  "green": wallpaperColors(_of(0xff3a7d2c, SchemeTonalSpot.new)),
  "yellow": wallpaperColors(_of(0xffe6c200, SchemeVibrant.new)),
  "purple": wallpaperColors(_of(0xff8a2be2, SchemeExpressive.new)),
  "soft red": wallpaperColors(_of(0xffd01010, SchemeTonalSpot.new)),
  "strong red": wallpaperColors(_of(0xffff0000, SchemeVibrant.new)),
  "near grey": wallpaperColors(_of(0xff7a7c80, SchemeNeutral.new)),
  "grey": wallpaperColors(_of(0xff808080, SchemeMonochrome.new)),
};

WallpaperPalette palette(String name) => WallpaperPalette.of(wallpapers[name])!;

const _channel = MethodChannel("dev.petalnet.loom/wallpaper");

/// Answers for the phone until the test ends.
void phoneAnswers(WidgetTester t, List<int>? Function() colors) {
  t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    _channel,
    (call) async => colors(),
  );
  addTearDown(
    () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _channel,
      null,
    ),
  );
}

/// The phone has a new wallpaper.
Future<void> phoneChanges(WidgetTester t, List<int> colors) =>
    t.binding.defaultBinaryMessenger.handlePlatformMessage(
      _channel.name,
      _channel.codec.encodeMethodCall(MethodCall("changed", colors)),
      (_) {},
    );
