// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'message_dialogs.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// What a message opens over the chat: its menu, the reaction picker, the
/// lightbox. They belong to the page, not to the row, which may scroll away
/// or be replaced by a newer one while they are up.

@ProviderFor(MessageDialogs)
final messageDialogsProvider = MessageDialogsProvider._();

/// What a message opens over the chat: its menu, the reaction picker, the
/// lightbox. They belong to the page, not to the row, which may scroll away
/// or be replaced by a newer one while they are up.
final class MessageDialogsProvider
    extends $NotifierProvider<MessageDialogs, void> {
  /// What a message opens over the chat: its menu, the reaction picker, the
  /// lightbox. They belong to the page, not to the row, which may scroll away
  /// or be replaced by a newer one while they are up.
  MessageDialogsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'messageDialogsProvider',
        isAutoDispose: true,
        dependencies: <ProviderOrFamily>[
          currentChatProvider,
          chatRouteProvider,
          chatControlsProvider,
          shownTimelineProvider,
          chatHistoryProvider,
          composerProvider,
          messageActionsProvider,
          messageSelectionProvider,
        ],
        $allTransitiveDependencies: <ProviderOrFamily>{
          MessageDialogsProvider.$allTransitiveDependencies0,
          MessageDialogsProvider.$allTransitiveDependencies1,
          MessageDialogsProvider.$allTransitiveDependencies2,
          MessageDialogsProvider.$allTransitiveDependencies3,
          MessageDialogsProvider.$allTransitiveDependencies4,
          MessageDialogsProvider.$allTransitiveDependencies5,
          MessageDialogsProvider.$allTransitiveDependencies6,
          MessageDialogsProvider.$allTransitiveDependencies7,
          MessageDialogsProvider.$allTransitiveDependencies8,
          MessageDialogsProvider.$allTransitiveDependencies9,
          MessageDialogsProvider.$allTransitiveDependencies10,
          MessageDialogsProvider.$allTransitiveDependencies11,
          MessageDialogsProvider.$allTransitiveDependencies12,
          MessageDialogsProvider.$allTransitiveDependencies13,
          MessageDialogsProvider.$allTransitiveDependencies14,
          MessageDialogsProvider.$allTransitiveDependencies15,
        },
      );

  static final $allTransitiveDependencies0 = currentChatProvider;
  static final $allTransitiveDependencies1 = chatRouteProvider;
  static final $allTransitiveDependencies2 =
      ChatRouteProvider.$allTransitiveDependencies1;
  static final $allTransitiveDependencies3 = chatControlsProvider;
  static final $allTransitiveDependencies4 =
      ChatControlsProvider.$allTransitiveDependencies0;
  static final $allTransitiveDependencies5 = shownTimelineProvider;
  static final $allTransitiveDependencies6 =
      ShownTimelineProvider.$allTransitiveDependencies1;
  static final $allTransitiveDependencies7 = chatHistoryProvider;
  static final $allTransitiveDependencies8 =
      ChatHistoryProvider.$allTransitiveDependencies1;
  static final $allTransitiveDependencies9 =
      ChatHistoryProvider.$allTransitiveDependencies8;
  static final $allTransitiveDependencies10 =
      ChatHistoryProvider.$allTransitiveDependencies9;
  static final $allTransitiveDependencies11 =
      ChatHistoryProvider.$allTransitiveDependencies10;
  static final $allTransitiveDependencies12 =
      ChatHistoryProvider.$allTransitiveDependencies11;
  static final $allTransitiveDependencies13 =
      ChatHistoryProvider.$allTransitiveDependencies12;
  static final $allTransitiveDependencies14 = messageActionsProvider;
  static final $allTransitiveDependencies15 = messageSelectionProvider;

  @override
  String debugGetCreateSourceHash() => _$messageDialogsHash();

  @$internal
  @override
  MessageDialogs create() => MessageDialogs();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$messageDialogsHash() => r'7460e4589804f134982be058c9d738e81968e98b';

/// What a message opens over the chat: its menu, the reaction picker, the
/// lightbox. They belong to the page, not to the row, which may scroll away
/// or be replaced by a newer one while they are up.

abstract class _$MessageDialogs extends $Notifier<void> {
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
