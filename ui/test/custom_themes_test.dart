import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart";
import "package:loom_ui_shell/src/app/curated_themes.dart";
import "package:loom_ui_shell/src/app/loom_theme.dart";
import "package:loom_ui_shell/src/app/theme.dart";
import "package:loom_ui_shell/src/app/theme_store.dart";
import "package:loom_ui_shell/src/app/wallpaper.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/settings/presentation/settings_page.dart";
import "package:loom_ui_shell/src/features/settings/presentation/theme_editor.dart";
import "package:loom_ui_shell/src/features/settings/presentation/theme_picker.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:material_color_utilities/hct/cam16.dart";
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

void main() {
  group("loom.theme.v1 format", () {
    test("round-trips every curated theme cleanly", () {
      for (final LoomTheme preset in curatedThemes) {
        final String encoded = encodeLoomTheme(preset);
        final ({LoomTheme? theme, String? error}) decoded = decodeLoomTheme(
          encoded,
        );
        check(decoded.error).isNull();
        check(decoded.theme).isNotNull();
        check(decoded.theme!.copyWith(builtIn: true)).equals(preset);
      }
    });

    test(
      "round-trips a full custom theme with overrides, tails, and background",
      () {
        const custom = LoomTheme(
          id: "custom-midnight",
          name: "Midnight Glass",
          author: "Alex",
          seed: Color(0xff3c78d8),
          style: ThemePaletteStyle.vibrant,
          contrast: ThemeContrast.medium,
          oled: true,
          topBarScrollTint: TopBarScrollTint.chatsOnly,
          bubbles: BubbleShapeSpec(
            style: BubbleStyleKind.tailed,
            radius: 17,
            groupedRadius: 5,
            density: BubbleDensity.cozy,
          ),
          background: ChatBackgroundSpec(
            kind: ChatBackgroundKind.mesh,
            lightTint: Color(0xff99bbff),
            darkTint: Color(0xff1e3a66),
            intensity: 0.45,
          ),
          light: ThemeColorOverrides(
            accent: Color(0xff1a56c4),
            sentBubble: Color(0xffd7e5ff),
            receivedBubble: Color(0xffeaeef5),
          ),
          dark: ThemeColorOverrides(
            surface: Color(0xff000000),
            topBarScroll: Color(0xff091326),
            activeTab: Color(0xff102c5c),
            sentBubble: Color(0xff0b5fd6),
            sentInk: Color(0xffffffff),
          ),
        );

        final String json = encodeLoomTheme(custom);
        final ({LoomTheme? theme, String? error}) decoded = decodeLoomTheme(
          "```json\n$json\n```",
        );
        check(decoded.error).isNull();
        check(decoded.theme).equals(custom);
      },
    );

    test("reports clear errors for malformed theme JSON", () {
      check(decodeLoomTheme("").error).isNotNull();
      check(decodeLoomTheme("not json").error).isNotNull();
      check(decodeLoomTheme("[]").error).isNotNull();
      check(
        decodeLoomTheme(
          '{"format":"loom.theme.v99","name":"X","seed":"#112233"}',
        ).error,
      ).isNotNull();
      check(decodeLoomTheme('{"seed":"#112233"}').error).isNotNull();
      check(decodeLoomTheme('{"name":"X","seed":"blue"}').error).isNotNull();
      check(
        decodeLoomTheme('{"name":"X","seed":"#112233","style":"neon"}').error,
      ).isNotNull();
      check(
        decodeLoomTheme(
          '{"name":"X","seed":"#112233","bubbles":{"style":"cloud"}}',
        ).error,
      ).isNotNull();
      check(
        decodeLoomTheme(
          '{"name":"X","seed":"#112233","background":{"kind":"stars"}}',
        ).error,
      ).isNotNull();
      check(
        decodeLoomTheme(
          '{"name":"X","seed":"#112233","dark":{"sentBubble":"nope"}}',
        ).error,
      ).isNotNull();
    });

    test("parses shorthand and full hex colors", () {
      check(parseHexColor("#abc")).equals(const Color(0xffaabbcc));
      check(parseHexColor("415f91")).equals(const Color(0xff415f91));
      check(parseHexColor("#80415F91")).equals(const Color(0xff415f91));
      check(parseHexColor("zzzzzz")).isNull();
    });
  });

  group("curated themes", () {
    test("every curated theme passes contrast checks in light and dark", () {
      for (final LoomTheme preset in curatedThemes) {
        for (final night in [false, true]) {
          final List<ContrastIssue> issues = checkThemeContrast(
            preset,
            night: night,
          );
          check(
            because: "${preset.name} (${night ? "dark" : "light"}): $issues",
            issues,
          ).isEmpty();

          final ThemeData resolved = theme(
            night: night,
            custom: preset.id == defaultThemeId ? null : preset,
          );
          final ColorScheme s = resolved.colorScheme;
          final double bubbleGap = Cam16.fromInt(s.primaryContainer.toARGB32())
              .distance(Cam16.fromInt(s.surfaceContainerHigh.toARGB32()));
          check(
            because:
                "${preset.name} (${night ? "dark" : "light"}) bubbles too alike ($bubbleGap)",
            bubbleGap,
          ).isGreaterThan(5);
        }
      }
    });

    test("OpenBubbles has iOS speech tails and true dark OLED surface", () {
      final LoomTheme ob = curatedThemeById("openbubbles")!;
      check(ob.bubbles.style).equals(BubbleStyleKind.tailed);
      check(ob.topBarScrollTint).equals(TopBarScrollTint.chatsOnly);
      check(ob.chatStyle(night: true).homeScrolledHeaderSurface)
          .equals(const Color(0xff000000));
      check(ob.chatStyle(night: true).chatScrolledHeaderSurface)
          .equals(const Color(0xff141416));
      check(ob.colorScheme(night: true).surface)
          .equals(const Color(0xff000000));
      check(ob.colorScheme(night: false).surface)
          .equals(const Color(0xffffffff));
    });

    test("Monochrome Ink uses monochrome palette and crisp bubbles", () {
      final LoomTheme mono = curatedThemeById("monochrome")!;
      check(mono.style).equals(ThemePaletteStyle.monochrome);
      check(mono.bubbles.style).equals(BubbleStyleKind.sharp);
      check(mono.background.kind).equals(ChatBackgroundKind.dots);
    });

    test("OLED Pitch uses true black dark surface", () {
      final LoomTheme oled = curatedThemeById("oled")!;
      check(oled.oled).isTrue();
      check(oled.colorScheme(night: true).surface)
          .equals(const Color(0xff000000));
    });

    test("fixThemeContrast repairs illegible custom overrides", () {
      const broken = LoomTheme(
        id: "custom-broken",
        name: "Broken",
        seed: Color(0xff415f91),
        dark: ThemeColorOverrides(
          surface: Color(0xff111111),
          sentBubble: Color(0xffffffff),
          sentInk: Color(0xffeeeeee),
          accent: Color(0xff181818),
        ),
      );
      check(checkThemeContrast(broken, night: true)).isNotEmpty();
      final LoomTheme fixed = fixThemeContrast(broken, night: true);
      check(checkThemeContrast(fixed, night: true)).isEmpty();
    });
  });

  group("device-local theme store", () {
    test(
      "persists selection, custom CRUD, duplicate, and JSON import",
      () async {
        SharedPreferences.setMockInitialValues({});
        final SharedPreferences store = await SharedPreferences.getInstance();
        ProviderContainer open() => ProviderContainer.test(
          overrides: [deviceSettingsProvider.overrideWithValue(store)],
        );

        final ProviderContainer first = open();
        await first.read(themeStoreProvider.notifier).select("openbubbles");
        await store.reload();

        final ProviderContainer second = open();
        check(second.read(themeStoreProvider).selectedId).equals("openbubbles");

        const mine = LoomTheme(
          id: "custom-forest",
          name: "Forest",
          seed: Color(0xff2e6b4f),
          background: ChatBackgroundSpec(kind: ChatBackgroundKind.diagonal),
        );
        final LoomTheme saved = await second
            .read(themeStoreProvider.notifier)
            .saveCustom(mine);
        check(second.read(themeStoreProvider).selectedId).equals(saved.id);
        check(second.read(themeStoreProvider).custom).length.equals(1);

        final LoomTheme dup = await second
            .read(themeStoreProvider.notifier)
            .duplicate(saved);
        check(dup.id).not((it) => it.equals(saved.id));
        check(second.read(themeStoreProvider).custom).length.equals(2);

        // Importing a theme whose JSON carries a reserved built-in id gets a
        // safe custom id and never overwrites the built-in.
        final ({LoomTheme? theme, String? error}) imported = await second
            .read(themeStoreProvider.notifier)
            .importJson(encodeLoomTheme(curatedThemeById("monochrome")!));
        check(imported.error).isNull();
        check(imported.theme!.id).not((it) => it.equals("monochrome"));

        await store.reload();
        final ProviderContainer third = open();
        check(third.read(themeStoreProvider).custom).length.equals(3);
        check(third.read(themeStoreProvider).selectedId)
            .equals(imported.theme!.id);

        await third
            .read(themeStoreProvider.notifier)
            .deleteCustom(imported.theme!.id);
        check(third.read(themeStoreProvider).selectedId).equals(defaultThemeId);
        check(third.read(themeStoreProvider).custom).length.equals(2);
      },
    );
  });

  group("Appearance UI & editor", () {
    testWidgets(
      "picking OpenBubbles applies tails and dark OLED surface live",
      (t) async {
        SharedPreferences.setMockInitialValues({"preferences.night": true});
        final SharedPreferences store = await SharedPreferences.getInstance();
        await t.pumpWidget(
          ProviderScope(
            overrides: [
              deviceSettingsProvider.overrideWithValue(store),
              launchWallpaperProvider.overrideWithValue(null),
              accountProvider.overrideWithBuild((_, _) => null),
            ],
            child: const LoomApp(),
          ),
        );
        await t.pumpAndSettle();

        final ProviderContainer scope = ProviderScope.containerOf(
          t.element(find.byType(LoomApp)),
        );
        await scope.read(themeStoreProvider.notifier).select("openbubbles");
        await t.pumpAndSettle();

        final ThemeData applied = Theme.of(
          t.element(find.byType(Scaffold).first),
        );
        check(applied.colorScheme.surface).equals(const Color(0xff000000));
        check(applied.extension<LoomChatStyle>()!.bubbles.style)
            .equals(BubbleStyleKind.tailed);
      },
    );

    testWidgets("Appearance shows curated themes and creates a custom theme", (
      t,
    ) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(420, 900);
      addTearDown(t.view.reset);

      SharedPreferences.setMockInitialValues({});
      final SharedPreferences store = await SharedPreferences.getInstance();
      final session = MockLoom();
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            ...previewOverrides(session),
            deviceSettingsProvider.overrideWithValue(store),
            launchWallpaperProvider.overrideWithValue(null),
          ],
          child: MaterialApp(
            theme: theme(night: true),
            home: const SettingsPage(initialPage: "themes"),
          ),
        ),
      );
      await t.pumpAndSettle();

      check(find.text("OpenBubbles")).findsOne();
      check(find.text("Monochrome")).findsOne();
      check(find.text("OLED Pitch")).findsOne();
      check(find.byKey(const ValueKey("theme-card-wallpaper"))).findsNothing();

      await t.dragUntilVisible(
        find.text("Create custom theme"),
        find.byType(CustomScrollView).last,
        const Offset(0, -250),
      );
      await t.pumpAndSettle();
      await t.tap(find.text("Create custom theme"));
      await t.pumpAndSettle();

      check(find.byType(ThemeEditorPage)).findsOne();
      await t.enterText(find.byType(TextField).first, "Sunset Loom");
      await t.tap(find.text("Save"));
      await t.pumpAndSettle();

      check(find.text("Your themes")).findsOne();
      check(find.text("Sunset Loom")).findsOne();
    });

    testWidgets("Import theme dialog validates and imports JSON", (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(420, 900);
      addTearDown(t.view.reset);

      SharedPreferences.setMockInitialValues({});
      final SharedPreferences store = await SharedPreferences.getInstance();
      final session = MockLoom();
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            ...previewOverrides(session),
            deviceSettingsProvider.overrideWithValue(store),
            launchWallpaperProvider.overrideWithValue(null),
          ],
          child: MaterialApp(
            theme: theme(night: true),
            home: const SettingsPage(initialPage: "themes"),
          ),
        ),
      );
      await t.pumpAndSettle();

      await t.dragUntilVisible(
        find.text("Import theme"),
        find.byType(CustomScrollView).last,
        const Offset(0, -250),
      );
      await t.pumpAndSettle();
      await t.tap(find.text("Import theme"));
      await t.pumpAndSettle();

      await t.enterText(find.byType(TextField).last, "{bad json");
      await t.pump();
      check(find.textContaining("Invalid JSON")).findsOne();

      const valid =
          '{"format":"loom.theme.v1","name":"Imported Ocean","seed":"#1f7a8c","bubbles":{"style":"tailed"}}';
      await t.enterText(find.byType(TextField).last, valid);
      await t.pump();
      await t.tap(find.widgetWithText(FilledButton, "Import"));
      await t.pumpAndSettle();

      check(find.text("Imported Ocean")).findsOne();
      check(find.byType(ThemeSwatchCard)).findsAny();
    });
  });
}
