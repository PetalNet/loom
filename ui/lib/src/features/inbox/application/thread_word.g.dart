// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'thread_word.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// What the Loom thread says. It changes as Loom opens and as someone comes
/// back to it after [_awayFor], and never while they are looking, except that
/// a network going down ties a knot until it is back.

@ProviderFor(ThreadWord)
final threadWordProvider = ThreadWordFamily._();

/// What the Loom thread says. It changes as Loom opens and as someone comes
/// back to it after [_awayFor], and never while they are looking, except that
/// a network going down ties a knot until it is back.
final class ThreadWordProvider
    extends $NotifierProvider<ThreadWord, ThreadSaying?> {
  /// What the Loom thread says. It changes as Loom opens and as someone comes
  /// back to it after [_awayFor], and never while they are looking, except that
  /// a network going down ties a knot until it is back.
  ThreadWordProvider._({
    required ThreadWordFamily super.from,
    required LoomSession super.argument,
  }) : super(
         retry: null,
         name: r'threadWordProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$threadWordHash();

  @override
  String toString() {
    return r'threadWordProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  ThreadWord create() => ThreadWord();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ThreadSaying? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ThreadSaying?>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ThreadWordProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$threadWordHash() => r'eb0e4fd7782adc8f66e0e8bc2b5d62fb054556f1';

/// What the Loom thread says. It changes as Loom opens and as someone comes
/// back to it after [_awayFor], and never while they are looking, except that
/// a network going down ties a knot until it is back.

final class ThreadWordFamily extends $Family
    with
        $ClassFamilyOverride<
          ThreadWord,
          ThreadSaying?,
          ThreadSaying?,
          ThreadSaying?,
          LoomSession
        > {
  ThreadWordFamily._()
    : super(
        retry: null,
        name: r'threadWordProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// What the Loom thread says. It changes as Loom opens and as someone comes
  /// back to it after [_awayFor], and never while they are looking, except that
  /// a network going down ties a knot until it is back.

  ThreadWordProvider call(LoomSession session) =>
      ThreadWordProvider._(argument: session, from: this);

  @override
  String toString() => r'threadWordProvider';
}

/// What the Loom thread says. It changes as Loom opens and as someone comes
/// back to it after [_awayFor], and never while they are looking, except that
/// a network going down ties a knot until it is back.

abstract class _$ThreadWord extends $Notifier<ThreadSaying?> {
  late final _$args = ref.$arg as LoomSession;
  LoomSession get session => _$args;

  ThreadSaying? build(LoomSession session);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<ThreadSaying?, ThreadSaying?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<ThreadSaying?, ThreadSaying?>,
              ThreadSaying?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args));
  }
}
