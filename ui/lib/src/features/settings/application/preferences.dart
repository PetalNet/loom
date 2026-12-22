import "dart:async";

import "package:flutter/services.dart";
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../../shared/storage.dart";

part "preferences.g.dart";

enum NetworkOption { inAll, icon, colour, notifications, servers }

@Riverpod(keepAlive: true)
class Preferences extends _$Preferences {
  static const _night = "preferences.night";
  static const _haptics = "preferences.haptics";

  @override
  ({bool night, bool haptics}) build() {
    final store = ref.watch(deviceSettingsProvider);
    return (
      night: store?.getBool(_night) ?? true,
      haptics: store?.getBool(_haptics) ?? true,
    );
  }

  Future<void> themeMode({required bool night}) async {
    state = (night: night, haptics: state.haptics);
    await ref.read(deviceSettingsProvider)?.setBool(_night, night);
  }

  Future<void> tactile({required bool haptics}) async {
    state = (night: state.night, haptics: haptics);
    await ref.read(deviceSettingsProvider)?.setBool(_haptics, haptics);
  }

  void tick() {
    if (state.haptics) unawaited(HapticFeedback.selectionClick());
  }
}
