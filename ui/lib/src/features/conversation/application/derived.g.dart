// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'derived.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// What a chat derives from its snapshot once, for every row to select
/// from (#291 PR 2): a jump's flash reuses them.
/// The person's merged timeline, oldest first, without what was hidden
/// here. Like everything below, of one [thread] when given.

@ProviderFor(timelineList)
final timelineListProvider = TimelineListFamily._();

/// What a chat derives from its snapshot once, for every row to select
/// from (#291 PR 2): a jump's flash reuses them.
/// The person's merged timeline, oldest first, without what was hidden
/// here. Like everything below, of one [thread] when given.

final class TimelineListProvider
    extends $FunctionalProvider<IList<Event>, IList<Event>, IList<Event>>
    with $Provider<IList<Event>> {
  /// What a chat derives from its snapshot once, for every row to select
  /// from (#291 PR 2): a jump's flash reuses them.
  /// The person's merged timeline, oldest first, without what was hidden
  /// here. Like everything below, of one [thread] when given.
  TimelineListProvider._({
    required TimelineListFamily super.from,
    required (LoomSession, String, {ISet<String>? rooms, ThreadRef? thread})
    super.argument,
  }) : super(
         retry: null,
         name: r'timelineListProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$timelineListHash();

  @override
  String toString() {
    return r'timelineListProvider'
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
    return timelineList(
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
    return other is TimelineListProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$timelineListHash() => r'7f5de56597b33604ac3510d8e25086cde46a7b7b';

/// What a chat derives from its snapshot once, for every row to select
/// from (#291 PR 2): a jump's flash reuses them.
/// The person's merged timeline, oldest first, without what was hidden
/// here. Like everything below, of one [thread] when given.

final class TimelineListFamily extends $Family
    with
        $FunctionalFamilyOverride<
          IList<Event>,
          (LoomSession, String, {ISet<String>? rooms, ThreadRef? thread})
        > {
  TimelineListFamily._()
    : super(
        retry: null,
        name: r'timelineListProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// What a chat derives from its snapshot once, for every row to select
  /// from (#291 PR 2): a jump's flash reuses them.
  /// The person's merged timeline, oldest first, without what was hidden
  /// here. Like everything below, of one [thread] when given.

  TimelineListProvider call(
    LoomSession session,
    String personId, {
    ISet<String>? rooms,
    ThreadRef? thread,
  }) => TimelineListProvider._(
    argument: (session, personId, rooms: rooms, thread: thread),
    from: this,
  );

  @override
  String toString() => r'timelineListProvider';
}

/// A previous local login contributes history but is no longer a sender.
/// Resolve only within this contact, even when it was linked by hand.

@ProviderFor(previousLogins)
final previousLoginsProvider = PreviousLoginsFamily._();

/// A previous local login contributes history but is no longer a sender.
/// Resolve only within this contact, even when it was linked by hand.

final class PreviousLoginsProvider
    extends
        $FunctionalProvider<
          IMap<String, String>,
          IMap<String, String>,
          IMap<String, String>
        >
    with $Provider<IMap<String, String>> {
  /// A previous local login contributes history but is no longer a sender.
  /// Resolve only within this contact, even when it was linked by hand.
  PreviousLoginsProvider._({
    required PreviousLoginsFamily super.from,
    required (LoomSession, String) super.argument,
  }) : super(
         retry: null,
         name: r'previousLoginsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$previousLoginsHash();

  @override
  String toString() {
    return r'previousLoginsProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $ProviderElement<IMap<String, String>> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  IMap<String, String> create(Ref ref) {
    final argument = this.argument as (LoomSession, String);
    return previousLogins(ref, argument.$1, argument.$2);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(IMap<String, String> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<IMap<String, String>>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is PreviousLoginsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$previousLoginsHash() => r'840e978af255630780e00262495501d2bec2fb84';

/// A previous local login contributes history but is no longer a sender.
/// Resolve only within this contact, even when it was linked by hand.

final class PreviousLoginsFamily extends $Family
    with
        $FunctionalFamilyOverride<IMap<String, String>, (LoomSession, String)> {
  PreviousLoginsFamily._()
    : super(
        retry: null,
        name: r'previousLoginsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// A previous local login contributes history but is no longer a sender.
  /// Resolve only within this contact, even when it was linked by hand.

  PreviousLoginsProvider call(LoomSession session, String personId) =>
      PreviousLoginsProvider._(argument: (session, personId), from: this);

  @override
  String toString() => r'previousLoginsProvider';
}

/// Keep the contact's recency order, including news from prior logins.
/// Partially loaded timelines and typing must never reorder the chips.

@ProviderFor(chipOrder)
final chipOrderProvider = ChipOrderFamily._();

/// Keep the contact's recency order, including news from prior logins.
/// Partially loaded timelines and typing must never reorder the chips.

final class ChipOrderProvider
    extends
        $FunctionalProvider<IList<Endpoint>, IList<Endpoint>, IList<Endpoint>>
    with $Provider<IList<Endpoint>> {
  /// Keep the contact's recency order, including news from prior logins.
  /// Partially loaded timelines and typing must never reorder the chips.
  ChipOrderProvider._({
    required ChipOrderFamily super.from,
    required (LoomSession, String) super.argument,
  }) : super(
         retry: null,
         name: r'chipOrderProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$chipOrderHash();

  @override
  String toString() {
    return r'chipOrderProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $ProviderElement<IList<Endpoint>> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  IList<Endpoint> create(Ref ref) {
    final argument = this.argument as (LoomSession, String);
    return chipOrder(ref, argument.$1, argument.$2);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(IList<Endpoint> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<IList<Endpoint>>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ChipOrderProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$chipOrderHash() => r'3d902ea9802b420ab8c2738de8daba8b1a40e36e';

/// Keep the contact's recency order, including news from prior logins.
/// Partially loaded timelines and typing must never reorder the chips.

final class ChipOrderFamily extends $Family
    with $FunctionalFamilyOverride<IList<Endpoint>, (LoomSession, String)> {
  ChipOrderFamily._()
    : super(
        retry: null,
        name: r'chipOrderProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Keep the contact's recency order, including news from prior logins.
  /// Partially loaded timelines and typing must never reorder the chips.

  ChipOrderProvider call(LoomSession session, String personId) =>
      ChipOrderProvider._(argument: (session, personId), from: this);

  @override
  String toString() => r'chipOrderProvider';
}

@ProviderFor(timelineReaders)
final timelineReadersProvider = TimelineReadersFamily._();

final class TimelineReadersProvider
    extends
        $FunctionalProvider<TimelineReaders, TimelineReaders, TimelineReaders>
    with $Provider<TimelineReaders> {
  TimelineReadersProvider._({
    required TimelineReadersFamily super.from,
    required (LoomSession, String, {ISet<String>? rooms, ThreadRef? thread})
    super.argument,
  }) : super(
         retry: null,
         name: r'timelineReadersProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$timelineReadersHash();

  @override
  String toString() {
    return r'timelineReadersProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $ProviderElement<TimelineReaders> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  TimelineReaders create(Ref ref) {
    final argument =
        this.argument
            as (LoomSession, String, {ISet<String>? rooms, ThreadRef? thread});
    return timelineReaders(
      ref,
      argument.$1,
      argument.$2,
      rooms: argument.rooms,
      thread: argument.thread,
    );
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(TimelineReaders value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<TimelineReaders>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is TimelineReadersProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$timelineReadersHash() => r'131069e3fd2412dedcc4086275fc12e8a41aaa6d';

final class TimelineReadersFamily extends $Family
    with
        $FunctionalFamilyOverride<
          TimelineReaders,
          (LoomSession, String, {ISet<String>? rooms, ThreadRef? thread})
        > {
  TimelineReadersFamily._()
    : super(
        retry: null,
        name: r'timelineReadersProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  TimelineReadersProvider call(
    LoomSession session,
    String personId, {
    ISet<String>? rooms,
    ThreadRef? thread,
  }) => TimelineReadersProvider._(
    argument: (session, personId, rooms: rooms, thread: thread),
    from: this,
  );

  @override
  String toString() => r'timelineReadersProvider';
}

@ProviderFor(replyLines)
final replyLinesProvider = ReplyLinesFamily._();

final class ReplyLinesProvider
    extends
        $FunctionalProvider<
          IMap<RowKey, RowReply>,
          IMap<RowKey, RowReply>,
          IMap<RowKey, RowReply>
        >
    with $Provider<IMap<RowKey, RowReply>> {
  ReplyLinesProvider._({
    required ReplyLinesFamily super.from,
    required (LoomSession, String, {ISet<String>? rooms, ThreadRef? thread})
    super.argument,
  }) : super(
         retry: null,
         name: r'replyLinesProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$replyLinesHash();

  @override
  String toString() {
    return r'replyLinesProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $ProviderElement<IMap<RowKey, RowReply>> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  IMap<RowKey, RowReply> create(Ref ref) {
    final argument =
        this.argument
            as (LoomSession, String, {ISet<String>? rooms, ThreadRef? thread});
    return replyLines(
      ref,
      argument.$1,
      argument.$2,
      rooms: argument.rooms,
      thread: argument.thread,
    );
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(IMap<RowKey, RowReply> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<IMap<RowKey, RowReply>>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ReplyLinesProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$replyLinesHash() => r'1ae327c6d3d612c4eb89e9731437c447483e6496';

final class ReplyLinesFamily extends $Family
    with
        $FunctionalFamilyOverride<
          IMap<RowKey, RowReply>,
          (LoomSession, String, {ISet<String>? rooms, ThreadRef? thread})
        > {
  ReplyLinesFamily._()
    : super(
        retry: null,
        name: r'replyLinesProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  ReplyLinesProvider call(
    LoomSession session,
    String personId, {
    ISet<String>? rooms,
    ThreadRef? thread,
  }) => ReplyLinesProvider._(
    argument: (session, personId, rooms: rooms, thread: thread),
    from: this,
  );

  @override
  String toString() => r'replyLinesProvider';
}

/// Share one revision fold among all visible rows of this conversation.

@ProviderFor(conversationPieces)
final conversationPiecesProvider = ConversationPiecesFamily._();

/// Share one revision fold among all visible rows of this conversation.

final class ConversationPiecesProvider
    extends $FunctionalProvider<PieceIndex, PieceIndex, PieceIndex>
    with $Provider<PieceIndex> {
  /// Share one revision fold among all visible rows of this conversation.
  ConversationPiecesProvider._({
    required ConversationPiecesFamily super.from,
    required (LoomSession, String, {ThreadRef? thread}) super.argument,
  }) : super(
         retry: null,
         name: r'conversationPiecesProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$conversationPiecesHash();

  @override
  String toString() {
    return r'conversationPiecesProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $ProviderElement<PieceIndex> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  PieceIndex create(Ref ref) {
    final argument =
        this.argument as (LoomSession, String, {ThreadRef? thread});
    return conversationPieces(
      ref,
      argument.$1,
      argument.$2,
      thread: argument.thread,
    );
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(PieceIndex value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<PieceIndex>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ConversationPiecesProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$conversationPiecesHash() =>
    r'77d29eef6f57b864d60dc2207ffc2959063db99b';

/// Share one revision fold among all visible rows of this conversation.

final class ConversationPiecesFamily extends $Family
    with
        $FunctionalFamilyOverride<
          PieceIndex,
          (LoomSession, String, {ThreadRef? thread})
        > {
  ConversationPiecesFamily._()
    : super(
        retry: null,
        name: r'conversationPiecesProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Share one revision fold among all visible rows of this conversation.

  ConversationPiecesProvider call(
    LoomSession session,
    String personId, {
    ThreadRef? thread,
  }) => ConversationPiecesProvider._(
    argument: (session, personId, thread: thread),
    from: this,
  );

  @override
  String toString() => r'conversationPiecesProvider';
}
