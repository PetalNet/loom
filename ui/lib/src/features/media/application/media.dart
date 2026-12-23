import "dart:async";
import "dart:collection";
import "dart:typed_data";

import "package:flutter/painting.dart";
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../../shared/http.dart";
import "../../../shared/provider_utils.dart";
import "../../session/domain/session.dart";
import "source_resolver.dart";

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
  final pool = ref.read(_mediaPoolProvider);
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
      await session.resolveMediaBytes(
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
  final load = ref.listen(
    mediaBytesProvider(session, source, width: width, height: height).future,
    (_, _) {},
  );
  final Uint8List bytes;
  try {
    bytes = await load.read();
  } finally {
    load.close();
  }
  // The same key as Image.memory's, so the photo is decoded once for both.
  final stream = MemoryImage(bytes).resolve(ImageConfiguration.empty);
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
    final pixels = await size.future;
    if (ref.mounted) ref.keepAlive();
    return pixels;
  } finally {
    stream.removeListener(listener);
  }
}

/// The preview service's card for a link, kept like [mediaBytes].
@Riverpod(retry: noRetry)
Future<LinkPreview?> linkPreview(
  Ref ref,
  LoomSession session,
  String url, {
  String? shown,
}) async {
  final preview = await session.linkPreview(
    client: ref.read(httpClientProvider),
    url: url,
    shown: shown,
  );
  if (ref.mounted) ref.cacheFor(_offScreen);
  return preview;
}
