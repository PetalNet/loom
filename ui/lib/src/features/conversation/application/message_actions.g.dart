// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'message_actions.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// What can be done to a message in the open chat. Each runs as a mutation
/// of that message alone, and a failure shows above the message bar.

@ProviderFor(MessageActions)
final messageActionsProvider = MessageActionsProvider._();

/// What can be done to a message in the open chat. Each runs as a mutation
/// of that message alone, and a failure shows above the message bar.
final class MessageActionsProvider
    extends $NotifierProvider<MessageActions, void> {
  /// What can be done to a message in the open chat. Each runs as a mutation
  /// of that message alone, and a failure shows above the message bar.
  MessageActionsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'messageActionsProvider',
        isAutoDispose: true,
        dependencies: <ProviderOrFamily>[
          currentChatProvider,
          chatRouteProvider,
          composerProvider,
        ],
        $allTransitiveDependencies: <ProviderOrFamily>{
          MessageActionsProvider.$allTransitiveDependencies0,
          MessageActionsProvider.$allTransitiveDependencies1,
          MessageActionsProvider.$allTransitiveDependencies2,
          MessageActionsProvider.$allTransitiveDependencies3,
          MessageActionsProvider.$allTransitiveDependencies4,
          MessageActionsProvider.$allTransitiveDependencies5,
          MessageActionsProvider.$allTransitiveDependencies6,
        },
      );

  static final $allTransitiveDependencies0 = currentChatProvider;
  static final $allTransitiveDependencies1 = chatRouteProvider;
  static final $allTransitiveDependencies2 =
      ChatRouteProvider.$allTransitiveDependencies1;
  static final $allTransitiveDependencies3 = composerProvider;
  static final $allTransitiveDependencies4 =
      ComposerProvider.$allTransitiveDependencies3;
  static final $allTransitiveDependencies5 =
      ComposerProvider.$allTransitiveDependencies4;
  static final $allTransitiveDependencies6 =
      ComposerProvider.$allTransitiveDependencies5;

  @override
  String debugGetCreateSourceHash() => _$messageActionsHash();

  @$internal
  @override
  MessageActions create() => MessageActions();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$messageActionsHash() => r'74a42d375bc311704d33688aa54791bfd507ce77';

/// What can be done to a message in the open chat. Each runs as a mutation
/// of that message alone, and a failure shows above the message bar.

abstract class _$MessageActions extends $Notifier<void> {
  void build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<void, void>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<void, void>,
              void,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
