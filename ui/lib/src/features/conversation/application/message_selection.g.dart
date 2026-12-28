// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'message_selection.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The messages ticked in the open chat. Any at all is select mode.

@ProviderFor(MessageSelection)
final messageSelectionProvider = MessageSelectionProvider._();

/// The messages ticked in the open chat. Any at all is select mode.
final class MessageSelectionProvider
    extends $NotifierProvider<MessageSelection, ISet<MessageKey>> {
  /// The messages ticked in the open chat. Any at all is select mode.
  MessageSelectionProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'messageSelectionProvider',
        isAutoDispose: true,
        dependencies: <ProviderOrFamily>[currentChatProvider],
        $allTransitiveDependencies: <ProviderOrFamily>[
          MessageSelectionProvider.$allTransitiveDependencies0,
        ],
      );

  static final $allTransitiveDependencies0 = currentChatProvider;

  @override
  String debugGetCreateSourceHash() => _$messageSelectionHash();

  @$internal
  @override
  MessageSelection create() => MessageSelection();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ISet<MessageKey> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ISet<MessageKey>>(value),
    );
  }
}

String _$messageSelectionHash() => r'ba47e25e58d209b4089f75fc26aebed59c4e061c';

/// The messages ticked in the open chat. Any at all is select mode.

abstract class _$MessageSelection extends $Notifier<ISet<MessageKey>> {
  ISet<MessageKey> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<ISet<MessageKey>, ISet<MessageKey>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<ISet<MessageKey>, ISet<MessageKey>>,
              ISet<MessageKey>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
