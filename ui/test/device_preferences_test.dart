import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/settings/application/preferences.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:shared_preferences/shared_preferences.dart";

void main() {
  test("appearance and haptics survive restart independently", () async {
    SharedPreferences.setMockInitialValues({});
    final SharedPreferences store = await SharedPreferences.getInstance();
    ProviderContainer launch() => ProviderContainer.test(
      overrides: [deviceSettingsProvider.overrideWithValue(store)],
    );
    final ProviderContainer app = launch();
    check(app.read(preferencesProvider))
        .equals((night: true, system: false, haptics: true, wallpaper: true));
    await app.read(preferencesProvider.notifier).themeMode(night: false);
    await app.read(preferencesProvider.notifier).tactile(haptics: false);
    await store.reload();
    final ProviderContainer reopened = launch();
    check(reopened.read(preferencesProvider))
        .equals((night: false, system: false, haptics: false, wallpaper: true));
    await reopened.read(preferencesProvider.notifier).themeMode(night: true);
    await store.reload();
    check(launch().read(preferencesProvider))
        .equals((night: true, system: false, haptics: false, wallpaper: true));
  });

  test("following the system theme keeps the earlier dark choice", () async {
    SharedPreferences.setMockInitialValues({});
    final SharedPreferences store = await SharedPreferences.getInstance();
    ProviderContainer launch() => ProviderContainer.test(
      overrides: [deviceSettingsProvider.overrideWithValue(store)],
    );
    final ProviderContainer app = launch();
    await app.read(preferencesProvider.notifier).themeMode(night: false);
    await app.read(preferencesProvider.notifier).followSystem(system: true);
    await store.reload();
    final ProviderContainer reopened = launch();
    check(reopened.read(preferencesProvider))
        .equals((night: false, system: true, haptics: true, wallpaper: true));
    await reopened
        .read(preferencesProvider.notifier)
        .followSystem(system: false);
    check(reopened.read(preferencesProvider))
        .equals((night: false, system: false, haptics: true, wallpaper: true));
  });
}
