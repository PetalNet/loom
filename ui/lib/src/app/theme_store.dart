import "dart:convert";

import "package:flutter/foundation.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:shared_preferences/shared_preferences.dart";

import "../features/settings/application/preferences.dart";
import "../shared/storage.dart";
import "curated_themes.dart";
import "loom_theme.dart";
import "wallpaper.dart";

/// Snapshot of the device-local theme selection and saved custom themes.
@immutable
class ThemeLibraryState {
  const new({this.selectedId, this.custom = const []});

  /// Explicitly chosen theme id, or null when following the initial default
  /// (Wallpaper on Android 12+, otherwise Loom).
  final String? selectedId;

  /// User-created and imported custom themes stored locally on this device.
  final List<LoomTheme> custom;

  LoomTheme? customById(String id) {
    for (final LoomTheme theme in custom) {
      if (theme.id == id) return theme;
    }
    return null;
  }

  /// Resolves the effective selection id given whether a device [wallpaper]
  /// palette is present and the legacy [wallpaperPref] flag.
  String effectiveId({
    required bool wallpaperPref,
    required WallpaperPalette? wallpaper,
  }) {
    final String? chosen = selectedId;
    if (chosen == null || chosen == wallpaperThemeId) {
      return wallpaperPref && wallpaper != null
          ? wallpaperThemeId
          : defaultThemeId;
    }
    if (customById(chosen) != null || curatedThemeById(chosen) != null) {
      return chosen;
    }
    return defaultThemeId;
  }

  /// Resolves the active theme inputs for `theme(...)`.
  ({String id, LoomTheme? custom, WallpaperPalette? wallpaper}) resolve({
    required bool wallpaperPref,
    required WallpaperPalette? wallpaper,
  }) {
    final String id = effectiveId(
      wallpaperPref: wallpaperPref,
      wallpaper: wallpaper,
    );
    if (id == wallpaperThemeId && wallpaper != null) {
      return (id: id, custom: null, wallpaper: wallpaper);
    }
    final LoomTheme resolved =
        customById(id) ?? curatedThemeById(id) ?? defaultLoomTheme;
    return (
      id: resolved.id,
      custom: resolved.id == defaultThemeId ? null : resolved,
      wallpaper: null,
    );
  }

  /// Display name of the active theme for Appearance subtitles.
  String activeLabel({
    required bool wallpaperPref,
    required WallpaperPalette? wallpaper,
  }) {
    final String id = effectiveId(
      wallpaperPref: wallpaperPref,
      wallpaper: wallpaper,
    );
    if (id == wallpaperThemeId) return "Wallpaper";
    return (customById(id) ?? curatedThemeById(id) ?? defaultLoomTheme).name;
  }

  @override
  bool operator ==(Object other) =>
      other is ThemeLibraryState &&
      other.selectedId == selectedId &&
      listEquals(other.custom, custom);

  @override
  int get hashCode => Object.hash(selectedId, Object.hashAll(custom));
}

/// Device-local theme catalog and selection backed by [SharedPreferences].
final NotifierProvider<ThemeStore, ThemeLibraryState> themeStoreProvider =
    NotifierProvider<ThemeStore, ThemeLibraryState>(ThemeStore.new);

class ThemeStore extends Notifier<ThemeLibraryState> {
  static const _selectedKey = "themes.selected";
  static const _customKey = "themes.custom";

  @override
  ThemeLibraryState build() {
    final SharedPreferences? store = ref.watch(deviceSettingsProvider);
    final String? selected = store?.getString(_selectedKey);
    final String? rawCustom = store?.getString(_customKey);
    return ThemeLibraryState(
      selectedId: selected,
      custom: _decodeCustomList(rawCustom),
    );
  }

  /// Selects a curated, wallpaper, or custom theme by [id].
  Future<void> select(String id) async {
    state = ThemeLibraryState(selectedId: id, custom: state.custom);
    final SharedPreferences? store = ref.read(deviceSettingsProvider);
    await store?.setString(_selectedKey, id);
    await ref
        .read(preferencesProvider.notifier)
        .wallpaperColors(on: id == wallpaperThemeId);
  }

  /// Saves a new or edited custom [theme] locally and optionally activates it.
  Future<LoomTheme> saveCustom(LoomTheme theme, {bool activate = true}) async {
    final String cleanId = _safeCustomId(theme.id, theme.name);
    final LoomTheme saved = theme.copyWith(id: cleanId, builtIn: false);
    final List<LoomTheme> next = [
      for (final existing in state.custom)
        if (existing.id != saved.id) existing,
      saved,
    ];
    final String? nextSelected = activate ? saved.id : state.selectedId;
    state = ThemeLibraryState(selectedId: nextSelected, custom: next);
    await _persistCustom(next);
    if (activate) {
      await ref.read(deviceSettingsProvider)?.setString(_selectedKey, saved.id);
      await ref.read(preferencesProvider.notifier).wallpaperColors(on: false);
    }
    return saved;
  }

  /// Deletes a saved custom theme by [id]. If active, returns to Loom default.
  Future<void> deleteCustom(String id) async {
    final List<LoomTheme> next = [
      for (final existing in state.custom)
        if (existing.id != id) existing,
    ];
    final wasSelected = state.selectedId == id;
    final String? nextSelected = wasSelected
        ? defaultThemeId
        : state.selectedId;
    state = ThemeLibraryState(selectedId: nextSelected, custom: next);
    await _persistCustom(next);
    if (wasSelected) {
      await ref
          .read(deviceSettingsProvider)
          ?.setString(_selectedKey, defaultThemeId);
    }
  }

  /// Creates an editable copy of [source] with a unique custom id.
  Future<LoomTheme> duplicate(LoomTheme source, {bool activate = true}) {
    final String baseName = source.name.endsWith(" copy")
        ? source.name
        : "${source.name} copy";
    final String name = baseName.length > 40
        ? baseName.substring(0, 40)
        : baseName;
    final String id = uniqueCustomId(name);
    return saveCustom(
      source.copyWith(id: id, name: name, builtIn: false, clearTagline: true),
      activate: activate,
    );
  }

  /// Imports a `loom.theme.v1` JSON document into the local custom library.
  Future<({LoomTheme? theme, String? error})> importJson(
    String source, {
    bool activate = true,
  }) async {
    final ({LoomTheme? theme, String? error}) parsed = decodeLoomTheme(source);
    if (parsed.error != null || parsed.theme == null) return parsed;
    final LoomTheme raw = parsed.theme!;
    final String id = uniqueCustomId(raw.name);
    final LoomTheme saved = await saveCustom(
      raw.copyWith(id: id, builtIn: false),
      activate: activate,
    );
    return (theme: saved, error: null);
  }

  /// Generates a custom theme id that does not collide with built-ins or
  /// existing custom themes.
  String uniqueCustomId(String name) {
    final Set<String> taken = {
      wallpaperThemeId,
      for (final t in curatedThemes) t.id,
      for (final t in state.custom) t.id,
    };
    String candidate = slugifyThemeId(name);
    var n = 2;
    while (taken.contains(candidate)) {
      candidate = slugifyThemeId(name, suffix: n++);
    }
    return candidate;
  }

  String _safeCustomId(String id, String name) {
    final bool reserved =
        id.isEmpty || id == wallpaperThemeId || curatedThemeById(id) != null;
    return reserved ? uniqueCustomId(name) : id;
  }

  Future<void> _persistCustom(List<LoomTheme> themes) async {
    final SharedPreferences? store = ref.read(deviceSettingsProvider);
    if (store == null) return;
    final String encoded = jsonEncode([
      for (final theme in themes) loomThemeToJson(theme),
    ]);
    await store.setString(_customKey, encoded);
  }

  static List<LoomTheme> _decodeCustomList(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is! List<Object?>) return const [];
      final out = <LoomTheme>[];
      final seen = <String>{};
      for (final Object? item in decoded) {
        if (item is! Map<String, Object?>) continue;
        final ({LoomTheme? theme, String? error}) parsed = loomThemeFromJson(
          item,
        );
        if (parsed.theme case final LoomTheme t when seen.add(t.id)) {
          out.add(t);
        }
      }
      return out;
    } on FormatException {
      return const [];
    }
  }
}
