// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'timeline.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Who is typing in one room (never this account). Disposing it when the
/// chat closes cancels the core's stream, which drops the SDK handler.

@ProviderFor(typing)
final typingProvider = TypingFamily._();

/// Who is typing in one room (never this account). Disposing it when the
/// chat closes cancels the core's stream, which drops the SDK handler.

final class TypingProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<Typer>>,
          List<Typer>,
          Stream<List<Typer>>
        >
    with $FutureModifier<List<Typer>>, $StreamProvider<List<Typer>> {
  /// Who is typing in one room (never this account). Disposing it when the
  /// chat closes cancels the core's stream, which drops the SDK handler.
  TypingProvider._({
    required TypingFamily super.from,
    required (LoomSession, String) super.argument,
  }) : super(
         retry: noRetry,
         name: r'typingProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$typingHash();

  @override
  String toString() {
    return r'typingProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $StreamProviderElement<List<Typer>> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<List<Typer>> create(Ref ref) {
    final argument = this.argument as (LoomSession, String);
    return typing(ref, argument.$1, argument.$2);
  }

  @override
  bool operator ==(Object other) {
    return other is TypingProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$typingHash() => r'17666e815cf222720cc7df78a7d9938f1a6c6ee0';

/// Who is typing in one room (never this account). Disposing it when the
/// chat closes cancels the core's stream, which drops the SDK handler.

final class TypingFamily extends $Family
    with $FunctionalFamilyOverride<Stream<List<Typer>>, (LoomSession, String)> {
  TypingFamily._()
    : super(
        retry: noRetry,
        name: r'typingProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Who is typing in one room (never this account). Disposing it when the
  /// chat closes cancels the core's stream, which drops the SDK handler.

  TypingProvider call(LoomSession session, String roomId) =>
      TypingProvider._(argument: (session, roomId), from: this);

  @override
  String toString() => r'typingProvider';
}

/// One room's timeline; the newest 60 events are cached for offline opening.

@ProviderFor(Timeline)
final timelineProvider = TimelineFamily._();

/// One room's timeline; the newest 60 events are cached for offline opening.
final class TimelineProvider
    extends $StreamNotifierProvider<Timeline, IList<Event>> {
  /// One room's timeline; the newest 60 events are cached for offline opening.
  TimelineProvider._({
    required TimelineFamily super.from,
    required (LoomSession, String) super.argument,
  }) : super(
         retry: noRetry,
         name: r'timelineProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$timelineHash();

  @override
  String toString() {
    return r'timelineProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  Timeline create() => Timeline();

  @override
  bool operator ==(Object other) {
    return other is TimelineProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$timelineHash() => r'03e81be73e9b7b086ec19ad079697c86e85af945';

/// One room's timeline; the newest 60 events are cached for offline opening.

final class TimelineFamily extends $Family
    with
        $ClassFamilyOverride<
          Timeline,
          AsyncValue<IList<Event>>,
          IList<Event>,
          Stream<IList<Event>>,
          (LoomSession, String)
        > {
  TimelineFamily._()
    : super(
        retry: noRetry,
        name: r'timelineProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// One room's timeline; the newest 60 events are cached for offline opening.

  TimelineProvider call(LoomSession session, String roomId) =>
      TimelineProvider._(argument: (session, roomId), from: this);

  @override
  String toString() => r'timelineProvider';
}

/// One room's timeline; the newest 60 events are cached for offline opening.

abstract class _$Timeline extends $StreamNotifier<IList<Event>> {
  late final _$args = ref.$arg as (LoomSession, String);
  LoomSession get session => _$args.$1;
  String get roomId => _$args.$2;

  Stream<IList<Event>> build(LoomSession session, String roomId);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<IList<Event>>, IList<Event>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<IList<Event>>, IList<Event>>,
              AsyncValue<IList<Event>>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args.$1, _$args.$2));
  }
}

/// One thread's messages (#236): its root, then the replies. Not cached here:
/// the core keeps them for offline.

@ProviderFor(ThreadTimeline)
final threadTimelineProvider = ThreadTimelineFamily._();

/// One thread's messages (#236): its root, then the replies. Not cached here:
/// the core keeps them for offline.
final class ThreadTimelineProvider
    extends $StreamNotifierProvider<ThreadTimeline, IList<Event>> {
  /// One thread's messages (#236): its root, then the replies. Not cached here:
  /// the core keeps them for offline.
  ThreadTimelineProvider._({
    required ThreadTimelineFamily super.from,
    required (LoomSession, ThreadRef) super.argument,
  }) : super(
         retry: noRetry,
         name: r'threadTimelineProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$threadTimelineHash();

  @override
  String toString() {
    return r'threadTimelineProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  ThreadTimeline create() => ThreadTimeline();

  @override
  bool operator ==(Object other) {
    return other is ThreadTimelineProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$threadTimelineHash() => r'9d9167b6ea9ec3e809360074e56ca745cc1e4033';

/// One thread's messages (#236): its root, then the replies. Not cached here:
/// the core keeps them for offline.

final class ThreadTimelineFamily extends $Family
    with
        $ClassFamilyOverride<
          ThreadTimeline,
          AsyncValue<IList<Event>>,
          IList<Event>,
          Stream<IList<Event>>,
          (LoomSession, ThreadRef)
        > {
  ThreadTimelineFamily._()
    : super(
        retry: noRetry,
        name: r'threadTimelineProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// One thread's messages (#236): its root, then the replies. Not cached here:
  /// the core keeps them for offline.

  ThreadTimelineProvider call(LoomSession session, ThreadRef thread) =>
      ThreadTimelineProvider._(argument: (session, thread), from: this);

  @override
  String toString() => r'threadTimelineProvider';
}

/// One thread's messages (#236): its root, then the replies. Not cached here:
/// the core keeps them for offline.

abstract class _$ThreadTimeline extends $StreamNotifier<IList<Event>> {
  late final _$args = ref.$arg as (LoomSession, ThreadRef);
  LoomSession get session => _$args.$1;
  ThreadRef get thread => _$args.$2;

  Stream<IList<Event>> build(LoomSession session, ThreadRef thread);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<IList<Event>>, IList<Event>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<IList<Event>>, IList<Event>>,
              AsyncValue<IList<Event>>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args.$1, _$args.$2));
  }
}

/// The person's messages for their photos and videos (#407): the chat's, and
/// those of the threads loaded from it, which the chat leaves out (#236).

@ProviderFor(sharedTimeline)
final sharedTimelineProvider = SharedTimelineFamily._();

/// The person's messages for their photos and videos (#407): the chat's, and
/// those of the threads loaded from it, which the chat leaves out (#236).

final class SharedTimelineProvider
    extends
        $FunctionalProvider<
          AsyncValue<IList<Event>>,
          AsyncValue<IList<Event>>,
          AsyncValue<IList<Event>>
        >
    with $Provider<AsyncValue<IList<Event>>> {
  /// The person's messages for their photos and videos (#407): the chat's, and
  /// those of the threads loaded from it, which the chat leaves out (#236).
  SharedTimelineProvider._({
    required SharedTimelineFamily super.from,
    required (LoomSession, String) super.argument,
  }) : super(
         retry: null,
         name: r'sharedTimelineProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$sharedTimelineHash();

  @override
  String toString() {
    return r'sharedTimelineProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $ProviderElement<AsyncValue<IList<Event>>> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  AsyncValue<IList<Event>> create(Ref ref) {
    final argument = this.argument as (LoomSession, String);
    return sharedTimeline(ref, argument.$1, argument.$2);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(AsyncValue<IList<Event>> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<AsyncValue<IList<Event>>>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is SharedTimelineProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$sharedTimelineHash() => r'236e80bd8555d97e03e70b8986c7eaf149b897a1';

/// The person's messages for their photos and videos (#407): the chat's, and
/// those of the threads loaded from it, which the chat leaves out (#236).

final class SharedTimelineFamily extends $Family
    with
        $FunctionalFamilyOverride<
          AsyncValue<IList<Event>>,
          (LoomSession, String)
        > {
  SharedTimelineFamily._()
    : super(
        retry: null,
        name: r'sharedTimelineProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The person's messages for their photos and videos (#407): the chat's, and
  /// those of the threads loaded from it, which the chat leaves out (#236).

  SharedTimelineProvider call(LoomSession session, String personId) =>
      SharedTimelineProvider._(argument: (session, personId), from: this);

  @override
  String toString() => r'sharedTimelineProvider';
}

/// Everything in the person's rooms, or in one [thread] of theirs.

@ProviderFor(mergedConversation)
final mergedConversationProvider = MergedConversationFamily._();

/// Everything in the person's rooms, or in one [thread] of theirs.

final class MergedConversationProvider
    extends
        $FunctionalProvider<
          AsyncValue<IList<Event>>,
          AsyncValue<IList<Event>>,
          AsyncValue<IList<Event>>
        >
    with $Provider<AsyncValue<IList<Event>>> {
  /// Everything in the person's rooms, or in one [thread] of theirs.
  MergedConversationProvider._({
    required MergedConversationFamily super.from,
    required (LoomSession, String, {ThreadRef? thread}) super.argument,
  }) : super(
         retry: null,
         name: r'mergedConversationProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$mergedConversationHash();

  @override
  String toString() {
    return r'mergedConversationProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $ProviderElement<AsyncValue<IList<Event>>> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  AsyncValue<IList<Event>> create(Ref ref) {
    final argument =
        this.argument as (LoomSession, String, {ThreadRef? thread});
    return mergedConversation(
      ref,
      argument.$1,
      argument.$2,
      thread: argument.thread,
    );
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(AsyncValue<IList<Event>> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<AsyncValue<IList<Event>>>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is MergedConversationProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$mergedConversationHash() =>
    r'455d9494be5268cf8d4b7ef131c29311d0ac33bb';

/// Everything in the person's rooms, or in one [thread] of theirs.

final class MergedConversationFamily extends $Family
    with
        $FunctionalFamilyOverride<
          AsyncValue<IList<Event>>,
          (LoomSession, String, {ThreadRef? thread})
        > {
  MergedConversationFamily._()
    : super(
        retry: null,
        name: r'mergedConversationProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Everything in the person's rooms, or in one [thread] of theirs.

  MergedConversationProvider call(
    LoomSession session,
    String personId, {
    ThreadRef? thread,
  }) => MergedConversationProvider._(
    argument: (session, personId, thread: thread),
    from: this,
  );

  @override
  String toString() => r'mergedConversationProvider';
}
