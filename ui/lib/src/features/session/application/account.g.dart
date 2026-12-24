// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'account.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(Account)
final accountProvider = AccountProvider._();

final class AccountProvider
    extends $AsyncNotifierProvider<Account, LoomSession?> {
  AccountProvider._()
    : super(
        from: null,
        argument: null,
        retry: noRetry,
        name: r'accountProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$accountHash();

  @$internal
  @override
  Account create() => Account();
}

String _$accountHash() => r'ef98d80b85780cd9ffddc09655fbe8b792c972b8';

abstract class _$Account extends $AsyncNotifier<LoomSession?> {
  FutureOr<LoomSession?> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<LoomSession?>, LoomSession?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<LoomSession?>, LoomSession?>,
              AsyncValue<LoomSession?>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The signed-in account's session, for every screen shown while one is open.
///
/// Signing out empties the account a moment before its last screens fade out,
/// so until then this keeps the session they were showing.

@ProviderFor(CurrentSession)
final currentSessionProvider = CurrentSessionProvider._();

/// The signed-in account's session, for every screen shown while one is open.
///
/// Signing out empties the account a moment before its last screens fade out,
/// so until then this keeps the session they were showing.
final class CurrentSessionProvider
    extends $NotifierProvider<CurrentSession, LoomSession> {
  /// The signed-in account's session, for every screen shown while one is open.
  ///
  /// Signing out empties the account a moment before its last screens fade out,
  /// so until then this keeps the session they were showing.
  CurrentSessionProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'currentSessionProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$currentSessionHash();

  @$internal
  @override
  CurrentSession create() => CurrentSession();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(LoomSession value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<LoomSession>(value),
    );
  }
}

String _$currentSessionHash() => r'abc99f72a778d21f0c0ae092e6e2e89dee4ebd71';

/// The signed-in account's session, for every screen shown while one is open.
///
/// Signing out empties the account a moment before its last screens fade out,
/// so until then this keeps the session they were showing.

abstract class _$CurrentSession extends $Notifier<LoomSession> {
  LoomSession build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<LoomSession, LoomSession>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<LoomSession, LoomSession>,
              LoomSession,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Whether the app runs the offline preview: the fixture account with every
/// network to explore. Only `previewOverrides` sets it; screens read it to
/// label the preview, never to ask what kind of session they hold.

@ProviderFor(offlinePreview)
final offlinePreviewProvider = OfflinePreviewProvider._();

/// Whether the app runs the offline preview: the fixture account with every
/// network to explore. Only `previewOverrides` sets it; screens read it to
/// label the preview, never to ask what kind of session they hold.

final class OfflinePreviewProvider extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// Whether the app runs the offline preview: the fixture account with every
  /// network to explore. Only `previewOverrides` sets it; screens read it to
  /// label the preview, never to ask what kind of session they hold.
  OfflinePreviewProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'offlinePreviewProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$offlinePreviewHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return offlinePreview(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$offlinePreviewHash() => r'f3af637ecfe075622830d35f7728e92749bd0ac5';
