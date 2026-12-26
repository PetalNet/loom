// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'receipts.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Marks what the open chat shows as read, once someone can see it: the chat
/// is in front, at its newest message, in an app that is too.
///
/// A thread sends receipts of its own (#236). The chat counts a thread's
/// replies as unread, so one that arrives in an open thread is read there too,
/// if nothing else was.

@ProviderFor(Receipts)
final receiptsProvider = ReceiptsProvider._();

/// Marks what the open chat shows as read, once someone can see it: the chat
/// is in front, at its newest message, in an app that is too.
///
/// A thread sends receipts of its own (#236). The chat counts a thread's
/// replies as unread, so one that arrives in an open thread is read there too,
/// if nothing else was.
final class ReceiptsProvider extends $NotifierProvider<Receipts, void> {
  /// Marks what the open chat shows as read, once someone can see it: the chat
  /// is in front, at its newest message, in an app that is too.
  ///
  /// A thread sends receipts of its own (#236). The chat counts a thread's
  /// replies as unread, so one that arrives in an open thread is read there too,
  /// if nothing else was.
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

String _$receiptsHash() => r'8f92f92f973822749ef912666f1022953f1781c5';

/// Marks what the open chat shows as read, once someone can see it: the chat
/// is in front, at its newest message, in an app that is too.
///
/// A thread sends receipts of its own (#236). The chat counts a thread's
/// replies as unread, so one that arrives in an open thread is read there too,
/// if nothing else was.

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
