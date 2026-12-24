// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'offline.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(Connection)
final connectionProvider = ConnectionFamily._();

final class ConnectionProvider
    extends $NotifierProvider<Connection, RoomConnection> {
  ConnectionProvider._({
    required ConnectionFamily super.from,
    required (LoomSession, String) super.argument,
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
  Override overrideWithValue(RoomConnection value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<RoomConnection>(value),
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

String _$connectionHash() => r'7693bf6d26d712b17a7360693c1ffc0635392e85';

final class ConnectionFamily extends $Family
    with
        $ClassFamilyOverride<
          Connection,
          RoomConnection,
          RoomConnection,
          RoomConnection,
          (LoomSession, String)
        > {
  ConnectionFamily._()
    : super(
        retry: null,
        name: r'connectionProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  ConnectionProvider call(LoomSession session, String roomId) =>
      ConnectionProvider._(argument: (session, roomId), from: this);

  @override
  String toString() => r'connectionProvider';
}

abstract class _$Connection extends $Notifier<RoomConnection> {
  late final _$args = ref.$arg as (LoomSession, String);
  LoomSession get session => _$args.$1;
  String get roomId => _$args.$2;

  RoomConnection build(LoomSession session, String roomId);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<RoomConnection, RoomConnection>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<RoomConnection, RoomConnection>,
              RoomConnection,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args.$1, _$args.$2));
  }
}
