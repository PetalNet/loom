// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'quoted.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The message [id] a draft from another device replies to, as this device
/// knows it (#465): in the chat, or looked up. It has no value until it is
/// found, and may never be. The homeserver may be asked for it, so only once.

@ProviderFor(quoted)
final quotedProvider = QuotedFamily._();

/// The message [id] a draft from another device replies to, as this device
/// knows it (#465): in the chat, or looked up. It has no value until it is
/// found, and may never be. The homeserver may be asked for it, so only once.

final class QuotedProvider
    extends $FunctionalProvider<AsyncValue<Event?>, Event?, FutureOr<Event?>>
    with $FutureModifier<Event?>, $FutureProvider<Event?> {
  /// The message [id] a draft from another device replies to, as this device
  /// knows it (#465): in the chat, or looked up. It has no value until it is
  /// found, and may never be. The homeserver may be asked for it, so only once.
  QuotedProvider._({
    required QuotedFamily super.from,
    required (LoomSession, String, String) super.argument,
  }) : super(
         retry: noRetry,
         name: r'quotedProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$quotedHash();

  @override
  String toString() {
    return r'quotedProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $FutureProviderElement<Event?> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<Event?> create(Ref ref) {
    final argument = this.argument as (LoomSession, String, String);
    return quoted(ref, argument.$1, argument.$2, argument.$3);
  }

  @override
  bool operator ==(Object other) {
    return other is QuotedProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$quotedHash() => r'8894f58cab5f286d26ff801a56733bbc5b52c2fb';

/// The message [id] a draft from another device replies to, as this device
/// knows it (#465): in the chat, or looked up. It has no value until it is
/// found, and may never be. The homeserver may be asked for it, so only once.

final class QuotedFamily extends $Family
    with
        $FunctionalFamilyOverride<
          FutureOr<Event?>,
          (LoomSession, String, String)
        > {
  QuotedFamily._()
    : super(
        retry: noRetry,
        name: r'quotedProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The message [id] a draft from another device replies to, as this device
  /// knows it (#465): in the chat, or looked up. It has no value until it is
  /// found, and may never be. The homeserver may be asked for it, so only once.

  QuotedProvider call(LoomSession session, String room, String id) =>
      QuotedProvider._(argument: (session, room, id), from: this);

  @override
  String toString() => r'quotedProvider';
}
