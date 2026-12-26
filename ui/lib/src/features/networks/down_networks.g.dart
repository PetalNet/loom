// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'down_networks.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The networks that are down while Loom itself is connected, or null while
/// that is not known. A bridge says so in this account's own bridge state, and
/// iMessage on this phone by its connection.
///
/// One that only lost its connection gets [grace] to find it again. One that
/// has to be signed in to again does not come back by itself.

@ProviderFor(DownNetworks)
final downNetworksProvider = DownNetworksFamily._();

/// The networks that are down while Loom itself is connected, or null while
/// that is not known. A bridge says so in this account's own bridge state, and
/// iMessage on this phone by its connection.
///
/// One that only lost its connection gets [grace] to find it again. One that
/// has to be signed in to again does not come back by itself.
final class DownNetworksProvider
    extends $NotifierProvider<DownNetworks, IList<Network>?> {
  /// The networks that are down while Loom itself is connected, or null while
  /// that is not known. A bridge says so in this account's own bridge state, and
  /// iMessage on this phone by its connection.
  ///
  /// One that only lost its connection gets [grace] to find it again. One that
  /// has to be signed in to again does not come back by itself.
  DownNetworksProvider._({
    required DownNetworksFamily super.from,
    required LoomSession super.argument,
  }) : super(
         retry: null,
         name: r'downNetworksProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$downNetworksHash();

  @override
  String toString() {
    return r'downNetworksProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  DownNetworks create() => DownNetworks();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(IList<Network>? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<IList<Network>?>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is DownNetworksProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$downNetworksHash() => r'3f33d9d588725d26c1d37daa2fb652469c17947f';

/// The networks that are down while Loom itself is connected, or null while
/// that is not known. A bridge says so in this account's own bridge state, and
/// iMessage on this phone by its connection.
///
/// One that only lost its connection gets [grace] to find it again. One that
/// has to be signed in to again does not come back by itself.

final class DownNetworksFamily extends $Family
    with
        $ClassFamilyOverride<
          DownNetworks,
          IList<Network>?,
          IList<Network>?,
          IList<Network>?,
          LoomSession
        > {
  DownNetworksFamily._()
    : super(
        retry: null,
        name: r'downNetworksProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The networks that are down while Loom itself is connected, or null while
  /// that is not known. A bridge says so in this account's own bridge state, and
  /// iMessage on this phone by its connection.
  ///
  /// One that only lost its connection gets [grace] to find it again. One that
  /// has to be signed in to again does not come back by itself.

  DownNetworksProvider call(LoomSession session) =>
      DownNetworksProvider._(argument: session, from: this);

  @override
  String toString() => r'downNetworksProvider';
}

/// The networks that are down while Loom itself is connected, or null while
/// that is not known. A bridge says so in this account's own bridge state, and
/// iMessage on this phone by its connection.
///
/// One that only lost its connection gets [grace] to find it again. One that
/// has to be signed in to again does not come back by itself.

abstract class _$DownNetworks extends $Notifier<IList<Network>?> {
  late final _$args = ref.$arg as LoomSession;
  LoomSession get session => _$args;

  IList<Network>? build(LoomSession session);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<IList<Network>?, IList<Network>?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<IList<Network>?, IList<Network>?>,
              IList<Network>?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args));
  }
}
