// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'warm_chats.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Keeps the newest chats' timelines loaded while the inbox is up, so that
/// opening one paints its messages at once (#525).

@ProviderFor(WarmChats)
final warmChatsProvider = WarmChatsFamily._();

/// Keeps the newest chats' timelines loaded while the inbox is up, so that
/// opening one paints its messages at once (#525).
final class WarmChatsProvider extends $NotifierProvider<WarmChats, void> {
  /// Keeps the newest chats' timelines loaded while the inbox is up, so that
  /// opening one paints its messages at once (#525).
  WarmChatsProvider._({
    required WarmChatsFamily super.from,
    required LoomSession super.argument,
  }) : super(
         retry: null,
         name: r'warmChatsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$warmChatsHash();

  @override
  String toString() {
    return r'warmChatsProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  WarmChats create() => WarmChats();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is WarmChatsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$warmChatsHash() => r'51ea3b91dc55889024429776d14642ecef721bcd';

/// Keeps the newest chats' timelines loaded while the inbox is up, so that
/// opening one paints its messages at once (#525).

final class WarmChatsFamily extends $Family
    with $ClassFamilyOverride<WarmChats, void, void, void, LoomSession> {
  WarmChatsFamily._()
    : super(
        retry: null,
        name: r'warmChatsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Keeps the newest chats' timelines loaded while the inbox is up, so that
  /// opening one paints its messages at once (#525).

  WarmChatsProvider call(LoomSession session) =>
      WarmChatsProvider._(argument: session, from: this);

  @override
  String toString() => r'warmChatsProvider';
}

/// Keeps the newest chats' timelines loaded while the inbox is up, so that
/// opening one paints its messages at once (#525).

abstract class _$WarmChats extends $Notifier<void> {
  late final _$args = ref.$arg as LoomSession;
  LoomSession get session => _$args;

  void build(LoomSession session);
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
    return element.handleCreate(ref, () => build(_$args));
  }
}
