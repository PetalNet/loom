// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'chat_controls.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(chatControls)
final chatControlsProvider = ChatControlsProvider._();

final class ChatControlsProvider
    extends $FunctionalProvider<ChatControls, ChatControls, ChatControls>
    with $Provider<ChatControls> {
  ChatControlsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'chatControlsProvider',
        isAutoDispose: true,
        dependencies: <ProviderOrFamily>[
          currentChatProvider,
          chatAdapterProvider,
        ],
        $allTransitiveDependencies: <ProviderOrFamily>{
          ChatControlsProvider.$allTransitiveDependencies0,
          ChatControlsProvider.$allTransitiveDependencies1,
          ChatControlsProvider.$allTransitiveDependencies2,
          ChatControlsProvider.$allTransitiveDependencies3,
        },
      );

  static final $allTransitiveDependencies0 = currentChatProvider;
  static final $allTransitiveDependencies1 = chatAdapterProvider;
  static final $allTransitiveDependencies2 =
      ChatAdapterProvider.$allTransitiveDependencies1;
  static final $allTransitiveDependencies3 =
      ChatAdapterProvider.$allTransitiveDependencies2;

  @override
  String debugGetCreateSourceHash() => _$chatControlsHash();

  @$internal
  @override
  $ProviderElement<ChatControls> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  ChatControls create(Ref ref) {
    return chatControls(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ChatControls value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ChatControls>(value),
    );
  }
}

String _$chatControlsHash() => r'8a410962f7de7740904acd04f277971412407e45';
