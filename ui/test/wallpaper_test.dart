import "package:checks/checks.dart";
import "package:flutter/foundation.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart";
import "package:loom_ui_shell/src/app/theme.dart";
import "package:loom_ui_shell/src/app/wallpaper.dart";
import "package:loom_ui_shell/src/components/deferred.dart";
import "package:loom_ui_shell/src/features/conversation/domain/chat_trust.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/tapback.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/trust_lock.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/inbox_page.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/settings/application/preferences.dart";
import "package:loom_ui_shell/src/features/settings/presentation/settings_page.dart";
import "package:loom_ui_shell/src/features/settings/presentation/theme_picker.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:material_color_utilities/hct/cam16.dart";
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

import "wallpaper_fake.dart";

const _setting = "Use wallpaper colors";

/// Every role, in one order.
List<Color> _roles(ColorScheme s) => [
  s.primary, s.onPrimary, s.primaryContainer, s.onPrimaryContainer, //
  s.primaryFixed, s.primaryFixedDim, s.onPrimaryFixed, s.onPrimaryFixedVariant,
  s.secondary, s.onSecondary, s.secondaryContainer, s.onSecondaryContainer,
  s.secondaryFixed, s.secondaryFixedDim, s.onSecondaryFixed,
  s.onSecondaryFixedVariant,
  s.tertiary, s.onTertiary, s.tertiaryContainer, s.onTertiaryContainer,
  s.tertiaryFixed, s.tertiaryFixedDim, s.onTertiaryFixed,
  s.onTertiaryFixedVariant,
  s.error, s.onError, s.errorContainer, s.onErrorContainer,
  s.surface, s.onSurface, s.onSurfaceVariant, s.surfaceDim, s.surfaceBright,
  s.surfaceContainerLowest, s.surfaceContainerLow, s.surfaceContainer,
  s.surfaceContainerHigh, s.surfaceContainerHighest,
  s.outline, s.outlineVariant, s.shadow, s.scrim,
  s.inverseSurface, s.onInverseSurface, s.inversePrimary, s.surfaceTint,
];

String _hex(ColorScheme s) =>
    _roles(s).map((c) => c.toARGB32().toRadixString(16).substring(2)).join(" ");

/// WCAG contrast of [ink] over [ground].
double _contrast(Color ink, Color ground) {
  final double a = Color.alphaBlend(ink, ground).computeLuminance() + .05;
  final double b = ground.computeLuminance() + .05;
  return a > b ? a / b : b / a;
}

ProviderContainer _scope(WidgetTester t) =>
    ProviderScope.containerOf(t.element(find.byType(LoomApp)));

/// Loom as `main` starts it: the settings and the palette are read first.
Future<void> _launch(
  WidgetTester t,
  SharedPreferences store, {
  MockLoom? session,
}) async {
  final WallpaperPalette? launch = await readWallpaper();
  await t.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        deviceSettingsProvider.overrideWithValue(store),
        launchWallpaperProvider.overrideWithValue(launch),
        if (session == null)
          accountProvider.overrideWithBuild((_, _) => null)
        else
          ...previewOverrides(session),
      ],
      child: const LoomApp(),
    ),
  );
}

ColorScheme _shown(WidgetTester t) =>
    Theme.of(t.element(find.byType(Scaffold).first)).colorScheme;

/// The colours of the first frame: for use right after [_launch], which pumps
/// one.
ColorScheme _first(WidgetTester t) =>
    Theme.of(t.element(find.byType(Navigator).first)).colorScheme;

void main() {
  group("off", () {
    test("both themes are exactly Loom's own", () {
      check(_hex(theme(night: false).colorScheme)).equals(_loomLight);
      check(_hex(theme(night: true).colorScheme)).equals(_loomDark);
    });

    for (final night in [false, true]) {
      final mode = night ? "dark" : "light";
      final String loom = night ? _loomDark : _loomLight;

      testWidgets("turning it off is kept, from the first frame, $mode", (
        t,
      ) async {
        SharedPreferences.setMockInitialValues({"preferences.night": night});
        final SharedPreferences store = await SharedPreferences.getInstance();
        phoneAnswers(t, () => wallpapers["green"]);
        await _launch(t, store);
        await _scope(t)
            .read(preferencesProvider.notifier)
            .wallpaperColors(on: false);
        await t.pumpAndSettle();
        check(_hex(_shown(t))).equals(loom);
        await t.pumpWidget(const SizedBox());
        await store.reload();

        await _launch(t, store);
        check(_hex(_first(t))).equals(loom);
        await t.pumpAndSettle();
        check(_hex(_shown(t))).equals(loom);
      });

      testWidgets("without a palette Loom looks as it always has, $mode", (
        t,
      ) async {
        SharedPreferences.setMockInitialValues({"preferences.night": night});
        phoneAnswers(t, () => null);
        await _launch(t, await SharedPreferences.getInstance());
        check(_hex(_first(t))).equals(loom);
        await t.pumpAndSettle();
        check(_hex(_shown(t))).equals(loom);
      });
    }
  });

  group("the palette", () {
    test("is refused unless it is five whole tonal palettes", () {
      check(WallpaperPalette.of(null)).isNull();
      check(WallpaperPalette.of([])).isNull();
      check(WallpaperPalette.of(List.filled(65, 0))).isNull();
      check(WallpaperPalette.of(wallpapers["green"]!.sublist(1))).isNull();
    });

    // Flutter's own scheme for the same seed is the reference for every role,
    // the surface containers included. Only the ink on your bubbles differs.
    for (final night in [false, true]) {
      test("sets every role as Material does, ${night ? "dark" : "light"}", () {
        const seed = Color(0xff3a7d2c);
        final ThemeData own = theme(night: night, wallpaper: palette("green"));
        final material = ColorScheme.fromSeed(
          seedColor: seed,
          brightness: own.brightness,
        );
        for (final (i, (a, b)) in _roles(
          own.colorScheme,
        ).zip(_roles(material)).indexed) {
          if (i == 3) continue;
          for (final (x, y) in [(a.r, b.r), (a.g, b.g), (a.b, b.b)]) {
            check(
              because: "role $i is $a, not $b",
              (x - y).abs(),
            ).isLessThan(3.5 / 255);
          }
        }
      });
    }
  });

  group("text is readable", () {
    for (final String name in wallpapers.keys) {
      for (final night in [false, true]) {
        test("on $name, ${night ? "dark" : "light"}", () {
          final ColorScheme s = theme(
            night: night,
            wallpaper: palette(name),
          ).colorScheme;
          final Map<String, Color> grounds = {
            "surface": s.surface,
            "lowest": s.surfaceContainerLowest,
            "low": s.surfaceContainerLow,
            "container": s.surfaceContainer,
            "high": s.surfaceContainerHigh,
            "highest": s.surfaceContainerHighest,
          };
          final pairs = <String, (Color, Color)>{
            for (final MapEntry(:key, :value) in grounds.entries) ...{
              "text on $key": (s.onSurface, value),
              "muted on $key": (s.onSurfaceVariant, value),
              "accent on $key": (s.primary, value),
              "error on $key": (s.error, value),
            },
            "own bubble": (s.onPrimaryContainer, s.primaryContainer),
            "own notice": (
              s.onPrimaryContainer.withValues(alpha: .72),
              s.primaryContainer,
            ),
            "selected": (s.onSecondaryContainer, s.secondaryContainer),
            "muted on selected": (s.onSurfaceVariant, s.secondaryContainer),
            "text on selected": (s.onSurface, s.secondaryContainer),
            "accent on selected": (s.primary, s.secondaryContainer),
            "tertiary": (s.onTertiaryContainer, s.tertiaryContainer),
            "button": (s.onPrimary, s.primary),
            "error button": (s.onError, s.error),
            "error panel": (s.onErrorContainer, s.errorContainer),
            "inverse": (s.onInverseSurface, s.inverseSurface),
          };
          for (final MapEntry(:key, value: (ink, ground)) in pairs.entries) {
            check(
              because: "$key: $ink on $ground",
              _contrast(ink, ground),
            ).isGreaterOrEqual(4.5);
          }
          // Sender names keep each person's own hue, made for dark.
          if (night) {
            for (var i = 0; i < 40; i++) {
              check(_contrast(nameHue("@person$i:example.org"), s.surface))
                  .isGreaterOrEqual(4.5);
            }
          }
        });

        test("your bubble and an error stand out on $name, "
            "${night ? "dark" : "light"}", () {
          final ColorScheme s = theme(
            night: night,
            wallpaper: palette(name),
          ).colorScheme;
          double apart(Color a, Color b) =>
              Cam16.fromInt(a.toARGB32()).distance(Cam16.fromInt(b.toARGB32()));
          // Loom's own light bubbles are 5.7 apart.
          check(apart(s.primaryContainer, s.surfaceContainerHigh))
              .isGreaterThan(5);
          check(apart(s.secondaryContainer, s.surfaceContainer))
              .isGreaterThan(4.5);
          check(apart(s.error, s.primary)).isGreaterThan(5);
        });
      }
    }
  });

  // #414: only an unencrypted room or a changed identity takes the error
  // colour, so it has to be told from the ordinary lock at a glance.
  group("the lock's warning stands out", () {
    for (final String? name in [null, ...wallpapers.keys]) {
      for (final night in [false, true]) {
        testWidgets("on ${name ?? "Loom's own"}, ${night ? "dark" : "light"}", (
          t,
        ) async {
          await t.pumpWidget(
            MaterialApp(
              theme: theme(
                night: night,
                wallpaper: name == null ? null : palette(name),
              ),
              home: Scaffold(
                body: Row(
                  children: [
                    for (final level in TrustLevel.values) TrustIcon(level),
                  ],
                ),
              ),
            ),
          );
          final List<Color> colors = [
            for (final Icon i in t.widgetList<Icon>(find.byType(Icon)))
              i.color!,
          ];
          final Color warns = colors.removeLast();
          check(colors.toSet()).length.equals(1);
          final Color plain = colors.first;
          final double apart = Cam16.fromInt(warns.toARGB32())
              .distance(Cam16.fromInt(plain.toARGB32()));
          printOnFailure("$apart apart");
          // Under 5 would be taken for one colour. Loom's own are 10 apart
          // in dark, where both are pale; a red palette's 11, a grey one's 9.
          check(apart).isGreaterThan(8);
          // The header, scrolled or not, and the details page's circle.
          final ColorScheme s = _shown(t);
          for (final Color ground in [
            s.surface,
            s.surfaceContainer,
            s.surfaceContainerHighest,
          ]) {
            check(_contrast(warns, ground)).isGreaterOrEqual(4.5);
            check(_contrast(plain, ground)).isGreaterOrEqual(4.5);
          }
        });
      }
    }
  });

  group("the setting", () {
    Future<void> open(WidgetTester t, WallpaperPalette? launch) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(390, 844);
      addTearDown(t.view.reset);
      final session = MockLoom();
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            ...previewOverrides(session),
            launchWallpaperProvider.overrideWithValue(launch),
          ],
          child: const MaterialApp(home: SettingsPage(initialPage: "themes")),
        ),
      );
      await t.pumpAndSettle();
    }

    testWidgets("is not there without a palette", (t) async {
      await open(t, null);
      check(find.byKey(const ValueKey("theme-card-loom"))).findsOne();
      check(find.byKey(const ValueKey("theme-card-wallpaper"))).findsNothing();
      check(find.text(_setting)).findsNothing();
    });

    testWidgets("is there, and selected, with one", (t) async {
      await open(t, palette("green"));
      final Finder wallpaperCard = find.byKey(
        const ValueKey("theme-card-wallpaper"),
      );
      final Finder loomCard = find.byKey(const ValueKey("theme-card-loom"));
      check(t.widget<ThemeSwatchCard>(wallpaperCard).selected).isTrue();
      check(t.widget<ThemeSwatchCard>(loomCard).selected).isFalse();
      await t.tap(loomCard);
      await t.pumpAndSettle();
      check(t.widget<ThemeSwatchCard>(wallpaperCard).selected).isFalse();
      check(t.widget<ThemeSwatchCard>(loomCard).selected).isTrue();
    });

    testWidgets("asks only Android for a palette", (t) async {
      phoneAnswers(t, () => wallpapers["green"]);
      check(await readWallpaper()).equals(palette("green"));
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      final WallpaperPalette? other = await readWallpaper();
      debugDefaultTargetPlatformOverride = null;
      check(other).isNull();
    });

    testWidgets("an older Android, which answers nothing, has none", (t) async {
      phoneAnswers(t, () => null);
      check(await readWallpaper()).isNull();
    });
  });

  group("on", () {
    for (final night in [false, true]) {
      testWidgets("is the default where there is a palette, from the first "
          "frame, ${night ? "dark" : "light"}", (t) async {
        // Someone updating: other settings are stored, this one is not.
        SharedPreferences.setMockInitialValues({"preferences.night": night});
        phoneAnswers(t, () => wallpapers["purple"]);
        await _launch(t, await SharedPreferences.getInstance());
        final ColorScheme wanted = night
            ? palette("purple").dark
            : palette("purple").light;
        check(_hex(_first(t))).equals(_hex(wanted));
        await t.pumpAndSettle();
        check(_hex(_shown(t))).equals(_hex(wanted));
      });
    }

    testWidgets("a new wallpaper moves the whole app together", (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1200, 900);
      addTearDown(t.view.reset);
      SharedPreferences.setMockInitialValues({});
      phoneAnswers(t, () => wallpapers["green"]);
      final session = MockLoom();
      final String room = session.book.contacts
          .firstWhere((p) => p.id == "ines")
          .routes
          .first
          .roomId;
      t.platformDispatcher.defaultRouteNameTestValue = "/room/$room";
      addTearDown(t.platformDispatcher.clearDefaultRouteNameTestValue);
      await _launch(t, await SharedPreferences.getInstance(), session: session);
      await t.pumpAndSettle();
      check(_shown(t).primary).equals(palette("green").dark.primary);
      final Finder pills = find.descendant(
        of: find.byType(Tapbacks),
        matching: find.byType(AnimatedContainer),
      );
      check(pills.evaluate()).isNotEmpty();

      await phoneChanges(t, wallpapers["soft red"]!);
      await t.pump();
      final seen = <Color>{};
      for (var ms = 0; ms <= 220; ms += 20) {
        await t.pump(const Duration(milliseconds: 20));
        final ColorScheme now = _shown(t);
        seen.add(now.primaryContainer);
        // The reaction pills animate their own colour; they must not trail.
        for (final Element pill in pills.evaluate()) {
          final DecoratedBox box = t.widget<DecoratedBox>(
            find
                .descendant(
                  of: find.byElementPredicate((e) => e == pill),
                  matching: find.byType(DecoratedBox),
                )
                .first,
          );
          check([
            now.surfaceContainerHigh,
            now.primaryContainer,
            now.errorContainer,
          ]).contains((box.decoration as BoxDecoration).color!);
        }
      }
      // It eased over rather than jumping.
      check(seen.length).isGreaterThan(5);
      check(_hex(_shown(t))).equals(_hex(palette("soft red").dark));
      check(find.byType(Inbox)).findsOne();
    });

    testWidgets("reduced motion changes it in one frame", (t) async {
      t.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
      SharedPreferences.setMockInitialValues({});
      phoneAnswers(t, () => wallpapers["green"]);
      await _launch(t, await SharedPreferences.getInstance());
      await t.pumpAndSettle();
      await phoneChanges(t, wallpapers["yellow"]!);
      await t.pump();
      check(_hex(_shown(t))).equals(_hex(palette("yellow").dark));
    });

    testWidgets("coming back to Loom picks up a wallpaper it missed", (
      t,
    ) async {
      SharedPreferences.setMockInitialValues({});
      List<int>? now = wallpapers["green"];
      phoneAnswers(t, () => now);
      await _launch(t, await SharedPreferences.getInstance());
      await t.pumpAndSettle();
      now = wallpapers["yellow"];
      [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ].forEach(t.binding.handleAppLifecycleStateChanged);
      await t.pumpAndSettle();
      check(_hex(_shown(t))).equals(_hex(palette("yellow").dark));
    });
  });

  testWidgets("the photo viewer's wait stays grey on a grey wallpaper", (
    t,
  ) async {
    await t.pumpWidget(
      MaterialApp(
        theme: theme(night: true, wallpaper: palette("grey")),
        home: Deferred(
          library: DeferredLibrary(() => Future.error("offline")),
          dark: true,
          builder: (_) => const SizedBox(),
        ),
      ),
    );
    await t.pumpAndSettle();
    final Color accent = _shown(t).secondaryContainer;
    check(HSLColor.fromColor(accent).saturation).isLessThan(.03);
  });
}

extension<A> on List<A> {
  Iterable<(A, B)> zip<B>(List<B> other) sync* {
    for (var i = 0; i < length; i++) {
      yield (this[i], other[i]);
    }
  }
}

const _loomLight =
    "415f91 ffffff d6e3ff 274777 d6e3ff aac7ff 001b3e 274777 565f71 ffffff dae2f9 3e4759 dae2f9 bec6dc 131c2b 3e4759 6f5575 ffffff f9d8fd 573e5c f9d8fd dcbce0 28132e 573e5c ba1a1a ffffff ffdad6 93000a f9f9ff 191c20 44474e d9d9e0 f9f9ff ffffff f3f3fa ededf4 e7e8ee e2e2e9 74777f c4c6d0 000000 000000 2e3036 f0f0f7 aac7ff 415f91";
const _loomDark =
    "adc6ff 002e69 284777 d9e2ff adc6ff adc6ff 002e69 002e69 bec6dc 283141 2b3a5c d9e2ff bec6dc bec6dc 283141 283141 ddbce0 3f2844 ddbce0 3f2844 ddbce0 ddbce0 3f2844 3f2844 ffb4ab 690005 93000a ffdad6 111318 e2e2e9 c4c6cf 111318 111318 0c0e13 191c20 1d2024 282a2f 33353a 8e9099 44474e 000000 000000 e2e2e9 2e3036 415f91 adc6ff";
