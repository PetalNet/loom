// The cards that take a media bubble's place for a shared reel, post or story
// (docs/shared-posts.md). Nothing on them asks anything of anyone but the
// chat server.
import "dart:math" as math;
import "dart:typed_data";

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        DoubleProperty,
        EnumProperty,
        FlagProperty,
        ObjectFlagProperty;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../media/application/media.dart";
import "../../media/application/viewable.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";

/// The message's picture, or a video's poster; null for a video without one.
String? posterSource(Event e) =>
    e.media?.thumbnail ?? (isVideo(e) ? null : e.media?.source);

/// A post's own shape, held between 3:4 and 1.91:1.
double postShape(MediaInfo? m) {
  final int w = m?.width ?? 0;
  final int h = m?.height ?? 0;
  return w > 0 && h > 0 ? (w / h).clamp(3 / 4, 1.91) : 1;
}

/// A clip's length as `0:14`.
String clipLength(BigInt ms) {
  final d = Duration(milliseconds: ms.toInt());
  return "${d.inMinutes}:${"${d.inSeconds % 60}".padLeft(2, "0")}";
}

/// A share's picture, from the chat server.
class SharePoster extends ConsumerWidget {
  const new(this.event, {this.fit = BoxFit.cover, super.key});
  final Event event;
  final BoxFit fit;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final ColorScheme scheme = Theme.of(c).colorScheme;
    final Widget blank = ColoredBox(color: scheme.surfaceContainerHighest);
    final String? source = posterSource(event);
    if (source == null) return blank;
    final LoomSession session = ref.watch(currentSessionProvider);
    final AsyncValue<Uint8List> bytes = ref.watch(
      mediaBytesProvider(session, source),
    );
    if (bytes.value case final data?) {
      return Image(
        image: tileImage(data),
        fit: fit,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => blank,
      );
    }
    return blank;
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<Event>("event", event))
      ..add(EnumProperty<BoxFit>("fit", fit));
  }
}

/// The card of [event]'s share. [onOpen] is given the card, to grow the
/// viewer out of it.
class ShareCard extends StatelessWidget {
  const new(
    this.event, {
    required this.maxWidth,
    required this.corners,
    required this.onOpen,
    super.key,
  });
  final Event event;

  /// The bubble column's.
  final double maxWidth;
  final BorderRadius corners;

  /// Null while a tap means something else, as on a message that failed.
  final ValueChanged<BuildContext>? onOpen;

  static const reelWidth = 225.0;
  static const postWidth = 300.0;
  static const storyWidth = 140.0;

  @override
  Widget build(BuildContext c) {
    final SharedPost share = event.share!;
    final own = event.delivery != Delivery.received;
    final ColorScheme scheme = Theme.of(c).colorScheme;
    return switch (share.kind) {
      ShareKind.reel => _reel(c),
      ShareKind.post => _post(c, share, scheme),
      ShareKind.story => _story(c, scheme, own),
      ShareKind.storyReply => _reply(c, scheme, own),
    };
  }

  /// [child] with the ripple and the tap that open it.
  Widget _tappable(String label, Widget child) => Builder(
    builder: (card) => Semantics(
      button: onOpen != null,
      label: label,
      child: ClipRRect(
        borderRadius: corners,
        child: Stack(
          children: [
            child,
            if (onOpen case final open?)
              Positioned.fill(
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(onTap: () => open(card)),
                ),
              ),
          ],
        ),
      ),
    ),
  );

  Widget _play() => const Center(
    child: DecoratedBox(
      decoration: BoxDecoration(color: Color(0x99000000), shape: BoxShape.circle),
      child: Padding(
        padding: EdgeInsets.all(8),
        child: Icon(Symbols.play_arrow_rounded, color: Colors.white, size: 32),
      ),
    ),
  );

  Widget _badge(IconData? icon, String text) => DecoratedBox(
    decoration: BoxDecoration(
      color: const Color(0x99000000),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          if (icon != null) Icon(icon, color: Colors.white, size: 14),
          Text(text, style: type(12, FontWeight.w600, Colors.white)),
        ],
      ),
    ),
  );

  Widget _reel(BuildContext c) => SizedBox(
    width: math.min(reelWidth, maxWidth),
    child: _tappable(
      "Reel",
      AspectRatio(
        aspectRatio: 9 / 16,
        child: Stack(
          fit: StackFit.expand,
          children: [
            SharePoster(event),
            // A reel the bridge did not download has only its poster.
            if (isVideo(event)) _play(),
            PositionedDirectional(
              top: 8,
              start: 8,
              child: _badge(Symbols.movie_rounded, "Reel"),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _post(BuildContext c, SharedPost share, ColorScheme scheme) =>
      SizedBox(
        width: math.min(postWidth, maxWidth),
        child: _tappable(
          "Post",
          ColoredBox(
            color: scheme.surfaceContainerHigh,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                  child: Row(
                    spacing: 6,
                    children: [
                      Icon(
                        Symbols.image_rounded,
                        size: 16,
                        color: scheme.onSurfaceVariant,
                      ),
                      Text(
                        "Post",
                        style: type(13, FontWeight.w600, scheme.onSurface),
                      ),
                    ],
                  ),
                ),
                AspectRatio(
                  aspectRatio: postShape(event.media),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      SharePoster(event),
                      if (isVideo(event)) _play(),
                      if (event.media?.durationMs case final ms?
                          when isVideo(event))
                        PositionedDirectional(
                          top: 8,
                          end: 8,
                          child: _badge(null, clipLength(ms)),
                        ),
                    ],
                  ),
                ),
                if (share.caption case final caption?)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                    child: Text(
                      caption,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: type(14, FontWeight.w400, scheme.onSurface),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );

  Widget _picture(double width) => SizedBox(
    width: width,
    child: _tappable(
      "Story",
      AspectRatio(aspectRatio: 9 / 16, child: SharePoster(event)),
    ),
  );

  Widget _story(BuildContext c, ColorScheme scheme, bool own) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: own
        ? CrossAxisAlignment.end
        : CrossAxisAlignment.start,
    spacing: 4,
    children: [
      Text(
        own ? "You sent a story" : "Sent a story",
        style: type(12, FontWeight.w500, scheme.onSurfaceVariant),
      ),
      _picture(math.min(storyWidth, maxWidth)),
    ],
  );

  Widget _reply(BuildContext c, ColorScheme scheme, bool own) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 8,
    children: [
      if (event.media != null) _picture(54),
      Flexible(
        child: Text(
          own ? "You replied to their story" : "Replied to your story",
          style: type(12, FontWeight.w500, scheme.onSurfaceVariant),
        ),
      ),
    ],
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<Event>("event", event))
      ..add(DoubleProperty("maxWidth", maxWidth))
      ..add(DiagnosticsProperty<BorderRadius>("corners", corners))
      ..add(
        ObjectFlagProperty<ValueChanged<BuildContext>>.has("onOpen", onOpen),
      )
      ..add(FlagProperty("opens", value: onOpen != null, ifTrue: "opens"));
  }
}
