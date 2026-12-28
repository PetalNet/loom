// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'chat.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The open chat (#291). Each `Conversation` overrides it in a `ProviderScope`
/// of its own, so everything below that depends on it lives as long as that
/// page does.

@ProviderFor(currentChat)
final currentChatProvider = CurrentChatProvider._();

/// The open chat (#291). Each `Conversation` overrides it in a `ProviderScope`
/// of its own, so everything below that depends on it lives as long as that
/// page does.

final class CurrentChatProvider
    extends $FunctionalProvider<ChatEntry, ChatEntry, ChatEntry>
    with $Provider<ChatEntry> {
  /// The open chat (#291). Each `Conversation` overrides it in a `ProviderScope`
  /// of its own, so everything below that depends on it lives as long as that
  /// page does.
  CurrentChatProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'currentChatProvider',
        isAutoDispose: true,
        dependencies: <ProviderOrFamily>[],
        $allTransitiveDependencies: <ProviderOrFamily>[],
      );

  @override
  String debugGetCreateSourceHash() => _$currentChatHash();

  @$internal
  @override
  $ProviderElement<ChatEntry> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  ChatEntry create(Ref ref) {
    return currentChat(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ChatEntry value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ChatEntry>(value),
    );
  }
}

String _$currentChatHash() => r'694f18a08f69ccc36f8b36eb700bf8bd96619276';

/// The search hits the chat was opened at, newest first, identified within
/// their original room.

@ProviderFor(searchMatches)
final searchMatchesProvider = SearchMatchesProvider._();

/// The search hits the chat was opened at, newest first, identified within
/// their original room.

final class SearchMatchesProvider
    extends
        $FunctionalProvider<
          IList<(String, String)>,
          IList<(String, String)>,
          IList<(String, String)>
        >
    with $Provider<IList<(String, String)>> {
  /// The search hits the chat was opened at, newest first, identified within
  /// their original room.
  SearchMatchesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'searchMatchesProvider',
        isAutoDispose: true,
        dependencies: <ProviderOrFamily>[],
        $allTransitiveDependencies: <ProviderOrFamily>[],
      );

  @override
  String debugGetCreateSourceHash() => _$searchMatchesHash();

  @$internal
  @override
  $ProviderElement<IList<(String, String)>> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  IList<(String, String)> create(Ref ref) {
    return searchMatches(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(IList<(String, String)> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<IList<(String, String)>>(value),
    );
  }
}

String _$searchMatchesHash() => r'b6b7710b63465f2a365530733d9f0b2b1abed44a';

/// The network picked to send on.

@ProviderFor(PickedRoute)
final pickedRouteProvider = PickedRouteProvider._();

/// The network picked to send on.
final class PickedRouteProvider
    extends $NotifierProvider<PickedRoute, Endpoint> {
  /// The network picked to send on.
  PickedRouteProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'pickedRouteProvider',
        isAutoDispose: true,
        dependencies: <ProviderOrFamily>[currentChatProvider],
        $allTransitiveDependencies: <ProviderOrFamily>[
          PickedRouteProvider.$allTransitiveDependencies0,
        ],
      );

  static final $allTransitiveDependencies0 = currentChatProvider;

  @override
  String debugGetCreateSourceHash() => _$pickedRouteHash();

  @$internal
  @override
  PickedRoute create() => PickedRoute();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Endpoint value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Endpoint>(value),
    );
  }
}

String _$pickedRouteHash() => r'628559740e0fa3c63ae83371197a3d68a535a876';

/// The network picked to send on.

abstract class _$PickedRoute extends $Notifier<Endpoint> {
  Endpoint build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<Endpoint, Endpoint>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Endpoint, Endpoint>,
              Endpoint,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The route the chat sends on, as the person's routes have it.

@ProviderFor(chatRoute)
final chatRouteProvider = ChatRouteProvider._();

/// The route the chat sends on, as the person's routes have it.

final class ChatRouteProvider
    extends $FunctionalProvider<Endpoint, Endpoint, Endpoint>
    with $Provider<Endpoint> {
  /// The route the chat sends on, as the person's routes have it.
  ChatRouteProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'chatRouteProvider',
        isAutoDispose: true,
        dependencies: <ProviderOrFamily>[
          currentChatProvider,
          pickedRouteProvider,
        ],
        $allTransitiveDependencies: <ProviderOrFamily>[
          ChatRouteProvider.$allTransitiveDependencies0,
          ChatRouteProvider.$allTransitiveDependencies1,
        ],
      );

  static final $allTransitiveDependencies0 = currentChatProvider;
  static final $allTransitiveDependencies1 = pickedRouteProvider;

  @override
  String debugGetCreateSourceHash() => _$chatRouteHash();

  @$internal
  @override
  $ProviderElement<Endpoint> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  Endpoint create(Ref ref) {
    return chatRoute(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Endpoint value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Endpoint>(value),
    );
  }
}

String _$chatRouteHash() => r'efa7d549b3766ece51307b33b11036ab3973941b';

/// The rooms the chat shows, or null when it shows all of the person's: those
/// combined for this chat, or alone the one picked when it is not one of them.

@ProviderFor(shownRooms)
final shownRoomsProvider = ShownRoomsProvider._();

/// The rooms the chat shows, or null when it shows all of the person's: those
/// combined for this chat, or alone the one picked when it is not one of them.

final class ShownRoomsProvider
    extends $FunctionalProvider<ISet<String>?, ISet<String>?, ISet<String>?>
    with $Provider<ISet<String>?> {
  /// The rooms the chat shows, or null when it shows all of the person's: those
  /// combined for this chat, or alone the one picked when it is not one of them.
  ShownRoomsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'shownRoomsProvider',
        isAutoDispose: true,
        dependencies: <ProviderOrFamily>[
          currentChatProvider,
          chatRouteProvider,
        ],
        $allTransitiveDependencies: <ProviderOrFamily>[
          ShownRoomsProvider.$allTransitiveDependencies0,
          ShownRoomsProvider.$allTransitiveDependencies1,
          ShownRoomsProvider.$allTransitiveDependencies2,
        ],
      );

  static final $allTransitiveDependencies0 = currentChatProvider;
  static final $allTransitiveDependencies1 = chatRouteProvider;
  static final $allTransitiveDependencies2 =
      ChatRouteProvider.$allTransitiveDependencies1;

  @override
  String debugGetCreateSourceHash() => _$shownRoomsHash();

  @$internal
  @override
  $ProviderElement<ISet<String>?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  ISet<String>? create(Ref ref) {
    return shownRooms(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ISet<String>? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ISet<String>?>(value),
    );
  }
}

String _$shownRoomsHash() => r'bde5dad69430ec040332ed76c2e2a5c6e897e3a4';

/// Everything that depends on which messages are on screen (the rows, unread
/// boundaries, paging and automatic receipts) follows this one list.

@ProviderFor(shownTimeline)
final shownTimelineProvider = ShownTimelineProvider._();

/// Everything that depends on which messages are on screen (the rows, unread
/// boundaries, paging and automatic receipts) follows this one list.

final class ShownTimelineProvider
    extends $FunctionalProvider<ShownTimeline, ShownTimeline, ShownTimeline>
    with $Provider<ShownTimeline> {
  /// Everything that depends on which messages are on screen (the rows, unread
  /// boundaries, paging and automatic receipts) follows this one list.
  ShownTimelineProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'shownTimelineProvider',
        isAutoDispose: true,
        dependencies: <ProviderOrFamily>[
          currentChatProvider,
          shownRoomsProvider,
        ],
        $allTransitiveDependencies: <ProviderOrFamily>{
          ShownTimelineProvider.$allTransitiveDependencies0,
          ShownTimelineProvider.$allTransitiveDependencies1,
          ShownTimelineProvider.$allTransitiveDependencies2,
          ShownTimelineProvider.$allTransitiveDependencies3,
        },
      );

  static final $allTransitiveDependencies0 = currentChatProvider;
  static final $allTransitiveDependencies1 = shownRoomsProvider;
  static final $allTransitiveDependencies2 =
      ShownRoomsProvider.$allTransitiveDependencies1;
  static final $allTransitiveDependencies3 =
      ShownRoomsProvider.$allTransitiveDependencies2;

  @override
  String debugGetCreateSourceHash() => _$shownTimelineHash();

  @$internal
  @override
  $ProviderElement<ShownTimeline> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  ShownTimeline create(Ref ref) {
    return shownTimeline(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ShownTimeline value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ShownTimeline>(value),
    );
  }
}

String _$shownTimelineHash() => r'8649fed96b0e444590b1ceba9bc66fdb22f9b20f';

/// The connection of the network the chat sends on.

@ProviderFor(chatConnection)
final chatConnectionProvider = ChatConnectionProvider._();

/// The connection of the network the chat sends on.

final class ChatConnectionProvider
    extends
        $FunctionalProvider<
          NetworkConnection,
          NetworkConnection,
          NetworkConnection
        >
    with $Provider<NetworkConnection> {
  /// The connection of the network the chat sends on.
  ChatConnectionProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'chatConnectionProvider',
        isAutoDispose: true,
        dependencies: <ProviderOrFamily>[chatRouteProvider],
        $allTransitiveDependencies: <ProviderOrFamily>[
          ChatConnectionProvider.$allTransitiveDependencies0,
          ChatConnectionProvider.$allTransitiveDependencies1,
          ChatConnectionProvider.$allTransitiveDependencies2,
        ],
      );

  static final $allTransitiveDependencies0 = chatRouteProvider;
  static final $allTransitiveDependencies1 =
      ChatRouteProvider.$allTransitiveDependencies0;
  static final $allTransitiveDependencies2 =
      ChatRouteProvider.$allTransitiveDependencies1;

  @override
  String debugGetCreateSourceHash() => _$chatConnectionHash();

  @$internal
  @override
  $ProviderElement<NetworkConnection> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  NetworkConnection create(Ref ref) {
    return chatConnection(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(NetworkConnection value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<NetworkConnection>(value),
    );
  }
}

String _$chatConnectionHash() => r'278b1ac9cea84f88ec779b69e6274f12347d3b9c';

/// Whether that network has lost its connection.

@ProviderFor(chatOffline)
final chatOfflineProvider = ChatOfflineProvider._();

/// Whether that network has lost its connection.

final class ChatOfflineProvider extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// Whether that network has lost its connection.
  ChatOfflineProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'chatOfflineProvider',
        isAutoDispose: true,
        dependencies: <ProviderOrFamily>[chatConnectionProvider],
        $allTransitiveDependencies: <ProviderOrFamily>{
          ChatOfflineProvider.$allTransitiveDependencies0,
          ChatOfflineProvider.$allTransitiveDependencies1,
          ChatOfflineProvider.$allTransitiveDependencies2,
          ChatOfflineProvider.$allTransitiveDependencies3,
        },
      );

  static final $allTransitiveDependencies0 = chatConnectionProvider;
  static final $allTransitiveDependencies1 =
      ChatConnectionProvider.$allTransitiveDependencies0;
  static final $allTransitiveDependencies2 =
      ChatConnectionProvider.$allTransitiveDependencies1;
  static final $allTransitiveDependencies3 =
      ChatConnectionProvider.$allTransitiveDependencies2;

  @override
  String debugGetCreateSourceHash() => _$chatOfflineHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return chatOffline(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$chatOfflineHash() => r'0e51b9beea9e5d1f89baf9affe696a20d25a3077';

/// Whether that network's last status was a failure, lasting or not.

@ProviderFor(chatFailing)
final chatFailingProvider = ChatFailingProvider._();

/// Whether that network's last status was a failure, lasting or not.

final class ChatFailingProvider extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// Whether that network's last status was a failure, lasting or not.
  ChatFailingProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'chatFailingProvider',
        isAutoDispose: true,
        dependencies: <ProviderOrFamily>[chatConnectionProvider],
        $allTransitiveDependencies: <ProviderOrFamily>{
          ChatFailingProvider.$allTransitiveDependencies0,
          ChatFailingProvider.$allTransitiveDependencies1,
          ChatFailingProvider.$allTransitiveDependencies2,
          ChatFailingProvider.$allTransitiveDependencies3,
        },
      );

  static final $allTransitiveDependencies0 = chatConnectionProvider;
  static final $allTransitiveDependencies1 =
      ChatConnectionProvider.$allTransitiveDependencies0;
  static final $allTransitiveDependencies2 =
      ChatConnectionProvider.$allTransitiveDependencies1;
  static final $allTransitiveDependencies3 =
      ChatConnectionProvider.$allTransitiveDependencies2;

  @override
  String debugGetCreateSourceHash() => _$chatFailingHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return chatFailing(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$chatFailingHash() => r'd91385519f5f8c5c799404b26c8f73f0d5601c95';

/// Another room's update (a message elsewhere, its unread count) leaves this
/// as it was.

@ProviderFor(chatRooms)
final chatRoomsProvider = ChatRoomsProvider._();

/// Another room's update (a message elsewhere, its unread count) leaves this
/// as it was.

final class ChatRoomsProvider
    extends $FunctionalProvider<ChatRooms, ChatRooms, ChatRooms>
    with $Provider<ChatRooms> {
  /// Another room's update (a message elsewhere, its unread count) leaves this
  /// as it was.
  ChatRoomsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'chatRoomsProvider',
        isAutoDispose: true,
        dependencies: <ProviderOrFamily>[
          currentChatProvider,
          chatRouteProvider,
        ],
        $allTransitiveDependencies: <ProviderOrFamily>[
          ChatRoomsProvider.$allTransitiveDependencies0,
          ChatRoomsProvider.$allTransitiveDependencies1,
          ChatRoomsProvider.$allTransitiveDependencies2,
        ],
      );

  static final $allTransitiveDependencies0 = currentChatProvider;
  static final $allTransitiveDependencies1 = chatRouteProvider;
  static final $allTransitiveDependencies2 =
      ChatRouteProvider.$allTransitiveDependencies1;

  @override
  String debugGetCreateSourceHash() => _$chatRoomsHash();

  @$internal
  @override
  $ProviderElement<ChatRooms> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  ChatRooms create(Ref ref) {
    return chatRooms(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ChatRooms value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ChatRooms>(value),
    );
  }
}

String _$chatRoomsHash() => r'427cc5d834387a97b57f1e8d067b103cc99d5dcd';

/// Each of the chat's networks by the name to show, by room.

@ProviderFor(networkNames)
final networkNamesProvider = NetworkNamesProvider._();

/// Each of the chat's networks by the name to show, by room.

final class NetworkNamesProvider
    extends
        $FunctionalProvider<
          IMap<String, String>,
          IMap<String, String>,
          IMap<String, String>
        >
    with $Provider<IMap<String, String>> {
  /// Each of the chat's networks by the name to show, by room.
  NetworkNamesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'networkNamesProvider',
        isAutoDispose: true,
        dependencies: <ProviderOrFamily>[currentChatProvider],
        $allTransitiveDependencies: <ProviderOrFamily>[
          NetworkNamesProvider.$allTransitiveDependencies0,
        ],
      );

  static final $allTransitiveDependencies0 = currentChatProvider;

  @override
  String debugGetCreateSourceHash() => _$networkNamesHash();

  @$internal
  @override
  $ProviderElement<IMap<String, String>> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  IMap<String, String> create(Ref ref) {
    return networkNames(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(IMap<String, String> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<IMap<String, String>>(value),
    );
  }
}

String _$networkNamesHash() => r'6efff0d4690ce6d48c34c180cd180ad5639a631b';

/// Their latest message here.

@ProviderFor(heard)
final heardProvider = HeardProvider._();

/// Their latest message here.

final class HeardProvider extends $FunctionalProvider<Event?, Event?, Event?>
    with $Provider<Event?> {
  /// Their latest message here.
  HeardProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'heardProvider',
        isAutoDispose: true,
        dependencies: <ProviderOrFamily>[
          currentChatProvider,
          shownRoomsProvider,
        ],
        $allTransitiveDependencies: <ProviderOrFamily>{
          HeardProvider.$allTransitiveDependencies0,
          HeardProvider.$allTransitiveDependencies1,
          HeardProvider.$allTransitiveDependencies2,
          HeardProvider.$allTransitiveDependencies3,
        },
      );

  static final $allTransitiveDependencies0 = currentChatProvider;
  static final $allTransitiveDependencies1 = shownRoomsProvider;
  static final $allTransitiveDependencies2 =
      ShownRoomsProvider.$allTransitiveDependencies1;
  static final $allTransitiveDependencies3 =
      ShownRoomsProvider.$allTransitiveDependencies2;

  @override
  String debugGetCreateSourceHash() => _$heardHash();

  @$internal
  @override
  $ProviderElement<Event?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  Event? create(Ref ref) {
    return heard(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Event? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Event?>(value),
    );
  }
}

String _$heardHash() => r'41d983e3310fa6a1038c9ffd554e991a972cf3bf';

/// How the network the chat sends on talks to it.

@ProviderFor(chatAdapter)
final chatAdapterProvider = ChatAdapterProvider._();

/// How the network the chat sends on talks to it.

final class ChatAdapterProvider
    extends $FunctionalProvider<ChatAdapter, ChatAdapter, ChatAdapter>
    with $Provider<ChatAdapter> {
  /// How the network the chat sends on talks to it.
  ChatAdapterProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'chatAdapterProvider',
        isAutoDispose: true,
        dependencies: <ProviderOrFamily>[
          currentChatProvider,
          chatRouteProvider,
        ],
        $allTransitiveDependencies: <ProviderOrFamily>[
          ChatAdapterProvider.$allTransitiveDependencies0,
          ChatAdapterProvider.$allTransitiveDependencies1,
          ChatAdapterProvider.$allTransitiveDependencies2,
        ],
      );

  static final $allTransitiveDependencies0 = currentChatProvider;
  static final $allTransitiveDependencies1 = chatRouteProvider;
  static final $allTransitiveDependencies2 =
      ChatRouteProvider.$allTransitiveDependencies1;

  @override
  String debugGetCreateSourceHash() => _$chatAdapterHash();

  @$internal
  @override
  $ProviderElement<ChatAdapter> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  ChatAdapter create(Ref ref) {
    return chatAdapter(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ChatAdapter value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ChatAdapter>(value),
    );
  }
}

String _$chatAdapterHash() => r'7849946772b582d9f1a0523cae861ecd8d563d75';
