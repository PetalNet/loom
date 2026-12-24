// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sync.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(syncStatus)
final syncStatusProvider = SyncStatusFamily._();

final class SyncStatusProvider
    extends $FunctionalProvider<AsyncValue<String>, String, Stream<String>>
    with $FutureModifier<String>, $StreamProvider<String> {
  SyncStatusProvider._({
    required SyncStatusFamily super.from,
    required LoomSession super.argument,
  }) : super(
         retry: noRetry,
         name: r'syncStatusProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$syncStatusHash();

  @override
  String toString() {
    return r'syncStatusProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $StreamProviderElement<String> $createElement($ProviderPointer pointer) =>
      $StreamProviderElement(pointer);

  @override
  Stream<String> create(Ref ref) {
    final argument = this.argument as LoomSession;
    return syncStatus(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is SyncStatusProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$syncStatusHash() => r'9e95b44c742b8d5d1e1884c52c38899b00485b0e';

final class SyncStatusFamily extends $Family
    with $FunctionalFamilyOverride<Stream<String>, LoomSession> {
  SyncStatusFamily._()
    : super(
        retry: noRetry,
        name: r'syncStatusProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  SyncStatusProvider call(LoomSession session) =>
      SyncStatusProvider._(argument: session, from: this);

  @override
  String toString() => r'syncStatusProvider';
}

/// How many chats' history an explicit recovery has decrypted, of how many.
/// The core has no event for it, so this asks each second, and only while a
/// screen that shows it is in front.

@ProviderFor(historyProgress)
final historyProgressProvider = HistoryProgressFamily._();

/// How many chats' history an explicit recovery has decrypted, of how many.
/// The core has no event for it, so this asks each second, and only while a
/// screen that shows it is in front.

final class HistoryProgressProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<int>?>,
          List<int>?,
          Stream<List<int>?>
        >
    with $FutureModifier<List<int>?>, $StreamProvider<List<int>?> {
  /// How many chats' history an explicit recovery has decrypted, of how many.
  /// The core has no event for it, so this asks each second, and only while a
  /// screen that shows it is in front.
  HistoryProgressProvider._({
    required HistoryProgressFamily super.from,
    required LoomSession super.argument,
  }) : super(
         retry: noRetry,
         name: r'historyProgressProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$historyProgressHash();

  @override
  String toString() {
    return r'historyProgressProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $StreamProviderElement<List<int>?> $createElement($ProviderPointer pointer) =>
      $StreamProviderElement(pointer);

  @override
  Stream<List<int>?> create(Ref ref) {
    final argument = this.argument as LoomSession;
    return historyProgress(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is HistoryProgressProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$historyProgressHash() => r'8e15468f1d46a9f008111508ffd73de2e1af987d';

/// How many chats' history an explicit recovery has decrypted, of how many.
/// The core has no event for it, so this asks each second, and only while a
/// screen that shows it is in front.

final class HistoryProgressFamily extends $Family
    with $FunctionalFamilyOverride<Stream<List<int>?>, LoomSession> {
  HistoryProgressFamily._()
    : super(
        retry: noRetry,
        name: r'historyProgressProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// How many chats' history an explicit recovery has decrypted, of how many.
  /// The core has no event for it, so this asks each second, and only while a
  /// screen that shows it is in front.

  HistoryProgressProvider call(LoomSession session) =>
      HistoryProgressProvider._(argument: session, from: this);

  @override
  String toString() => r'historyProgressProvider';
}
