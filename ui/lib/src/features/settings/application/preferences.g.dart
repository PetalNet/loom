// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'preferences.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(Preferences)
final preferencesProvider = PreferencesProvider._();

final class PreferencesProvider
    extends
        $NotifierProvider<
          Preferences,
          ({bool haptics, bool night, bool system})
        > {
  PreferencesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'preferencesProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$preferencesHash();

  @$internal
  @override
  Preferences create() => Preferences();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(({bool haptics, bool night, bool system}) value) {
    return $ProviderOverride(
      origin: this,
      providerOverride:
          $SyncValueProvider<({bool haptics, bool night, bool system})>(value),
    );
  }
}

String _$preferencesHash() => r'59a4514b5157169e3730ca75a11474a162300457';

abstract class _$Preferences
    extends $Notifier<({bool haptics, bool night, bool system})> {
  ({bool haptics, bool night, bool system}) build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref
            as $Ref<
              ({bool haptics, bool night, bool system}),
              ({bool haptics, bool night, bool system})
            >;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<
                ({bool haptics, bool night, bool system}),
                ({bool haptics, bool night, bool system})
              >,
              ({bool haptics, bool night, bool system}),
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
