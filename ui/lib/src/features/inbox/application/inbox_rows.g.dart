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

String _$channelsUnreadHash() => r'fccd2f21d84499a91d9b4fed902d22c13a721949';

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

String _$inboxRowsHash() => r'01e8ab722841b720df785ee9093b65ee778c8aac';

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
