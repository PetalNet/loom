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
/// A thread sends receipts of its own (#236), and the chat counts its replies
/// as unread too. [SeenUpTo] has the one rule for when each is read.

@ProviderFor(Receipts)
final receiptsProvider = ReceiptsProvider._();

/// Marks what the open chat shows as read, once someone can see it: the chat
/// is in front, at its newest message, in an app that is too.
///
/// A thread sends receipts of its own (#236), and the chat counts its replies
/// as unread too. [SeenUpTo] has the one rule for when each is read.
final class ReceiptsProvider extends $NotifierProvider<Receipts, Unseen> {
  /// Marks what the open chat shows as read, once someone can see it: the chat
  /// is in front, at its newest message, in an app that is too.
  ///
  /// A thread sends receipts of its own (#236), and the chat counts its replies
  /// as unread too. [SeenUpTo] has the one rule for when each is read.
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
  Override overrideWithValue(Unseen value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Unseen>(value),
    );
  }
}

String _$receiptsHash() => r'8eb67c8c3453febfe4f51a4708304a0a83c78f2e';

/// Marks what the open chat shows as read, once someone can see it: the chat
/// is in front, at its newest message, in an app that is too.
///
/// A thread sends receipts of its own (#236), and the chat counts its replies
/// as unread too. [SeenUpTo] has the one rule for when each is read.

abstract class _$Receipts extends $Notifier<Unseen> {
  Unseen build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<Unseen, Unseen>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Unseen, Unseen>,
              Unseen,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
