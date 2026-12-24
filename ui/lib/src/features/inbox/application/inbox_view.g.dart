// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'inbox_view.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The session an inbox lists. Each `Inbox` overrides it in a `ProviderScope`
/// of its own, so its filter and ticks last as long as that page does.

@ProviderFor(inboxSession)
final inboxSessionProvider = InboxSessionProvider._();

/// The session an inbox lists. Each `Inbox` overrides it in a `ProviderScope`
/// of its own, so its filter and ticks last as long as that page does.

final class InboxSessionProvider
    extends $FunctionalProvider<LoomSession, LoomSession, LoomSession>
    with $Provider<LoomSession> {
  /// The session an inbox lists. Each `Inbox` overrides it in a `ProviderScope`
  /// of its own, so its filter and ticks last as long as that page does.
  InboxSessionProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'inboxSessionProvider',
        isAutoDispose: true,
        dependencies: <ProviderOrFamily>[],
        $allTransitiveDependencies: <ProviderOrFamily>[],
      );

  @override
  String debugGetCreateSourceHash() => _$inboxSessionHash();

  @$internal
  @override
  $ProviderElement<LoomSession> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  LoomSession create(Ref ref) {
    return inboxSession(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(LoomSession value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<LoomSession>(value),
    );
  }
}

String _$inboxSessionHash() => r'af1a7f666df68806e6e4d3ef7acf941928bc17ad';

/// The tab an inbox opens on.

@ProviderFor(inboxStart)
final inboxStartProvider = InboxStartProvider._();

/// The tab an inbox opens on.

final class InboxStartProvider
    extends $FunctionalProvider<String, String, String>
    with $Provider<String> {
  /// The tab an inbox opens on.
  InboxStartProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'inboxStartProvider',
        isAutoDispose: true,
        dependencies: <ProviderOrFamily>[],
        $allTransitiveDependencies: <ProviderOrFamily>[],
      );

  @override
  String debugGetCreateSourceHash() => _$inboxStartHash();

  @$internal
  @override
  $ProviderElement<String> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  String create(Ref ref) {
    return inboxStart(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(String value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<String>(value),
    );
  }
}

String _$inboxStartHash() => r'd1b6bcf5cd46e2a19a4ffc61f305057bb25720da';

@ProviderFor(InboxFilters)
final inboxFiltersProvider = InboxFiltersProvider._();

final class InboxFiltersProvider
    extends $NotifierProvider<InboxFilters, InboxFilter> {
  InboxFiltersProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'inboxFiltersProvider',
        isAutoDispose: true,
        dependencies: <ProviderOrFamily>[inboxStartProvider],
        $allTransitiveDependencies: <ProviderOrFamily>[
          InboxFiltersProvider.$allTransitiveDependencies0,
        ],
      );

  static final $allTransitiveDependencies0 = inboxStartProvider;

  @override
  String debugGetCreateSourceHash() => _$inboxFiltersHash();

  @$internal
  @override
  InboxFilters create() => InboxFilters();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(InboxFilter value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<InboxFilter>(value),
    );
  }
}

String _$inboxFiltersHash() => r'1c94b2c856e85d253244ab54200064b562c5b0be';

abstract class _$InboxFilters extends $Notifier<InboxFilter> {
  InboxFilter build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<InboxFilter, InboxFilter>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<InboxFilter, InboxFilter>,
              InboxFilter,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(inboxView)
final inboxViewProvider = InboxViewProvider._();

final class InboxViewProvider
    extends $FunctionalProvider<InboxView, InboxView, InboxView>
    with $Provider<InboxView> {
  InboxViewProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'inboxViewProvider',
        isAutoDispose: true,
        dependencies: <ProviderOrFamily>[
          inboxSessionProvider,
          inboxFiltersProvider,
        ],
        $allTransitiveDependencies: <ProviderOrFamily>[
          InboxViewProvider.$allTransitiveDependencies0,
          InboxViewProvider.$allTransitiveDependencies1,
          InboxViewProvider.$allTransitiveDependencies2,
        ],
      );

  static final $allTransitiveDependencies0 = inboxSessionProvider;
  static final $allTransitiveDependencies1 = inboxFiltersProvider;
  static final $allTransitiveDependencies2 =
      InboxFiltersProvider.$allTransitiveDependencies0;

  @override
  String debugGetCreateSourceHash() => _$inboxViewHash();

  @$internal
  @override
  $ProviderElement<InboxView> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  InboxView create(Ref ref) {
    return inboxView(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(InboxView value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<InboxView>(value),
    );
  }
}

String _$inboxViewHash() => r'f13cf6bfd1367ef79a107a7251cfa5ea8a243677';

/// The chats ticked by their photos (#423), by contact ID. Only rows on screen
/// count: a search, folder or account filter that hides a ticked chat also
/// lets go of its tick, so the bar never acts on a chat that cannot be seen.

@ProviderFor(InboxPicks)
final inboxPicksProvider = InboxPicksProvider._();

/// The chats ticked by their photos (#423), by contact ID. Only rows on screen
/// count: a search, folder or account filter that hides a ticked chat also
/// lets go of its tick, so the bar never acts on a chat that cannot be seen.
final class InboxPicksProvider
    extends $NotifierProvider<InboxPicks, ISet<String>> {
  /// The chats ticked by their photos (#423), by contact ID. Only rows on screen
  /// count: a search, folder or account filter that hides a ticked chat also
  /// lets go of its tick, so the bar never acts on a chat that cannot be seen.
  InboxPicksProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'inboxPicksProvider',
        isAutoDispose: true,
        dependencies: <ProviderOrFamily>[inboxViewProvider],
        $allTransitiveDependencies: <ProviderOrFamily>{
          InboxPicksProvider.$allTransitiveDependencies0,
          InboxPicksProvider.$allTransitiveDependencies1,
          InboxPicksProvider.$allTransitiveDependencies2,
          InboxPicksProvider.$allTransitiveDependencies3,
        },
      );

  static final $allTransitiveDependencies0 = inboxViewProvider;
  static final $allTransitiveDependencies1 =
      InboxViewProvider.$allTransitiveDependencies0;
  static final $allTransitiveDependencies2 =
      InboxViewProvider.$allTransitiveDependencies1;
  static final $allTransitiveDependencies3 =
      InboxViewProvider.$allTransitiveDependencies2;

  @override
  String debugGetCreateSourceHash() => _$inboxPicksHash();

  @$internal
  @override
  InboxPicks create() => InboxPicks();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ISet<String> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ISet<String>>(value),
    );
  }
}

String _$inboxPicksHash() => r'58819bc91cbf08f822f0269c74ec892f46546d72';

/// The chats ticked by their photos (#423), by contact ID. Only rows on screen
/// count: a search, folder or account filter that hides a ticked chat also
/// lets go of its tick, so the bar never acts on a chat that cannot be seen.

abstract class _$InboxPicks extends $Notifier<ISet<String>> {
  ISet<String> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<ISet<String>, ISet<String>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<ISet<String>, ISet<String>>,
              ISet<String>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(inboxRow)
final inboxRowProvider = InboxRowProvider._();

final class InboxRowProvider
    extends $FunctionalProvider<InboxRowSpec, InboxRowSpec, InboxRowSpec>
    with $Provider<InboxRowSpec> {
  InboxRowProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'inboxRowProvider',
        isAutoDispose: true,
        dependencies: <ProviderOrFamily>[],
        $allTransitiveDependencies: <ProviderOrFamily>[],
      );

  @override
  String debugGetCreateSourceHash() => _$inboxRowHash();

  @$internal
  @override
  $ProviderElement<InboxRowSpec> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  InboxRowSpec create(Ref ref) {
    return inboxRow(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(InboxRowSpec value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<InboxRowSpec>(value),
    );
  }
}

String _$inboxRowHash() => r'5048b4bcada38eeaa67bd3dd3b78e0cf579c4c25';
