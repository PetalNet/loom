// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'offline.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// One per network for as long as the session is open, so every chat opens
/// knowing whether it is offline.

@ProviderFor(Connection)
final connectionProvider = ConnectionFamily._();

/// One per network for as long as the session is open, so every chat opens
/// knowing whether it is offline.
final class ConnectionProvider
    extends $NotifierProvider<Connection, NetworkConnection> {
  /// One per network for as long as the session is open, so every chat opens
  /// knowing whether it is offline.
  ConnectionProvider._({
    required ConnectionFamily super.from,
    required (LoomSession, NetworkAdapter) super.argument,
  }) : super(
         retry: null,
         name: r'connectionProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$connectionHash();

  @override
  String toString() {
    return r'connectionProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  Connection create() => Connection();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(NetworkConnection value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<NetworkConnection>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ConnectionProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$connectionHash() => r'cdd78c4b04f62cea79c9cd5905a883528c147859';

/// One per network for as long as the session is open, so every chat opens
/// knowing whether it is offline.

final class ConnectionFamily extends $Family
    with
        $ClassFamilyOverride<
          Connection,
          NetworkConnection,
          NetworkConnection,
          NetworkConnection,
          (LoomSession, NetworkAdapter)
        > {
  ConnectionFamily._()
    : super(
        retry: null,
        name: r'connectionProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// One per network for as long as the session is open, so every chat opens
  /// knowing whether it is offline.

  ConnectionProvider call(LoomSession session, NetworkAdapter adapter) =>
      ConnectionProvider._(argument: (session, adapter), from: this);

  @override
  String toString() => r'connectionProvider';
}

/// One per network for as long as the session is open, so every chat opens
/// knowing whether it is offline.

abstract class _$Connection extends $Notifier<NetworkConnection> {
  late final _$args = ref.$arg as (LoomSession, NetworkAdapter);
  LoomSession get session => _$args.$1;
  NetworkAdapter get adapter => _$args.$2;

  NetworkConnection build(LoomSession session, NetworkAdapter adapter);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<NetworkConnection, NetworkConnection>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<NetworkConnection, NetworkConnection>,
              NetworkConnection,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args.$1, _$args.$2));
  }
}
