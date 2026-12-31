import "dart:async";
import "dart:collection";
import "dart:typed_data";

import "package:clock/clock.dart";
import "package:flutter/painting.dart";
import "package:hooks_riverpod/experimental/persist.dart" show Storage;
import "package:hooks_riverpod/hooks_riverpod.dart" show ProviderSubscription;
import "package:http/http.dart" show Client;
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../../components/small_image.dart";
import "../../../shared/http.dart";
import "../../../shared/provider_utils.dart";
import "../../../shared/storage.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../data/link_preview_cache.dart";

part "media.g.dart";

/// How long media and link previews stay after they leave the screen.
const _offScreen = Duration(seconds: 30);

/// At most this many media loads at once; the rest wait their turn, and a
/// row scrolled away before its turn never asks at all. Enough for a full
/// desktop screen of inbox faces and an open chat, so images on screen never
/// wait for each other: a smaller pool lets them in by turns, each a whole
/// homeserver round trip (about 2 s on Beeper) after the last.
const _loadsAtOnce = 48;

final class _Pool {
  int running = 0;
  final waiting = Queue<Completer<void>>();
}

@Riverpod(keepAlive: true)
_Pool _mediaPool(Ref ref) => _Pool();

/// A photo, thumbnail or file, shared by every widget showing it. The SDK's
/// media store (IndexedDB on web, SQLite elsewhere) keeps it across reloads;
/// this keeps the bytes only while something on screen needs them.
@Riverpod(retry: noRetry)
Future<Uint8List> mediaBytes(
  Ref ref,
  LoomSession session,
  String source, {
  int? width,
  int? height,
}) async {
  final _Pool pool = ref.read(_mediaPoolProvider);
  if (pool.running >= _loadsAtOnce) {
    final turn = Completer<void>();
    pool.waiting.add(turn);
    await turn.future;
  } else {
    pool.running++;
  }
  void Function()? stopCancelling;
  try {
    // Scrolled away while waiting: free the turn without downloading.
    if (!ref.mounted) throw StateError("media no longer shown");
    final cancellation = Completer<void>();
    stopCancelling = ref.onDispose(cancellation.complete);
    final bytes = Uint8List.fromList(
      await session.mediaBytes(
        source: source,
        width: width,
        height: height,
        cancellation: cancellation,
      ),
    );
    if (ref.mounted) ref.cacheFor(_offScreen);
    return bytes;
  } finally {
    stopCancelling?.call();
    if (pool.waiting.isEmpty) {
      pool.running--;
    } else {
      // Hand the slot straight to the waiter; newcomers must not take it.
      pool.waiting.removeFirst().complete();
    }
  }
}

/// The source of this account's own photo, null when it has none. An error is
/// a question that got no answer, not an account without a photo.
@Riverpod(retry: noRetry)
Future<String?> ownAvatar(Ref ref, LoomSession session) {
  ref.retainSession(session);
  return session.ownAvatar();
}

/// A photo, video poster or sticker as a chat's tile shows it: enough pixels
/// for the largest tile on the sharpest screen.
SmallImage tileImage(Uint8List bytes) =>
    SmallImage(bytes, side: 1200, most: tilePixels);

/// What a tile downloads: the thumbnail, else the photo itself. The box is not
/// square, so the server scales the photo down instead of cropping it.
({String source, int? width, int? height}) tileSource(MediaInfo m) =>
    switch (m.thumbnail) {
      final String thumbnail? => (source: thumbnail, width: null, height: null),
      null => (source: m.source, width: 1200, height: 900),
    };

/// Whether a tile failed because the server made no thumbnail and the original
/// is more than the core takes in its place (`check_whole_file`). Asking again
/// gets the same answer, but the full-size view, which loads the original
/// itself, may well show it.
bool lacksThumbnail(Object? error) =>
    error.toString().contains("in place of a thumbnail");

/// A picture for the views that show it at its full size: its bytes, that size
/// in pixels, and in how many eighths of it to decode them ([fullImage]). The
/// size is the decoder's, as senders may leave theirs out or get it wrong.
/// Throws [PictureTooLarge] for too many pixels. A few kilobytes can hold a
/// picture that takes gigabytes, and decoding that would end the app.
@Riverpod(retry: noRetry)
Future<({Uint8List bytes, int eighths, int width, int height})> wholePicture(
  Ref ref,
  LoomSession session,
  String source,
) async {
  final Uint8List bytes = await ref.watch(
    mediaBytesProvider(session, source).future,
  );
  final (:int eighths, :int width, :int height) = await fullView(bytes);
  return (bytes: bytes, eighths: eighths, width: width, height: height);
}

Future<Size> _tilePixels(Uint8List bytes) async {
  // Fallback for formats whose header could not be read directly.
  final ImageStream stream = tileImage(bytes).resolve(ImageConfiguration.empty);
  final size = Completer<Size>();
  final listener = ImageStreamListener(
    (image, _) {
      if (!size.isCompleted) {
        size.complete(
          Size(image.image.width.toDouble(), image.image.height.toDouble()),
        );
      }
      image.dispose();
    },
    onError: (e, s) {
      if (!size.isCompleted) size.completeError(e, s);
    },
  );
  stream.addListener(listener);
  try {
    return await size.future;
  } finally {
    stream.removeListener(listener);
  }
}

/// The pixel size of the image [mediaBytes] loads for the same arguments, as
/// it is painted. Senders may leave their size out (iMessage always does) or
/// get it wrong. Kept once known, unlike the bytes, so a photo scrolled back
/// to has its final shape before it loads again.
@Riverpod(retry: noRetry)
Future<Size> mediaPixels(
  Ref ref,
  LoomSession session,
  String source, {
  int? width,
  int? height,
}) async {
  // Closed after the load, so keeping the size does not keep the bytes.
  final ProviderSubscription<Future<Uint8List>> load = ref.listen(
    mediaBytesProvider(session, source, width: width, height: height).future,
    (_, _) {},
  );
  final Uint8List bytes;
  try {
    bytes = await load.read();
  } finally {
    load.close();
  }
  // Read dimensions from the image header without decoding a full bitmap;
  // fall back to tile decoding only if an exotic format cannot be described.
  Size? pixels;
  try {
    final (int w, int h) = await pictureSize(bytes);
    if (w > 0 && h > 0) pixels = Size(w.toDouble(), h.toDouble());
  } on Object {
    // Handled by the fallback below.
  }
  pixels ??= await _tilePixels(bytes);
  if (ref.mounted) ref.keepAlive();
  return pixels;
}

/// Null when nothing is persisted (see [cacheStorage]).
@riverpod
LinkPreviewCache? linkPreviewCache(Ref ref, LoomSession session) {
  ref.retainSession(session);
  return switch (ref.watch(cacheStorageProvider)) {
    final Storage<String, String> storage? => LinkPreviewCache(
      storage,
      session.userId(),
    ),
    null => null,
  };
}

/// How long a preview on the device is shown without asking again.
const _freshPreview = Duration(days: 1);

/// The preview service's card for a link, kept like [mediaBytes], and on the
/// device for when the service can't be reached (#463).
@Riverpod(retry: noRetry)
Future<LinkPreview?> linkPreview(
  Ref ref,
  LoomSession session,
  String url, {
  String? shown,
}) async {
  final LinkPreviewCache? cache = ref.watch(linkPreviewCacheProvider(session));
  final Client client = ref.read(httpClientProvider);
  final ({DateTime at, LinkPreview preview})? kept = await cache?.read(
    url,
    shown,
  );
  final LinkPreview? preview;
  if (kept != null && clock.now().difference(kept.at) < _freshPreview) {
    preview = kept.preview;
  } else {
    final Future<LinkPreview?> fetch = session.linkPreview(
      client: client,
      url: url,
      shown: shown,
    );
    if (kept == null) {
      preview = await fetch;
      if (ref.mounted) unawaited(cache?.write(url, shown, preview));
    } else {
      LinkPreview? fetched;
      try {
        // A connection that hangs shouldn't hold back what is here.
        fetched = await fetch.timeout(const Duration(seconds: 5));
        if (ref.mounted) unawaited(cache?.write(url, shown, fetched));
      } on Object {
        fetched = kept.preview;
      }
      preview = fetched;
    }
  }
  if (ref.mounted) ref.cacheFor(_offScreen);
  return preview;
}
