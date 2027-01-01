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

String _$codesTuckedBeforeHash() => r'a1e417fd00d9ab6c27a808fb32e58f56eef40a3d';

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

String _$agentsQuietBeforeHash() => r'0d4cfe965d268d27af246faa096e281dd0cec648';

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

String _$inboxRowsHash() => r'8d090715757a7f609138c47556d424e20b9f3da5';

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
