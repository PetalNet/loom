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

/// The one room the chat shows, or null when it shows all of the person's.

@ProviderFor(shownRoom)
final shownRoomProvider = ShownRoomProvider._();

/// The one room the chat shows, or null when it shows all of the person's.

final class ShownRoomProvider
    extends $FunctionalProvider<String?, String?, String?>
    with $Provider<String?> {
  /// The one room the chat shows, or null when it shows all of the person's.
  ShownRoomProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'shownRoomProvider',
        isAutoDispose: true,
        dependencies: <ProviderOrFamily>[
          currentChatProvider,
          chatRouteProvider,
        ],
        $allTransitiveDependencies: <ProviderOrFamily>[
          ShownRoomProvider.$allTransitiveDependencies0,
          ShownRoomProvider.$allTransitiveDependencies1,
          ShownRoomProvider.$allTransitiveDependencies2,
        ],
      );

  static final $allTransitiveDependencies0 = currentChatProvider;
  static final $allTransitiveDependencies1 = chatRouteProvider;
  static final $allTransitiveDependencies2 =
      ChatRouteProvider.$allTransitiveDependencies1;

  @override
  String debugGetCreateSourceHash() => _$shownRoomHash();

  @$internal
  @override
  $ProviderElement<String?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  String? create(Ref ref) {
    return shownRoom(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(String? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<String?>(value),
    );
  }
}

String _$shownRoomHash() => r'ac6d9efcbc6c5fa20213f05a85432865af792890';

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
          shownRoomProvider,
        ],
        $allTransitiveDependencies: <ProviderOrFamily>{
          ShownTimelineProvider.$allTransitiveDependencies0,
          ShownTimelineProvider.$allTransitiveDependencies1,
          ShownTimelineProvider.$allTransitiveDependencies2,
          ShownTimelineProvider.$allTransitiveDependencies3,
        },
      );

  static final $allTransitiveDependencies0 = currentChatProvider;
  static final $allTransitiveDependencies1 = shownRoomProvider;
  static final $allTransitiveDependencies2 =
      ShownRoomProvider.$allTransitiveDependencies1;
  static final $allTransitiveDependencies3 =
      ShownRoomProvider.$allTransitiveDependencies2;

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

String _$shownTimelineHash() => r'0cef9f204d591c900e17e9575f6bcda2c1c2449b';

/// Whether the network the chat sends on has lost its connection.

@ProviderFor(chatOffline)
final chatOfflineProvider = ChatOfflineProvider._();

/// Whether the network the chat sends on has lost its connection.

final class ChatOfflineProvider extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// Whether the network the chat sends on has lost its connection.
  ChatOfflineProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'chatOfflineProvider',
        isAutoDispose: true,
        dependencies: <ProviderOrFamily>[
          currentChatProvider,
          chatRouteProvider,
        ],
        $allTransitiveDependencies: <ProviderOrFamily>[
          ChatOfflineProvider.$allTransitiveDependencies0,
          ChatOfflineProvider.$allTransitiveDependencies1,
          ChatOfflineProvider.$allTransitiveDependencies2,
        ],
      );

  static final $allTransitiveDependencies0 = currentChatProvider;
  static final $allTransitiveDependencies1 = chatRouteProvider;
  static final $allTransitiveDependencies2 =
      ChatRouteProvider.$allTransitiveDependencies1;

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

String _$chatOfflineHash() => r'5177926945cf3db10fe263e5dffbb3aba6a3c4d0';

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
        dependencies: <ProviderOrFamily>[
          currentChatProvider,
          chatRouteProvider,
        ],
        $allTransitiveDependencies: <ProviderOrFamily>[
          ChatFailingProvider.$allTransitiveDependencies0,
          ChatFailingProvider.$allTransitiveDependencies1,
          ChatFailingProvider.$allTransitiveDependencies2,
        ],
      );

  static final $allTransitiveDependencies0 = currentChatProvider;
  static final $allTransitiveDependencies1 = chatRouteProvider;
  static final $allTransitiveDependencies2 =
      ChatRouteProvider.$allTransitiveDependencies1;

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

String _$chatFailingHash() => r'5e2699f7e720e889a5eeb7090cc0cbaa789d7441';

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

String _$chatRoomsHash() => r'44cdc4cde1203eeeac75671582d91fe6025a3fe2';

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

String _$networkNamesHash() => r'00a83746b80022bbb24d168a3d22c9b02f52d65a';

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
          shownRoomProvider,
        ],
        $allTransitiveDependencies: <ProviderOrFamily>{
          HeardProvider.$allTransitiveDependencies0,
          HeardProvider.$allTransitiveDependencies1,
          HeardProvider.$allTransitiveDependencies2,
          HeardProvider.$allTransitiveDependencies3,
        },
      );

  static final $allTransitiveDependencies0 = currentChatProvider;
  static final $allTransitiveDependencies1 = shownRoomProvider;
  static final $allTransitiveDependencies2 =
      ShownRoomProvider.$allTransitiveDependencies1;
  static final $allTransitiveDependencies3 =
      ShownRoomProvider.$allTransitiveDependencies2;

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

String _$heardHash() => r'6496dca6a97fe276ec7657c12044614787e71231';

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

String _$chatAdapterHash() => r'746e13915f959037931dbf9ff7de8eff92fa90bd';
