// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'media.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(_mediaPool)
final _mediaPoolProvider = _MediaPoolProvider._();

final class _MediaPoolProvider extends $FunctionalProvider<_Pool, _Pool, _Pool>
    with $Provider<_Pool> {
  _MediaPoolProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'_mediaPoolProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$_mediaPoolHash();

  @$internal
  @override
  $ProviderElement<_Pool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  _Pool create(Ref ref) {
    return _mediaPool(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(_Pool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<_Pool>(value),
    );
  }
}

String _$_mediaPoolHash() => r'7412f8feae008628a1bd7e60200af00e606dfe3f';

/// A photo, thumbnail or file, shared by every widget showing it. The SDK's
/// media store (IndexedDB on web, SQLite elsewhere) keeps it across reloads;
/// this keeps the bytes only while something on screen needs them.

@ProviderFor(mediaBytes)
final mediaBytesProvider = MediaBytesFamily._();

/// A photo, thumbnail or file, shared by every widget showing it. The SDK's
/// media store (IndexedDB on web, SQLite elsewhere) keeps it across reloads;
/// this keeps the bytes only while something on screen needs them.

final class MediaBytesProvider
    extends
        $FunctionalProvider<
          AsyncValue<Uint8List>,
          Uint8List,
          FutureOr<Uint8List>
        >
    with $FutureModifier<Uint8List>, $FutureProvider<Uint8List> {
  /// A photo, thumbnail or file, shared by every widget showing it. The SDK's
  /// media store (IndexedDB on web, SQLite elsewhere) keeps it across reloads;
  /// this keeps the bytes only while something on screen needs them.
  MediaBytesProvider._({
    required MediaBytesFamily super.from,
    required (LoomSession, String, {int? width, int? height}) super.argument,
  }) : super(
         retry: noRetry,
         name: r'mediaBytesProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$mediaBytesHash();

  @override
  String toString() {
    return r'mediaBytesProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $FutureProviderElement<Uint8List> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<Uint8List> create(Ref ref) {
    final argument =
        this.argument as (LoomSession, String, {int? width, int? height});
    return mediaBytes(
      ref,
      argument.$1,
      argument.$2,
      width: argument.width,
      height: argument.height,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is MediaBytesProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$mediaBytesHash() => r'dc8661c0653a9f1d0877cc1f5c84a8f018d2456b';

/// A photo, thumbnail or file, shared by every widget showing it. The SDK's
/// media store (IndexedDB on web, SQLite elsewhere) keeps it across reloads;
/// this keeps the bytes only while something on screen needs them.

final class MediaBytesFamily extends $Family
    with
        $FunctionalFamilyOverride<
          FutureOr<Uint8List>,
          (LoomSession, String, {int? width, int? height})
        > {
  MediaBytesFamily._()
    : super(
        retry: noRetry,
        name: r'mediaBytesProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// A photo, thumbnail or file, shared by every widget showing it. The SDK's
  /// media store (IndexedDB on web, SQLite elsewhere) keeps it across reloads;
  /// this keeps the bytes only while something on screen needs them.

  MediaBytesProvider call(
    LoomSession session,
    String source, {
    int? width,
    int? height,
  }) => MediaBytesProvider._(
    argument: (session, source, width: width, height: height),
    from: this,
  );

  @override
  String toString() => r'mediaBytesProvider';
}

/// The source of this account's own photo, null when it has none. An error is
/// a question that got no answer, not an account without a photo.

@ProviderFor(ownAvatar)
final ownAvatarProvider = OwnAvatarFamily._();

/// The source of this account's own photo, null when it has none. An error is
/// a question that got no answer, not an account without a photo.

final class OwnAvatarProvider
    extends $FunctionalProvider<AsyncValue<String?>, String?, FutureOr<String?>>
    with $FutureModifier<String?>, $FutureProvider<String?> {
  /// The source of this account's own photo, null when it has none. An error is
  /// a question that got no answer, not an account without a photo.
  OwnAvatarProvider._({
    required OwnAvatarFamily super.from,
    required LoomSession super.argument,
  }) : super(
         retry: noRetry,
         name: r'ownAvatarProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$ownAvatarHash();

  @override
  String toString() {
    return r'ownAvatarProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<String?> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<String?> create(Ref ref) {
    final argument = this.argument as LoomSession;
    return ownAvatar(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is OwnAvatarProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$ownAvatarHash() => r'57f90be2ec1546b464c1db105674e11f0e31f338';

/// The source of this account's own photo, null when it has none. An error is
/// a question that got no answer, not an account without a photo.

final class OwnAvatarFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<String?>, LoomSession> {
  OwnAvatarFamily._()
    : super(
        retry: noRetry,
        name: r'ownAvatarProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The source of this account's own photo, null when it has none. An error is
  /// a question that got no answer, not an account without a photo.

  OwnAvatarProvider call(LoomSession session) =>
      OwnAvatarProvider._(argument: session, from: this);

  @override
  String toString() => r'ownAvatarProvider';
}

/// A picture for the views that show it at its full size: its bytes, that size
/// in pixels, and in how many eighths of it to decode them ([fullImage]). The
/// size is the decoder's, as senders may leave theirs out or get it wrong.
/// Throws [PictureTooLarge] for too many pixels. A few kilobytes can hold a
/// picture that takes gigabytes, and decoding that would end the app.

@ProviderFor(wholePicture)
final wholePictureProvider = WholePictureFamily._();

/// A picture for the views that show it at its full size: its bytes, that size
/// in pixels, and in how many eighths of it to decode them ([fullImage]). The
/// size is the decoder's, as senders may leave theirs out or get it wrong.
/// Throws [PictureTooLarge] for too many pixels. A few kilobytes can hold a
/// picture that takes gigabytes, and decoding that would end the app.

final class WholePictureProvider
    extends
        $FunctionalProvider<
          AsyncValue<({Uint8List bytes, int eighths, int height, int width})>,
          ({Uint8List bytes, int eighths, int height, int width}),
          FutureOr<({Uint8List bytes, int eighths, int height, int width})>
        >
    with
        $FutureModifier<
          ({Uint8List bytes, int eighths, int height, int width})
        >,
        $FutureProvider<
          ({Uint8List bytes, int eighths, int height, int width})
        > {
  /// A picture for the views that show it at its full size: its bytes, that size
  /// in pixels, and in how many eighths of it to decode them ([fullImage]). The
  /// size is the decoder's, as senders may leave theirs out or get it wrong.
  /// Throws [PictureTooLarge] for too many pixels. A few kilobytes can hold a
  /// picture that takes gigabytes, and decoding that would end the app.
  WholePictureProvider._({
    required WholePictureFamily super.from,
    required (LoomSession, String) super.argument,
  }) : super(
         retry: noRetry,
         name: r'wholePictureProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$wholePictureHash();

  @override
  String toString() {
    return r'wholePictureProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $FutureProviderElement<
    ({Uint8List bytes, int eighths, int height, int width})
  >
  $createElement($ProviderPointer pointer) => $FutureProviderElement(pointer);

  @override
  FutureOr<({Uint8List bytes, int eighths, int height, int width})> create(
    Ref ref,
  ) {
    final argument = this.argument as (LoomSession, String);
    return wholePicture(ref, argument.$1, argument.$2);
  }

  @override
  bool operator ==(Object other) {
    return other is WholePictureProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$wholePictureHash() => r'5638e67e07890bc6de8fef55f3416e85edb89911';

/// A picture for the views that show it at its full size: its bytes, that size
/// in pixels, and in how many eighths of it to decode them ([fullImage]). The
/// size is the decoder's, as senders may leave theirs out or get it wrong.
/// Throws [PictureTooLarge] for too many pixels. A few kilobytes can hold a
/// picture that takes gigabytes, and decoding that would end the app.

final class WholePictureFamily extends $Family
    with
        $FunctionalFamilyOverride<
          FutureOr<({Uint8List bytes, int eighths, int height, int width})>,
          (LoomSession, String)
        > {
  WholePictureFamily._()
    : super(
        retry: noRetry,
        name: r'wholePictureProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// A picture for the views that show it at its full size: its bytes, that size
  /// in pixels, and in how many eighths of it to decode them ([fullImage]). The
  /// size is the decoder's, as senders may leave theirs out or get it wrong.
  /// Throws [PictureTooLarge] for too many pixels. A few kilobytes can hold a
  /// picture that takes gigabytes, and decoding that would end the app.

  WholePictureProvider call(LoomSession session, String source) =>
      WholePictureProvider._(argument: (session, source), from: this);

  @override
  String toString() => r'wholePictureProvider';
}

/// The pixel size of the image [mediaBytes] loads for the same arguments, as
/// it is painted. Senders may leave their size out (iMessage always does) or
/// get it wrong. Kept once known, unlike the bytes, so a photo scrolled back
/// to has its final shape before it loads again.

@ProviderFor(mediaPixels)
final mediaPixelsProvider = MediaPixelsFamily._();

/// The pixel size of the image [mediaBytes] loads for the same arguments, as
/// it is painted. Senders may leave their size out (iMessage always does) or
/// get it wrong. Kept once known, unlike the bytes, so a photo scrolled back
/// to has its final shape before it loads again.

final class MediaPixelsProvider
    extends $FunctionalProvider<AsyncValue<Size>, Size, FutureOr<Size>>
    with $FutureModifier<Size>, $FutureProvider<Size> {
  /// The pixel size of the image [mediaBytes] loads for the same arguments, as
  /// it is painted. Senders may leave their size out (iMessage always does) or
  /// get it wrong. Kept once known, unlike the bytes, so a photo scrolled back
  /// to has its final shape before it loads again.
  MediaPixelsProvider._({
    required MediaPixelsFamily super.from,
    required (LoomSession, String, {int? width, int? height}) super.argument,
  }) : super(
         retry: noRetry,
         name: r'mediaPixelsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$mediaPixelsHash();

  @override
  String toString() {
    return r'mediaPixelsProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $FutureProviderElement<Size> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<Size> create(Ref ref) {
    final argument =
        this.argument as (LoomSession, String, {int? width, int? height});
    return mediaPixels(
      ref,
      argument.$1,
      argument.$2,
      width: argument.width,
      height: argument.height,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is MediaPixelsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$mediaPixelsHash() => r'bde78365b84bc459f062ef75217f317df7be290d';

/// The pixel size of the image [mediaBytes] loads for the same arguments, as
/// it is painted. Senders may leave their size out (iMessage always does) or
/// get it wrong. Kept once known, unlike the bytes, so a photo scrolled back
/// to has its final shape before it loads again.

final class MediaPixelsFamily extends $Family
    with
        $FunctionalFamilyOverride<
          FutureOr<Size>,
          (LoomSession, String, {int? width, int? height})
        > {
  MediaPixelsFamily._()
    : super(
        retry: noRetry,
        name: r'mediaPixelsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The pixel size of the image [mediaBytes] loads for the same arguments, as
  /// it is painted. Senders may leave their size out (iMessage always does) or
  /// get it wrong. Kept once known, unlike the bytes, so a photo scrolled back
  /// to has its final shape before it loads again.

  MediaPixelsProvider call(
    LoomSession session,
    String source, {
    int? width,
    int? height,
  }) => MediaPixelsProvider._(
    argument: (session, source, width: width, height: height),
    from: this,
  );

  @override
  String toString() => r'mediaPixelsProvider';
}

/// Null when nothing is persisted (see [cacheStorage]).

@ProviderFor(linkPreviewCache)
final linkPreviewCacheProvider = LinkPreviewCacheFamily._();

/// Null when nothing is persisted (see [cacheStorage]).

final class LinkPreviewCacheProvider
    extends
        $FunctionalProvider<
          LinkPreviewCache?,
          LinkPreviewCache?,
          LinkPreviewCache?
        >
    with $Provider<LinkPreviewCache?> {
  /// Null when nothing is persisted (see [cacheStorage]).
  LinkPreviewCacheProvider._({
    required LinkPreviewCacheFamily super.from,
    required LoomSession super.argument,
  }) : super(
         retry: null,
         name: r'linkPreviewCacheProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$linkPreviewCacheHash();

  @override
  String toString() {
    return r'linkPreviewCacheProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<LinkPreviewCache?> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  LinkPreviewCache? create(Ref ref) {
    final argument = this.argument as LoomSession;
    return linkPreviewCache(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(LinkPreviewCache? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<LinkPreviewCache?>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is LinkPreviewCacheProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$linkPreviewCacheHash() => r'f9bfbe70e646914635ae9a4e317d77217aa02e74';

/// Null when nothing is persisted (see [cacheStorage]).

final class LinkPreviewCacheFamily extends $Family
    with $FunctionalFamilyOverride<LinkPreviewCache?, LoomSession> {
  LinkPreviewCacheFamily._()
    : super(
        retry: null,
        name: r'linkPreviewCacheProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Null when nothing is persisted (see [cacheStorage]).

  LinkPreviewCacheProvider call(LoomSession session) =>
      LinkPreviewCacheProvider._(argument: session, from: this);

  @override
  String toString() => r'linkPreviewCacheProvider';
}

/// The preview service's card for a link, kept like [mediaBytes], and on the
/// device for when the service can't be reached (#463).

@ProviderFor(linkPreview)
final linkPreviewProvider = LinkPreviewFamily._();

/// The preview service's card for a link, kept like [mediaBytes], and on the
/// device for when the service can't be reached (#463).

final class LinkPreviewProvider
    extends
        $FunctionalProvider<
          AsyncValue<LinkPreview?>,
          LinkPreview?,
          FutureOr<LinkPreview?>
        >
    with $FutureModifier<LinkPreview?>, $FutureProvider<LinkPreview?> {
  /// The preview service's card for a link, kept like [mediaBytes], and on the
  /// device for when the service can't be reached (#463).
  LinkPreviewProvider._({
    required LinkPreviewFamily super.from,
    required (LoomSession, String, {String? shown}) super.argument,
  }) : super(
         retry: noRetry,
         name: r'linkPreviewProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$linkPreviewHash();

  @override
  String toString() {
    return r'linkPreviewProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $FutureProviderElement<LinkPreview?> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<LinkPreview?> create(Ref ref) {
    final argument = this.argument as (LoomSession, String, {String? shown});
    return linkPreview(ref, argument.$1, argument.$2, shown: argument.shown);
  }

  @override
  bool operator ==(Object other) {
    return other is LinkPreviewProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$linkPreviewHash() => r'addfcc44f720a3b7224f3e13ed3e5b7ffdb34d8e';

/// The preview service's card for a link, kept like [mediaBytes], and on the
/// device for when the service can't be reached (#463).

final class LinkPreviewFamily extends $Family
    with
        $FunctionalFamilyOverride<
          FutureOr<LinkPreview?>,
          (LoomSession, String, {String? shown})
        > {
  LinkPreviewFamily._()
    : super(
        retry: noRetry,
        name: r'linkPreviewProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The preview service's card for a link, kept like [mediaBytes], and on the
  /// device for when the service can't be reached (#463).

  LinkPreviewProvider call(LoomSession session, String url, {String? shown}) =>
      LinkPreviewProvider._(argument: (session, url, shown: shown), from: this);

  @override
  String toString() => r'linkPreviewProvider';
}
