// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'receipts.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Marks what the open chat shows as read, once someone can see it: the chat
/// is in front, at its newest message, in an app that is too.

@ProviderFor(Receipts)
final receiptsProvider = ReceiptsProvider._();

/// Marks what the open chat shows as read, once someone can see it: the chat
/// is in front, at its newest message, in an app that is too.
final class ReceiptsProvider extends $NotifierProvider<Receipts, void> {
  /// Marks what the open chat shows as read, once someone can see it: the chat
  /// is in front, at its newest message, in an app that is too.
  ReceiptsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'receiptsProvider',
        isAutoDispose: true,
        dependencies: <ProviderOrFamily>[
          currentChatProvider,
          shownTimelineProvider,
          chatFailingProvider,
          newMessagesProvider,
        ],
        $allTransitiveDependencies: <ProviderOrFamily>{
          ReceiptsProvider.$allTransitiveDependencies0,
          ReceiptsProvider.$allTransitiveDependencies1,
          ReceiptsProvider.$allTransitiveDependencies2,
          ReceiptsProvider.$allTransitiveDependencies3,
          ReceiptsProvider.$allTransitiveDependencies4,
          ReceiptsProvider.$allTransitiveDependencies5,
          ReceiptsProvider.$allTransitiveDependencies6,
          ReceiptsProvider.$allTransitiveDependencies7,
        },
      );

  static final $allTransitiveDependencies0 = currentChatProvider;
  static final $allTransitiveDependencies1 = shownTimelineProvider;
  static final $allTransitiveDependencies2 =
      ShownTimelineProvider.$allTransitiveDependencies1;
  static final $allTransitiveDependencies3 =
      ShownTimelineProvider.$allTransitiveDependencies2;
  static final $allTransitiveDependencies4 =
      ShownTimelineProvider.$allTransitiveDependencies3;
  static final $allTransitiveDependencies5 = chatFailingProvider;
  static final $allTransitiveDependencies6 =
      ChatFailingProvider.$allTransitiveDependencies0;
  static final $allTransitiveDependencies7 = newMessagesProvider;

  @override
  String debugGetCreateSourceHash() => _$receiptsHash();

  @$internal
  @override
  Receipts create() => Receipts();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$receiptsHash() => r'15cd1d55cd2a36800b71354ba2489e54bf557ce2';

/// Marks what the open chat shows as read, once someone can see it: the chat
/// is in front, at its newest message, in an app that is too.

abstract class _$Receipts extends $Notifier<void> {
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
