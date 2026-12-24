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
        dependencies: <ProviderOrFamily>[chatAdapterProvider],
        $allTransitiveDependencies: <ProviderOrFamily>{
          ChatControlsProvider.$allTransitiveDependencies0,
          ChatControlsProvider.$allTransitiveDependencies1,
          ChatControlsProvider.$allTransitiveDependencies2,
          ChatControlsProvider.$allTransitiveDependencies3,
        },
      );

  static final $allTransitiveDependencies0 = chatAdapterProvider;
  static final $allTransitiveDependencies1 =
      ChatAdapterProvider.$allTransitiveDependencies0;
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

String _$chatControlsHash() => r'c20a404327057f1e3c9f96548aa4497514a3d68a';
