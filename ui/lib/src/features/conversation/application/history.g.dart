// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'history.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The rooms a merged chat goes on without: those whose messages failed to
/// load, or are slow to. The chat shows the others, so it has to say so; an
/// on-device bridge's room, with no connection to come back, is read again.

@ProviderFor(RoomLoads)
final roomLoadsProvider = RoomLoadsFamily._();

/// The rooms a merged chat goes on without: those whose messages failed to
/// load, or are slow to. The chat shows the others, so it has to say so; an
/// on-device bridge's room, with no connection to come back, is read again.
final class RoomLoadsProvider
    extends $NotifierProvider<RoomLoads, IMap<String, Unloaded>> {
  /// The rooms a merged chat goes on without: those whose messages failed to
  /// load, or are slow to. The chat shows the others, so it has to say so; an
  /// on-device bridge's room, with no connection to come back, is read again.
  RoomLoadsProvider._({
    required RoomLoadsFamily super.from,
    required (LoomSession, String) super.argument,
  }) : super(
         retry: null,
         name: r'roomLoadsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$roomLoadsHash();

  @override
  String toString() {
    return r'roomLoadsProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  RoomLoads create() => RoomLoads();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(IMap<String, Unloaded> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<IMap<String, Unloaded>>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is RoomLoadsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$roomLoadsHash() => r'598df6a5606d7c55770d5ed77e4ad93129ddd16d';

/// The rooms a merged chat goes on without: those whose messages failed to
/// load, or are slow to. The chat shows the others, so it has to say so; an
/// on-device bridge's room, with no connection to come back, is read again.

final class RoomLoadsFamily extends $Family
    with
        $ClassFamilyOverride<
          RoomLoads,
          IMap<String, Unloaded>,
          IMap<String, Unloaded>,
          IMap<String, Unloaded>,
          (LoomSession, String)
        > {
  RoomLoadsFamily._()
    : super(
        retry: null,
        name: r'roomLoadsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The rooms a merged chat goes on without: those whose messages failed to
  /// load, or are slow to. The chat shows the others, so it has to say so; an
  /// on-device bridge's room, with no connection to come back, is read again.

  RoomLoadsProvider call(LoomSession session, String personId) =>
      RoomLoadsProvider._(argument: (session, personId), from: this);

  @override
  String toString() => r'roomLoadsProvider';
}

/// The rooms a merged chat goes on without: those whose messages failed to
/// load, or are slow to. The chat shows the others, so it has to say so; an
/// on-device bridge's room, with no connection to come back, is read again.

abstract class _$RoomLoads extends $Notifier<IMap<String, Unloaded>> {
  late final _$args = ref.$arg as (LoomSession, String);
  LoomSession get session => _$args.$1;
  String get personId => _$args.$2;

  IMap<String, Unloaded> build(LoomSession session, String personId);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref as $Ref<IMap<String, Unloaded>, IMap<String, Unloaded>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<IMap<String, Unloaded>, IMap<String, Unloaded>>,
              IMap<String, Unloaded>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args.$1, _$args.$2));
  }
}

/// Loads a merged chat's history, one room at a time where only one is
/// behind (#518).

@ProviderFor(HistoryReach)
final historyReachProvider = HistoryReachFamily._();

/// Loads a merged chat's history, one room at a time where only one is
/// behind (#518).
final class HistoryReachProvider
    extends $NotifierProvider<HistoryReach, Reach> {
  /// Loads a merged chat's history, one room at a time where only one is
  /// behind (#518).
  HistoryReachProvider._({
    required HistoryReachFamily super.from,
    required (LoomSession, String) super.argument,
  }) : super(
         retry: null,
         name: r'historyReachProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$historyReachHash();

  @override
  String toString() {
    return r'historyReachProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  HistoryReach create() => HistoryReach();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Reach value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Reach>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is HistoryReachProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$historyReachHash() => r'6e151044c7e4f0cf4e48fca4f56a874b028090ac';

/// Loads a merged chat's history, one room at a time where only one is
/// behind (#518).

final class HistoryReachFamily extends $Family
    with
        $ClassFamilyOverride<
          HistoryReach,
          Reach,
          Reach,
          Reach,
          (LoomSession, String)
        > {
  HistoryReachFamily._()
    : super(
        retry: null,
        name: r'historyReachProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Loads a merged chat's history, one room at a time where only one is
  /// behind (#518).

  HistoryReachProvider call(LoomSession session, String personId) =>
      HistoryReachProvider._(argument: (session, personId), from: this);

  @override
  String toString() => r'historyReachProvider';
}

/// Loads a merged chat's history, one room at a time where only one is
/// behind (#518).

abstract class _$HistoryReach extends $Notifier<Reach> {
  late final _$args = ref.$arg as (LoomSession, String);
  LoomSession get session => _$args.$1;
  String get personId => _$args.$2;

  Reach build(LoomSession session, String personId);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<Reach, Reach>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Reach, Reach>,
              Reach,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args.$1, _$args.$2));
  }
}

/// What a chat of [rooms] shows of [timelineListProvider]: everything, but in
/// a merged chat only back to where every network's messages are loaded.

@ProviderFor(historyList)
final historyListProvider = HistoryListFamily._();

/// What a chat of [rooms] shows of [timelineListProvider]: everything, but in
/// a merged chat only back to where every network's messages are loaded.

final class HistoryListProvider
    extends $FunctionalProvider<IList<Event>, IList<Event>, IList<Event>>
    with $Provider<IList<Event>> {
  /// What a chat of [rooms] shows of [timelineListProvider]: everything, but in
  /// a merged chat only back to where every network's messages are loaded.
  HistoryListProvider._({
    required HistoryListFamily super.from,
    required (LoomSession, String, {ISet<String>? rooms, ThreadRef? thread})
    super.argument,
  }) : super(
         retry: null,
         name: r'historyListProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$historyListHash();

  @override
  String toString() {
    return r'historyListProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $ProviderElement<IList<Event>> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  IList<Event> create(Ref ref) {
    final argument =
        this.argument
            as (LoomSession, String, {ISet<String>? rooms, ThreadRef? thread});
    return historyList(
      ref,
      argument.$1,
      argument.$2,
      rooms: argument.rooms,
      thread: argument.thread,
    );
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(IList<Event> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<IList<Event>>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is HistoryListProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$historyListHash() => r'cace3a35443241331e5d15e82e4d989bd286c41d';

/// What a chat of [rooms] shows of [timelineListProvider]: everything, but in
/// a merged chat only back to where every network's messages are loaded.

final class HistoryListFamily extends $Family
    with
        $FunctionalFamilyOverride<
          IList<Event>,
          (LoomSession, String, {ISet<String>? rooms, ThreadRef? thread})
        > {
  HistoryListFamily._()
    : super(
        retry: null,
        name: r'historyListProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// What a chat of [rooms] shows of [timelineListProvider]: everything, but in
  /// a merged chat only back to where every network's messages are loaded.

  HistoryListProvider call(
    LoomSession session,
    String personId, {
    ISet<String>? rooms,
    ThreadRef? thread,
  }) => HistoryListProvider._(
    argument: (session, personId, rooms: rooms, thread: thread),
    from: this,
  );

  @override
  String toString() => r'historyListProvider';
}
