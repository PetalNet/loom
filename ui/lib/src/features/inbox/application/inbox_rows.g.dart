// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'inbox_rows.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(SelectedChat)
final selectedChatProvider = SelectedChatProvider._();

final class SelectedChatProvider
    extends $NotifierProvider<SelectedChat, Selection?> {
  SelectedChatProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'selectedChatProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$selectedChatHash();

  @$internal
  @override
  SelectedChat create() => SelectedChat();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Selection? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Selection?>(value),
    );
  }
}

String _$selectedChatHash() => r'62ecc22b9b1bce046f507bb406f64fc5c704b12e';

abstract class _$SelectedChat extends $Notifier<Selection?> {
  Selection? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<Selection?, Selection?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Selection?, Selection?>,
              Selection?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Whether a channel that isn't muted has something unread: what the dot on
/// the Channels tab says. Rows are made for the channels alone, and only a
/// change of the answer reaches the dot.

@ProviderFor(channelsUnread)
final channelsUnreadProvider = ChannelsUnreadFamily._();

/// Whether a channel that isn't muted has something unread: what the dot on
/// the Channels tab says. Rows are made for the channels alone, and only a
/// change of the answer reaches the dot.

final class ChannelsUnreadProvider extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// Whether a channel that isn't muted has something unread: what the dot on
  /// the Channels tab says. Rows are made for the channels alone, and only a
  /// change of the answer reaches the dot.
  ChannelsUnreadProvider._({
    required ChannelsUnreadFamily super.from,
    required LoomSession super.argument,
  }) : super(
         retry: null,
         name: r'channelsUnreadProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$channelsUnreadHash();

  @override
  String toString() {
    return r'channelsUnreadProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    final argument = this.argument as LoomSession;
    return channelsUnread(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ChannelsUnreadProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$channelsUnreadHash() => r'0264ed9f4f58ca0938aa15041dbc2f7ecb0981f1';

/// Whether a channel that isn't muted has something unread: what the dot on
/// the Channels tab says. Rows are made for the channels alone, and only a
/// change of the answer reaches the dot.

final class ChannelsUnreadFamily extends $Family
    with $FunctionalFamilyOverride<bool, LoomSession> {
  ChannelsUnreadFamily._()
    : super(
        retry: null,
        name: r'channelsUnreadProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Whether a channel that isn't muted has something unread: what the dot on
  /// the Channels tab says. Rows are made for the channels alone, and only a
  /// change of the answer reaches the dot.

  ChannelsUnreadProvider call(LoomSession session) =>
      ChannelsUnreadProvider._(argument: session, from: this);

  @override
  String toString() => r'channelsUnreadProvider';
}

/// Whether an agent's chat that isn't muted has something unread: what the
/// dot on the Agents tab says. Chats' Unread leaves those out.

@ProviderFor(agentsUnread)
final agentsUnreadProvider = AgentsUnreadFamily._();

/// Whether an agent's chat that isn't muted has something unread: what the
/// dot on the Agents tab says. Chats' Unread leaves those out.

final class AgentsUnreadProvider extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// Whether an agent's chat that isn't muted has something unread: what the
  /// dot on the Agents tab says. Chats' Unread leaves those out.
  AgentsUnreadProvider._({
    required AgentsUnreadFamily super.from,
    required LoomSession super.argument,
  }) : super(
         retry: null,
         name: r'agentsUnreadProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$agentsUnreadHash();

  @override
  String toString() {
    return r'agentsUnreadProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    final argument = this.argument as LoomSession;
    return agentsUnread(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is AgentsUnreadProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$agentsUnreadHash() => r'79b13cfc0ec945afbc18a8431252715ce7cb7dc9';

/// Whether an agent's chat that isn't muted has something unread: what the
/// dot on the Agents tab says. Chats' Unread leaves those out.

final class AgentsUnreadFamily extends $Family
    with $FunctionalFamilyOverride<bool, LoomSession> {
  AgentsUnreadFamily._()
    : super(
        retry: null,
        name: r'agentsUnreadProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Whether an agent's chat that isn't muted has something unread: what the
  /// dot on the Agents tab says. Chats' Unread leaves those out.

  AgentsUnreadProvider call(LoomSession session) =>
      AgentsUnreadProvider._(argument: session, from: this);

  @override
  String toString() => r'agentsUnreadProvider';
}

/// A code that arrived before this has left Recent and Unread for Codes
/// (#443). It moves on the hour, so the list is not sorted again every minute.

@ProviderFor(codesTuckedBefore)
final codesTuckedBeforeProvider = CodesTuckedBeforeProvider._();

/// A code that arrived before this has left Recent and Unread for Codes
/// (#443). It moves on the hour, so the list is not sorted again every minute.

final class CodesTuckedBeforeProvider
    extends $FunctionalProvider<DateTime, DateTime, DateTime>
    with $Provider<DateTime> {
  /// A code that arrived before this has left Recent and Unread for Codes
  /// (#443). It moves on the hour, so the list is not sorted again every minute.
  CodesTuckedBeforeProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'codesTuckedBeforeProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$codesTuckedBeforeHash();

  @$internal
  @override
  $ProviderElement<DateTime> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  DateTime create(Ref ref) {
    return codesTuckedBefore(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(DateTime value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<DateTime>(value),
    );
  }
}

String _$codesTuckedBeforeHash() => r'cc8fa4ec16900b6bef39d8a31b3d52860d1ab4c0';

/// An agent's chat last heard from before this has been quiet for 72 hours.
/// It moves on the hour, as [codesTuckedBefore] does.

@ProviderFor(agentsQuietBefore)
final agentsQuietBeforeProvider = AgentsQuietBeforeProvider._();

/// An agent's chat last heard from before this has been quiet for 72 hours.
/// It moves on the hour, as [codesTuckedBefore] does.

final class AgentsQuietBeforeProvider
    extends $FunctionalProvider<DateTime, DateTime, DateTime>
    with $Provider<DateTime> {
  /// An agent's chat last heard from before this has been quiet for 72 hours.
  /// It moves on the hour, as [codesTuckedBefore] does.
  AgentsQuietBeforeProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'agentsQuietBeforeProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$agentsQuietBeforeHash();

  @$internal
  @override
  $ProviderElement<DateTime> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  DateTime create(Ref ref) {
    return agentsQuietBefore(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(DateTime value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<DateTime>(value),
    );
  }
}

String _$agentsQuietBeforeHash() => r'd886c1bdd76ce33b812338709e1f825d2755882b';

/// Whether anything waits to be read, which the web tab's icon says: a chat
/// that Chats' Unread lists, or one that lights the dot on Channels or on
/// Agents. A muted one doesn't count.

@ProviderFor(anyUnread)
final anyUnreadProvider = AnyUnreadFamily._();

/// Whether anything waits to be read, which the web tab's icon says: a chat
/// that Chats' Unread lists, or one that lights the dot on Channels or on
/// Agents. A muted one doesn't count.

final class AnyUnreadProvider extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// Whether anything waits to be read, which the web tab's icon says: a chat
  /// that Chats' Unread lists, or one that lights the dot on Channels or on
  /// Agents. A muted one doesn't count.
  AnyUnreadProvider._({
    required AnyUnreadFamily super.from,
    required LoomSession super.argument,
  }) : super(
         retry: null,
         name: r'anyUnreadProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$anyUnreadHash();

  @override
  String toString() {
    return r'anyUnreadProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    final argument = this.argument as LoomSession;
    return anyUnread(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is AnyUnreadProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$anyUnreadHash() => r'd9ec18129b35f2f2d29e7d2890796c870752313c';

/// Whether anything waits to be read, which the web tab's icon says: a chat
/// that Chats' Unread lists, or one that lights the dot on Channels or on
/// Agents. A muted one doesn't count.

final class AnyUnreadFamily extends $Family
    with $FunctionalFamilyOverride<bool, LoomSession> {
  AnyUnreadFamily._()
    : super(
        retry: null,
        name: r'anyUnreadProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Whether anything waits to be read, which the web tab's icon says: a chat
  /// that Chats' Unread lists, or one that lights the dot on Channels or on
  /// Agents. A muted one doesn't count.

  AnyUnreadProvider call(LoomSession session) =>
      AnyUnreadProvider._(argument: session, from: this);

  @override
  String toString() => r'anyUnreadProvider';
}

@ProviderFor(inboxRows)
final inboxRowsProvider = InboxRowsFamily._();

final class InboxRowsProvider
    extends
        $FunctionalProvider<
          AsyncValue<IList<ThreadRow>>,
          AsyncValue<IList<ThreadRow>>,
          AsyncValue<IList<ThreadRow>>
        >
    with $Provider<AsyncValue<IList<ThreadRow>>> {
  InboxRowsProvider._({
    required InboxRowsFamily super.from,
    required (LoomSession, {bool all, String? account}) super.argument,
  }) : super(
         retry: null,
         name: r'inboxRowsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$inboxRowsHash();

  @override
  String toString() {
    return r'inboxRowsProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $ProviderElement<AsyncValue<IList<ThreadRow>>> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  AsyncValue<IList<ThreadRow>> create(Ref ref) {
    final argument =
        this.argument as (LoomSession, {bool all, String? account});
    return inboxRows(
      ref,
      argument.$1,
      all: argument.all,
      account: argument.account,
    );
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(AsyncValue<IList<ThreadRow>> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<AsyncValue<IList<ThreadRow>>>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is InboxRowsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$inboxRowsHash() => r'd3e0a43c1b7766aac7acaa0479557a750a4ea486';

final class InboxRowsFamily extends $Family
    with
        $FunctionalFamilyOverride<
          AsyncValue<IList<ThreadRow>>,
          (LoomSession, {bool all, String? account})
        > {
  InboxRowsFamily._()
    : super(
        retry: null,
        name: r'inboxRowsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  InboxRowsProvider call(
    LoomSession session, {
    bool all = false,
    String? account,
  }) => InboxRowsProvider._(
    argument: (session, all: all, account: account),
    from: this,
  );

  @override
  String toString() => r'inboxRowsProvider';
}

/// The thread header moves with every tab. Its palette only needs a new
/// traversal when rooms or their network marks change.

@ProviderFor(threadMarks)
final threadMarksProvider = ThreadMarksFamily._();

/// The thread header moves with every tab. Its palette only needs a new
/// traversal when rooms or their network marks change.

final class ThreadMarksProvider
    extends
        $FunctionalProvider<
          ISet<(Network, String)>?,
          ISet<(Network, String)>?,
          ISet<(Network, String)>?
        >
    with $Provider<ISet<(Network, String)>?> {
  /// The thread header moves with every tab. Its palette only needs a new
  /// traversal when rooms or their network marks change.
  ThreadMarksProvider._({
    required ThreadMarksFamily super.from,
    required LoomSession super.argument,
  }) : super(
         retry: null,
         name: r'threadMarksProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$threadMarksHash();

  @override
  String toString() {
    return r'threadMarksProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<ISet<(Network, String)>?> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  ISet<(Network, String)>? create(Ref ref) {
    final argument = this.argument as LoomSession;
    return threadMarks(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ISet<(Network, String)>? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ISet<(Network, String)>?>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ThreadMarksProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$threadMarksHash() => r'c67161247af08bed8d4833ee29ce9e7120e089ae';

/// The thread header moves with every tab. Its palette only needs a new
/// traversal when rooms or their network marks change.

final class ThreadMarksFamily extends $Family
    with $FunctionalFamilyOverride<ISet<(Network, String)>?, LoomSession> {
  ThreadMarksFamily._()
    : super(
        retry: null,
        name: r'threadMarksProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The thread header moves with every tab. Its palette only needs a new
  /// traversal when rooms or their network marks change.

  ThreadMarksProvider call(LoomSession session) =>
      ThreadMarksProvider._(argument: session, from: this);

  @override
  String toString() => r'threadMarksProvider';
}
