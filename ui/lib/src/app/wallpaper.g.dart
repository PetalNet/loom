// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'wallpaper.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The palette when Loom started. `main` reads it before the first frame, as
/// it does the settings, so Loom never opens in one set of colours and then
/// changes to another.

@ProviderFor(launchWallpaper)
final launchWallpaperProvider = LaunchWallpaperProvider._();

/// The palette when Loom started. `main` reads it before the first frame, as
/// it does the settings, so Loom never opens in one set of colours and then
/// changes to another.

final class LaunchWallpaperProvider
    extends
        $FunctionalProvider<
          WallpaperPalette?,
          WallpaperPalette?,
          WallpaperPalette?
        >
    with $Provider<WallpaperPalette?> {
  /// The palette when Loom started. `main` reads it before the first frame, as
  /// it does the settings, so Loom never opens in one set of colours and then
  /// changes to another.
  LaunchWallpaperProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'launchWallpaperProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$launchWallpaperHash();

  @$internal
  @override
  $ProviderElement<WallpaperPalette?> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  WallpaperPalette? create(Ref ref) {
    return launchWallpaper(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(WallpaperPalette? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<WallpaperPalette?>(value),
    );
  }
}

String _$launchWallpaperHash() => r'a0b212e2e34c8872bb0c82a3959dd9fa9fe32a27';

/// The phone's wallpaper palette now, or null where it has none.

@ProviderFor(Wallpaper)
final wallpaperProvider = WallpaperProvider._();

/// The phone's wallpaper palette now, or null where it has none.
final class WallpaperProvider
    extends $NotifierProvider<Wallpaper, WallpaperPalette?> {
  /// The phone's wallpaper palette now, or null where it has none.
  WallpaperProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'wallpaperProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$wallpaperHash();

  @$internal
  @override
  Wallpaper create() => Wallpaper();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(WallpaperPalette? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<WallpaperPalette?>(value),
    );
  }
}

String _$wallpaperHash() => r'6e682f6ad0c37380ce2179f97abd942a096ea1d0';

/// The phone's wallpaper palette now, or null where it has none.

abstract class _$Wallpaper extends $Notifier<WallpaperPalette?> {
  WallpaperPalette? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<WallpaperPalette?, WallpaperPalette?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<WallpaperPalette?, WallpaperPalette?>,
              WallpaperPalette?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
