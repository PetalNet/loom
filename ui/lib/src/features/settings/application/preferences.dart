import "dart:async";

import "package:flutter/services.dart";
import "package:riverpod_annotation/riverpod_annotation.dart";
import "package:shared_preferences/shared_preferences.dart";

import "../../../shared/storage.dart";

part "preferences.g.dart";

enum NetworkOption { inAll, icon, colour, notifications, servers }

@Riverpod(keepAlive: true)
class Preferences extends _$Preferences {
  static const _night = "preferences.night";
  static const _system = "preferences.systemTheme";
  static const _haptics = "preferences.haptics";
  static const _wallpaper = "preferences.wallpaper";

  /// `system` follows the device's light or dark theme and overrides `night`,
  /// which is kept so turning it off returns to the earlier choice.
  ///
  /// `wallpaper` takes Loom's colours from the phone's wallpaper. It is kept
  /// on this device, as the others are: the palette belongs to the phone. On
  /// unless turned off, and without effect where there is no palette.
  @override
  ({bool night, bool system, bool haptics, bool wallpaper}) build() {
    final SharedPreferences? store = ref.watch(deviceSettingsProvider);
    return (
      night: store?.getBool(_night) ?? true,
      system: store?.getBool(_system) ?? false,
      haptics: store?.getBool(_haptics) ?? true,
      wallpaper: store?.getBool(_wallpaper) ?? true,
    );
  }

  Future<void> themeMode({required bool night}) async {
    state = (
      night: night,
      system: state.system,
      haptics: state.haptics,
      wallpaper: state.wallpaper,
    );
    await ref.read(deviceSettingsProvider)?.setBool(_night, night);
  }

  Future<void> followSystem({required bool system}) async {
    state = (
      night: state.night,
      system: system,
      haptics: state.haptics,
      wallpaper: state.wallpaper,
    );
    await ref.read(deviceSettingsProvider)?.setBool(_system, system);
  }

  Future<void> tactile({required bool haptics}) async {
    state = (
      night: state.night,
      system: state.system,
      haptics: haptics,
      wallpaper: state.wallpaper,
    );
    await ref.read(deviceSettingsProvider)?.setBool(_haptics, haptics);
  }

  Future<void> wallpaperColors({required bool on}) async {
    state = (
      night: state.night,
      system: state.system,
      haptics: state.haptics,
      wallpaper: on,
    );
    await ref.read(deviceSettingsProvider)?.setBool(_wallpaper, on);
  }

  void tick() {
    if (state.haptics) unawaited(HapticFeedback.selectionClick());
  }
}
