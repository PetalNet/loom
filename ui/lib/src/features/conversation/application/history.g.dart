// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'history.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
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

String _$historyReachHash() => r'26ffc16f76f7dd12f8e6d6b704279096954a4553';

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

String _$historyListHash() => r'8a3fe66359319b206df73988078dea59f3cb0da9';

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
