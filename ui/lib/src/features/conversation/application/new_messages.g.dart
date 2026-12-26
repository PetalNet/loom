// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'new_messages.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Places the open chat's "New" line (#250) above what came in since the
/// account last read it, by the server's fully-read marker, so it is in the
/// same place on every device.

@ProviderFor(NewMessages)
final newMessagesProvider = NewMessagesProvider._();

/// Places the open chat's "New" line (#250) above what came in since the
/// account last read it, by the server's fully-read marker, so it is in the
/// same place on every device.
final class NewMessagesProvider
    extends $AsyncNotifierProvider<NewMessages, Map<String, ReadMarker>> {
  /// Places the open chat's "New" line (#250) above what came in since the
  /// account last read it, by the server's fully-read marker, so it is in the
  /// same place on every device.
  NewMessagesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'newMessagesProvider',
        isAutoDispose: true,
        dependencies: <ProviderOrFamily>[
          currentChatProvider,
          shownTimelineProvider,
        ],
        $allTransitiveDependencies: <ProviderOrFamily>{
          NewMessagesProvider.$allTransitiveDependencies0,
          NewMessagesProvider.$allTransitiveDependencies1,
          NewMessagesProvider.$allTransitiveDependencies2,
          NewMessagesProvider.$allTransitiveDependencies3,
          NewMessagesProvider.$allTransitiveDependencies4,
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

  @override
  String debugGetCreateSourceHash() => _$newMessagesHash();

  @$internal
  @override
  NewMessages create() => NewMessages();
}

String _$newMessagesHash() => r'ad7437aa3ce603f37d2bf02e8929198febb68dce';

/// Places the open chat's "New" line (#250) above what came in since the
/// account last read it, by the server's fully-read marker, so it is in the
/// same place on every device.

abstract class _$NewMessages extends $AsyncNotifier<Map<String, ReadMarker>> {
  FutureOr<Map<String, ReadMarker>> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref
            as $Ref<
              AsyncValue<Map<String, ReadMarker>>,
              Map<String, ReadMarker>
            >;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<
                AsyncValue<Map<String, ReadMarker>>,
                Map<String, ReadMarker>
              >,
              AsyncValue<Map<String, ReadMarker>>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
