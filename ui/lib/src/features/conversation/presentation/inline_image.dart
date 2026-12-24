// An image inside a message's HTML (#240): a custom emoji or emote from
// Element or Cinny, or a small picture set in the text. It sits in the line
// like a letter, at a size known before it loads, so the text never moves.
import "dart:convert";
import "dart:math" as math;

import "package:flutter/foundation.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_ui/material_ui.dart";

import "../../../components/small_image.dart";
import "../../media/application/media.dart";
import "../../session/domain/session.dart";
import "mention_pill.dart";

/// The most room a picture that is not an emoji takes in the text.
const _largest = Size(240, 120);

/// The `mediaBytes` source for an `<img src>`, or null unless it is a
/// complete `mxc://server/id` address: nothing else is ever fetched.
String? inlineImageSource(String? src) {
  final Uri? uri = Uri.tryParse(src?.trim() ?? "");
  if (uri == null ||
      uri.scheme != "mxc" ||
      uri.host.isEmpty ||
      uri.pathSegments.length != 1 ||
      uri.pathSegments.single.isEmpty) {
    return null;
  }
  return jsonEncode({"url": "mxc://${uri.host}/${uri.pathSegments.single}"});
}

/// The space an inline image takes in a line [line] tall. An emoji (marked
/// `data-mx-emoticon`, or sent without a size) is as tall as the line and
/// keeps its shape within reason; any other picture keeps its shape inside
/// 240 by 120, never larger than it was sent and never shorter than a line.
Size inlineImageSize({
  required double line,
  required bool emoticon,
  double? width,
  double? height,
}) {
  final bool sized = width != null && height != null && width > 0 && height > 0;
  if (!sized) return Size.square(line);
  final double shape = width / height;
  if (emoticon) return Size(line * shape.clamp(.5, 3), line);
  final double scale = math.min<double>(
    1,
    math.min(_largest.width / width, _largest.height / height),
  );
  final double h = math.max(line, height * scale);
  return Size(math.min(_largest.width, h * shape), h);
}

/// An image in a message's text. [size] is its space at text scale 1; the
/// text scales it along with the letters around it.
class InlineImageSpan extends WidgetSpan {
  new({
    required this.session,
    required this.source,
    required this.alt,
    required this.size,
    required this.fontSize,
  }) : super(
         alignment: PlaceholderAlignment.middle,
         child: InlineImage(
           session: session,
           source: source,
           alt: alt,
           size: size,
         ),
       );
  final LoomSession session;

  /// `MediaSource` JSON for `mediaBytes`.
  final String source;
  final String alt;
  final Size size;

  /// The size of the letters around it, which [size] scales with.
  final double fontSize;

  /// Its space in text drawn with [scaler], for measuring without a widget.
  PlaceholderDimensions dimensions(TextScaler scaler) => PlaceholderDimensions(
    size: size * (scaler.scale(fontSize) / fontSize),
    alignment: alignment,
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(StringProperty("source", source))
      ..add(StringProperty("alt", alt))
      ..add(DiagnosticsProperty<Size>("size", size))
      ..add(DoubleProperty("fontSize", fontSize));
  }
}

/// The space each inline image and mention pill under [span] takes, in
/// order: what a `TextPainter` measuring a message needs before it can lay
/// out. [around] is the style the message is drawn inside, which a pill's
/// name takes its typeface from.
List<PlaceholderDimensions> inlineImageDimensions(
  InlineSpan span,
  TextScaler scaler, {
  TextStyle around = const TextStyle(),
}) {
  final out = <PlaceholderDimensions>[];
  span.visitChildren((s) {
    if (s is InlineImageSpan) out.add(s.dimensions(scaler));
    if (s is MentionSpan) out.add(s.dimensions(scaler, around));
    return true;
  });
  return out;
}

/// Draws an inline image in its held space: empty while it loads, the image
/// faded in once it arrives, a faint block if it can't be fetched or read.
/// A screen reader says [alt] in each case.
class InlineImage extends ConsumerWidget {
  const new({
    required this.session,
    required this.source,
    required this.alt,
    required this.size,
    super.key,
  });
  final LoomSession session;
  final String source;
  final String alt;
  final Size size;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final AsyncValue<Uint8List> bytes = ref.watch(
      mediaBytesProvider(session, source),
    );
    final Color? ink = DefaultTextStyle.of(c).style.color;
    final missing = DecoratedBox(
      decoration: BoxDecoration(
        color: (ink ?? Theme.of(c).colorScheme.onSurface).withValues(
          alpha: .12,
        ),
        borderRadius: BorderRadius.circular(4),
      ),
    );
    final bool still = MediaQuery.disableAnimationsOf(c);
    return Semantics(
      image: true,
      label: alt.isEmpty ? null : alt,
      child: SizedBox.fromSize(
        size: size,
        child: switch (bytes) {
          AsyncData(:final value) => Image(
            image: SmallImage(
              value,
              side: (size.height * MediaQuery.devicePixelRatioOf(c) * 2).ceil(),
            ),
            fit: BoxFit.contain,
            gaplessPlayback: true,
            excludeFromSemantics: true,
            frameBuilder: (_, child, frame, sync) => sync
                ? child
                : AnimatedOpacity(
                    opacity: frame == null ? 0 : 1,
                    duration: still
                        ? Duration.zero
                        : const Duration(milliseconds: 150),
                    curve: Curves.easeOut,
                    child: child,
                  ),
            errorBuilder: (_, _, _) => missing,
          ),
          AsyncError() => missing,
          _ => null,
        },
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(StringProperty("source", source))
      ..add(StringProperty("alt", alt))
      ..add(DiagnosticsProperty<Size>("size", size));
  }
}
