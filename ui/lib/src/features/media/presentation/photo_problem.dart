import "package:flutter/foundation.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/small_image.dart";
import "../../session/domain/session.dart";
import "../application/media.dart";

/// What a full-size view shows, on black, in place of a photo it can't show.
/// One that is too large has its thumbnail, if there is one. The view keeps
/// Save beside this.
class PhotoProblem extends ConsumerWidget {
  const new({
    required this.session,
    required this.media,
    required this.error,
    super.key,
  });
  final LoomSession session;
  final MediaInfo media;
  final Object? error;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final large = error is PictureTooLarge;
    final (:String source, :int? width, :int? height) = tileSource(media);
    final Uint8List? thumbnail = large
        ? ref
              .watch(
                mediaBytesProvider(
                  session,
                  source,
                  width: width,
                  height: height,
                ),
              )
              .value
        : null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (thumbnail != null)
          Flexible(
            child: Image(
              image: tileImage(thumbnail),
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            large
                ? "Too large to show in full. Save it to open it."
                : "Could not load this photo.",
            textAlign: TextAlign.center,
            style: type(14, FontWeight.w400, Colors.white),
          ),
        ),
      ],
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(DiagnosticsProperty<MediaInfo>("media", media))
      ..add(DiagnosticsProperty<Object?>("error", error));
  }
}
