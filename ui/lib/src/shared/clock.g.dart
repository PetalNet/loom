// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'clock.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Routes can stay mounted while the whole app is out of sight. Keep clocks
/// and speculative loads alive in split screen, including when unfocused.

@ProviderFor(ScreenVisible)
final screenVisibleProvider = ScreenVisibleProvider._();

/// Routes can stay mounted while the whole app is out of sight. Keep clocks
/// and speculative loads alive in split screen, including when unfocused.
final class ScreenVisibleProvider
    extends $NotifierProvider<ScreenVisible, bool> {
  /// Routes can stay mounted while the whole app is out of sight. Keep clocks
  /// and speculative loads alive in split screen, including when unfocused.
  ScreenVisibleProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'screenVisibleProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$screenVisibleHash();

  @$internal
  @override
  ScreenVisible create() => ScreenVisible();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$screenVisibleHash() => r'fc8b6830fe4752b852f344488d57b1de24c6022b';

/// Routes can stay mounted while the whole app is out of sight. Keep clocks
/// and speculative loads alive in split screen, including when unfocused.

abstract class _$ScreenVisible extends $Notifier<bool> {
  bool build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<bool, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<bool, bool>,
              bool,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The current time, refreshed on [tick]'s next boundary. Auto-dispose and
/// Riverpod pausing hidden consumers stop the timer for labels off screen.

@ProviderFor(now)
final nowProvider = NowFamily._();

/// The current time, refreshed on [tick]'s next boundary. Auto-dispose and
/// Riverpod pausing hidden consumers stop the timer for labels off screen.

final class NowProvider
    extends $FunctionalProvider<DateTime, DateTime, DateTime>
    with $Provider<DateTime> {
  /// The current time, refreshed on [tick]'s next boundary. Auto-dispose and
  /// Riverpod pausing hidden consumers stop the timer for labels off screen.
  NowProvider._({required NowFamily super.from, required Tick super.argument})
    : super(
        retry: null,
        name: r'nowProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$nowHash();

  @override
  String toString() {
    return r'nowProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<DateTime> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  DateTime create(Ref ref) {
    final argument = this.argument as Tick;
    return now(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(DateTime value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<DateTime>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is NowProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$nowHash() => r'fba7edaac4601fc113986de958b76214f9813ea6';

/// The current time, refreshed on [tick]'s next boundary. Auto-dispose and
/// Riverpod pausing hidden consumers stop the timer for labels off screen.

final class NowFamily extends $Family
    with $FunctionalFamilyOverride<DateTime, Tick> {
  NowFamily._()
    : super(
        retry: null,
        name: r'nowProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The current time, refreshed on [tick]'s next boundary. Auto-dispose and
  /// Riverpod pausing hidden consumers stop the timer for labels off screen.

  NowProvider call(Tick tick) => NowProvider._(argument: tick, from: this);

  @override
  String toString() => r'nowProvider';
}
