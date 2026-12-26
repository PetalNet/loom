import "dart:async";
import "dart:convert";
import "dart:typed_data";
import "dart:ui" as ui;

import "package:flutter/painting.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:hooks_riverpod/misc.dart" show FutureProviderFamily;
import "package:material_color_utilities/material_color_utilities.dart";

import "../app/theme.dart";
import "../features/media/application/media.dart";
import "../features/session/domain/session.dart";
import "../features/settings/application/control.dart";
import "../shared/provider_utils.dart";
import "small_image.dart";

/// The colour that stands out most in a mark someone chose for an account, or
/// in a bridge's own icon, as `customMark` draws it. Null when it has none, or
/// cannot be drawn.
final FutureProviderFamily<Color?, ({LoomSession session, String data})>
markColorProvider = FutureProvider.autoDispose
    .family<Color?, ({LoomSession session, String data})>((ref, mark) async {
      final (:LoomSession session, :String data) = mark;
      if (data.startsWith("symbol:")) {
        final List<String> bits = data.split(":");
        final int? argb = bits.length == 3 ? int.tryParse(bits[2]) : null;
        return argb == null ? null : Color(argb);
      }
      if (data.startsWith("emoji:")) {
        return await _standsOut(_emoji(data.substring(6)));
      }
      final Uint8List bytes;
      if (data.startsWith("image:")) {
        bytes = base64Decode(data.substring(6));
      } else if (data.startsWith(mediaMark)) {
        bytes = await ref.watch(
          mediaBytesProvider(
            session,
            data.substring(mediaMark.length),
            width: 96,
            height: 96,
          ).future,
        );
      } else {
        return null;
      }
      return await _standsOut(await _picture(SmallImage(bytes, side: _side)));
    }, retry: noRetry);

const _side = 48;

ui.Image _emoji(String emoji) {
  final text = TextPainter(
    text: TextSpan(
      text: emoji,
      style: const TextStyle(fontSize: 36, fontFamily: emojiFamily),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  final recorder = ui.PictureRecorder();
  text
    ..paint(ui.Canvas(recorder), Offset.zero)
    ..dispose();
  final ui.Picture picture = recorder.endRecording();
  try {
    return picture.toImageSync(_side, _side);
  } finally {
    picture.dispose();
  }
}

Future<ui.Image> _picture(ImageProvider provider) {
  final done = Completer<ui.Image>();
  final ImageStream stream = provider.resolve(ImageConfiguration.empty);
  late final ImageStreamListener listener;
  listener = ImageStreamListener(
    (info, _) {
      stream.removeListener(listener);
      if (!done.isCompleted) done.complete(info.image.clone());
      info.dispose();
    },
    onError: (error, stack) {
      stream.removeListener(listener);
      if (!done.isCompleted) done.completeError(error, stack);
    },
  );
  stream.addListener(listener);
  return done.future;
}

/// Takes [image] and disposes it.
Future<Color?> _standsOut(ui.Image image) async {
  final ByteData? data;
  try {
    data = await image.toByteData();
  } finally {
    image.dispose();
  }
  if (data == null) return null;
  final pixels = <int>[
    for (var i = 0; i + 3 < data.lengthInBytes; i += 4)
      if (data.getUint8(i + 3) > 200)
        0xff000000 |
            data.getUint8(i) << 16 |
            data.getUint8(i + 1) << 8 |
            data.getUint8(i + 2),
  ];
  if (pixels.isEmpty) return null;
  final QuantizerResult found = await QuantizerCelebi().quantize(pixels, 32);
  // Black, white and gray never stand out.
  final int best = Score.score(
    found.colorToCount,
    desired: 1,
    fallbackColorARGB: 0,
  ).first;
  return best == 0 ? null : Color(best);
}
