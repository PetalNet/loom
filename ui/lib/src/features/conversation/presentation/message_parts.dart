// Pieces inside and under a conversation bubble: media, the quoted reply and
// the delivery line from the locked message-states mock (msgstates2).
import "dart:async";
import "dart:math" as math;

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        DoubleProperty,
        FlagProperty,
        IterableProperty,
        ObjectFlagProperty,
        StringProperty,
        TargetPlatform,
        defaultTargetPlatform,
        kIsWeb;
import "package:flutter/gestures.dart";
import "package:flutter/services.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/preview_label.dart";
import "../../../components/small_image.dart";
import "../../../shared/native_image.dart";
import "../../media/application/media.dart";
import "../../media/data/caf.dart";
import "../../media/presentation/audio_player.dart";
import "../../media/presentation/waveform.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../../transcripts/application/transcripts.dart";
import "../../transcripts/presentation/voice_text.dart";
import "body_text.dart";
import "message_arrival.dart";

/// Names a voice note on this device, apart from any other login's.
String _noteId(LoomSession session, MediaInfo media) =>
    "${session.userId()}\n${media.source}";

/// An image or video poster from the timeline, downloaded (and decrypted) by
/// the core. Audio gets an inline player.
class MediaView extends HookConsumerWidget {
  const new({
    required this.media,
    this.onOpen,
    this.corners = BorderRadius.zero,
    this.audio = false,
    this.sticker = false,
    this.label,
    this.own = false,
    this.grid = false,
    this.cell,
    super.key,
  });
  final MediaInfo media;
  final bool audio;

  /// A cell of a photo grid: the picture is cropped to fill whatever cell it
  /// is given, with no hairline, and a video shows its length in the corner
  /// in place of the play mark over its middle.
  final bool grid;

  /// Set for a photo in a stack (#399) or over its caption: it fills
  /// exactly this, cropped to cover, and leaves the rounding and hairline to
  /// what it is in.
  final Size? cell;

  /// An `m.sticker`: its bare image, small, with no frame and nothing to
  /// open. Bridges often leave out its type and size.
  final bool sticker;

  /// What a screen reader says for the picture, such as a sticker's alt text.
  final String? label;

  /// In a sent bubble.
  final bool own;

  /// A tile's own, which in the timeline are its message's grouped corners.
  final BorderRadius corners;

  /// Opens the lightbox. Without it a tap does nothing.
  final VoidCallback? onOpen;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<MediaInfo>("media", media))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onOpen", onOpen))
      ..add(DiagnosticsProperty<bool>("audio", audio))
      ..add(DiagnosticsProperty<bool>("sticker", sticker))
      ..add(StringProperty("label", label))
      ..add(DiagnosticsProperty<bool>("own", own))
      ..add(DiagnosticsProperty<bool>("grid", grid))
      ..add(DiagnosticsProperty<BorderRadius>("corners", corners))
      ..add(DiagnosticsProperty<Size?>("cell", cell));
  }

  /// A video's length as a grid tile shows it: "1:15", "1:02:03".
  static String length(Duration d) {
    final String s = (d.inSeconds % 60).toString().padLeft(2, "0");
    if (d.inHours == 0) return "${d.inMinutes}:$s";
    final String m = (d.inMinutes % 60).toString().padLeft(2, "0");
    return "${d.inHours}:$m:$s";
  }

  static bool _hasPicture(MediaInfo m) =>
      (m.mimetype ?? "").startsWith("image/") || m.thumbnail != null;

  /// Images and video posters stand alone as rounded tiles, not in bubbles.
  static bool isTile(MediaInfo m) =>
      (m.mimetype ?? "").startsWith("image/") ||
      (m.mimetype ?? "").startsWith("video/") ||
      m.thumbnail != null;

  /// The widest a tile or a stack of them gets, [most] at best.
  static double tileWidth(BuildContext c, {double most = 360}) =>
      math.min<double>(most, MediaQuery.sizeOf(c).width * .72);

  static MediaPixelsProvider _pixels(LoomSession session, MediaInfo m) {
    final (:String source, :int? width, :int? height) = tileSource(m);
    return mediaPixelsProvider(session, source, width: width, height: height);
  }

  /// The tile's size: at most [tileWidth] and 360 dp tall, in the shape
  /// of the picture itself. Until that has loaded, the sender's info.w/h
  /// stands in, so the placeholder usually has the final size already. Only a
  /// picture beyond 1:3 or 4:1 is cropped, to keep a tile that can be tapped.
  static Size tileSize(
    BuildContext c,
    WidgetRef ref,
    MediaInfo m, {
    double most = 360,
  }) {
    final double maxW = tileWidth(c, most: most);
    final Size? pixels = _hasPicture(m)
        ? ref.watch(_pixels(ref.watch(currentSessionProvider), m)).value
        : null;
    final double aspect = switch ((m.width, m.height)) {
      _ when pixels != null => pixels.aspectRatio,
      (final int w?, final int h?) when w > 0 && h > 0 => w / h,
      _ => 4 / 3,
    }.clamp(1 / 3, 4.0);
    var w = maxW;
    double h = w / aspect;
    if (h > 360) {
      h = 360;
      w = h * aspect;
    }
    return Size(w, h);
  }

  /// A sticker fits a 160 dp square, keeping its shape; square if the
  /// sender gave no size.
  static Size stickerSize(MediaInfo m) => switch ((m.width, m.height)) {
    (final int w?, final int h?) when w > 0 && h > 0 =>
      w >= h
          ? Size(160, math.max(40, 160 * h / w))
          : Size(math.max(40, 160 * w / h), 160),
    _ => const Size.square(160),
  };

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    // A photo that arrives while its chat is open can fail its first
    // download; retry after 2, 4 and 8 s, then on a tap, instead of
    // keeping the broken tile until the chat is reopened.
    final ValueNotifier<int> attempt = useState(0);
    final bool visual = sticker || _hasPicture(media);
    final (:String source, :int? width, :int? height) = tileSource(media);
    final MediaBytesProvider photo = mediaBytesProvider(
      session,
      source,
      width: width,
      height: height,
    );
    final AsyncValue<Uint8List>? data = visual ? ref.watch(photo) : null;
    void retry() {
      attempt.value++;
      ref
        ..invalidate(photo)
        ..invalidate(_pixels(session, media));
    }

    // Not while a retry is loading: it keeps the error it replaces.
    final bool failed = data != null && data.hasError && !data.isLoading;
    // No thumbnail to be had: only opening the original can show it.
    final bool opens = failed && !sticker && lacksThumbnail(data.error);
    useEffect(() {
      if (!failed || opens) return null;
      debugPrint(
        "Media download failed (try ${attempt.value + 1}): ${data.error}",
      );
      if (attempt.value >= 3) return null;
      final timer = Timer(Duration(seconds: 2 << attempt.value), retry);
      return timer.cancel;
      // Runs when a load fails, not on every new AsyncValue; retry is a new
      // closure every build.
      // ignore_keys: data, retry
    }, [failed, opens, attempt.value]);
    // Split up once, not on every build of the player.
    final List<double>? bars = useMemoized(() => barsFromHex(media.waveform), [
      media.waveform,
    ]);
    if (!sticker && (audio || (media.mimetype ?? "").startsWith("audio/"))) {
      return AudioPlayerTile(
        key: ValueKey((session, media.source)),
        load: () async {
          final bytes = Uint8List.fromList(
            await session.mediaBytes(source: media.source),
          );
          // Apple's own players open these files as they are.
          return !kIsWeb && defaultTargetPlatform == TargetPlatform.android
              ? oggFromCaf(bytes)
              : bytes;
        },
        mime: media.mimetype ?? "audio/mp4",
        durationMs: media.durationMs?.toInt(),
        bars: bars,
        own: own,
        text: ref.watch(transcriptsProvider) == null
            ? null
            : ({
                required position,
                required link,
                required load,
                required playing,
                required onSeek,
              }) => VoiceText(
                id: _noteId(session, media),
                load: load,
                durationMs: media.durationMs?.toInt(),
                position: position,
                link: link,
                playing: playing,
                onSeek: onSeek,
                own: own,
              ),
      );
    }
    final bool video = (media.mimetype ?? "").startsWith("video/");
    // A tonal block, at the final size when the sender gave the right one.
    final Color blank = Theme.of(c).colorScheme.surfaceContainerHigh;
    // The block stays until the picture is decoded, then the two crossfade
    // as the tile eases to its shape. One already decoded shows at once.
    Widget picture(Uint8List data) => Image(
      image: tileImage(data),
      fit: BoxFit.cover,
      // A photo that can't be shown here can still be opened.
      errorBuilder: (_, _, _) => ColoredBox(
        color: blank,
        child: const Center(child: Icon(Symbols.image_rounded, size: 32)),
      ),
      gaplessPlayback: true,
      frameBuilder: (c, child, frame, sync) => sync
          ? child
          : TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: frame == null ? 0 : 1),
              duration: MediaQuery.disableAnimationsOf(c)
                  ? Duration.zero
                  : arrivalMotion,
              builder: (_, shown, child) => ColoredBox(
                // It leaves in the second half, under a picture that mostly
                // covers it, so what is behind the tile never flashes.
                color: blank.withValues(alpha: math.min(1, 2 - 2 * shown)),
                child: Opacity(opacity: shown, child: child),
              ),
              child: child,
            ),
    );
    final Widget content = switch (data) {
      _ when !visual => GestureDetector(
        onTap: onOpen,
        child: ColoredBox(
          color: Colors.black,
          child: grid
              ? null
              : const Center(
                  child: Icon(
                    Symbols.play_arrow_rounded,
                    color: Colors.white,
                    size: 44,
                  ),
                ),
        ),
      ),
      // Nothing to tap: a sticker has no full-size view, and its time
      // comes from the sideways swipe like any message's (#400).
      AsyncData(value: final data) when sticker => Image(
        image: tileImage(data),
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
        fit: BoxFit.contain,
        semanticLabel: label,
        gaplessPlayback: true,
      ),
      AsyncData(value: final data) => GestureDetector(
        onTap: onOpen,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Videos show their poster with a play mark, and keep the
            // message menu: the browser's would save the poster.
            if (video) ...[
              picture(data),
              if (!grid)
                Center(
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: const BoxDecoration(
                      color: Color(0x99000000),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Symbols.play_arrow_rounded,
                      color: Colors.white,
                      size: 28,
                    ),
                  ),
                ),
            ] else
              NativeImage(bytes: data, child: picture(data)),
          ],
        ),
      ),
      _ when failed => GestureDetector(
        onTap: opens ? onOpen : retry,
        child: ColoredBox(
          color: blank,
          child: Center(
            child: opens
                ? const Icon(Symbols.image_rounded, size: 32)
                : const Icon(Symbols.broken_image_rounded),
          ),
        ),
      ),
      // Nothing behind a sticker: it is a cut-out, and its space is
      // already held.
      _ when sticker => const SizedBox.expand(),
      _ => ColoredBox(color: blank),
    };
    if (grid) {
      return ClipRRect(
        borderRadius: corners,
        child: Stack(
          fit: StackFit.expand,
          children: [
            content,
            if (video)
              Positioned(
                top: 6,
                right: 6,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0x99000000),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(7, 2, 3, 2),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (media.durationMs case final ms?)
                          Text(
                            length(Duration(milliseconds: ms.toInt())),
                            style: type(
                              11.5,
                              FontWeight.w600,
                              Colors.white,
                            ).merge(figures),
                          ),
                        const Icon(
                          Symbols.play_arrow_rounded,
                          color: Colors.white,
                          size: 18,
                          fill: 1,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    }
    Widget sized(Size size, Widget? child) => SizedBox(
      width: size.width,
      child: AspectRatio(aspectRatio: size.aspectRatio, child: child),
    );
    if (sticker) return sized(stickerSize(media), content);
    if (cell case final cell?) return sized(cell, content);
    // A hairline on the tile's own shape, so a near-black photo in dark mode
    // or a near-white one in light still reads as a photo (Eli 12-08), while
    // photos stay rounded media, not bubble wrapped (Parker 12-04).
    return ClipRRect(
      borderRadius: corners,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: Border.all(color: Theme.of(c).colorScheme.outlineVariant),
          borderRadius: corners,
        ),
        child: TileSizeBuilder(
          media: media,
          builder: (_, size, child) => sized(size, child),
          child: content,
        ),
      ),
    );
  }
}

/// Builds with [MediaView.tileSize], and eases to the picture's own shape
/// when it loads with another one than the sender gave, over the same motion
/// as an arriving message, so the messages above glide. A tile first built
/// with its shape known, and reduced motion, show it at once.
class TileSizeBuilder extends ConsumerWidget {
  const new({
    required this.media,
    required this.builder,
    required this.child,
    this.most = 360,
    super.key,
  });
  final MediaInfo media;

  /// The widest it gets, where the window has room.
  final double most;
  final ValueWidgetBuilder<Size> builder;
  final Widget child;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<MediaInfo>("media", media))
      ..add(
        ObjectFlagProperty<ValueWidgetBuilder<Size>>.has("builder", builder),
      )
      ..add(DoubleProperty("most", most));
  }

  @override
  Widget build(BuildContext c, WidgetRef ref) => TweenAnimationBuilder<Size?>(
    tween: SizeTween(end: MediaView.tileSize(c, ref, media, most: most)),
    duration: MediaQuery.disableAnimationsOf(c) ? Duration.zero : arrivalMotion,
    curve: Easing.standard,
    builder: (c, size, child) => builder(c, size!, child),
    child: child,
  );
}

/// The original's photo or video poster in a reply: a rounded square
/// thumbnail, or [fallback] while it loads, if it cannot, or for a file.
class QuoteThumb extends HookConsumerWidget {
  const new({
    required this.media,
    this.size = 40,
    this.fallback = const SizedBox.shrink(),
    super.key,
  });
  final MediaInfo media;
  final double size;
  final Widget fallback;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<MediaInfo>("media", media))
      ..add(DoubleProperty("size", size));
  }

  /// What the quote says instead of the original's text: its caption, else
  /// what it is, else (a file with a thumbnail) its name.
  static String label(MediaInfo m) => mediaPreview(m).text;

  static IconData icon(MediaInfo m) =>
      mediaPreview(m).icon ?? Symbols.attach_file_rounded;

  static bool shows(MediaInfo m) =>
      (m.mimetype ?? "").startsWith("image/") || m.thumbnail != null;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final int px = (size * MediaQuery.devicePixelRatioOf(c)).ceil();
    final AsyncValue<Uint8List>? bytes = shows(media)
        ? ref.watch(
            mediaBytesProvider(
              session,
              media.thumbnail ?? media.source,
              width: px,
              height: px,
            ),
          )
        : null;
    // A pinch zoom changes the pixel ratio and so the size to decode: keep
    // the last thumbnail up while the new one loads, or the quote shrinks
    // to its fallback and the chat jumps under the pinch.
    final String src = media.thumbnail ?? media.source;
    final ObjectRef<(Object, Uint8List)?> last = useRef<(Object, Uint8List)?>(
      null,
    );
    if (bytes?.value case final data?) last.value = (src, data);
    return switch (last.value) {
      (final Object s, final Uint8List data)
          when s == src && bytes is! AsyncError =>
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image(
            image: SmallImage(data, side: px),
            width: size,
            height: size,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => fallback,
          ),
        ),
      _ => fallback,
    };
  }
}

/// The replied-to message as Beeper places it (Parker 12-08): a pill above
/// the reply on its sender's side, up to two lines, with their [name] over
/// it in their [hue] unless it was yours. It wears threads4's root ghost
/// style: a thin outline and on-surface-variant text.
class ReplyQuoteView extends StatelessWidget {
  const new({required this.quote, this.name, this.hue, this.onTap, super.key});
  final ReplyQuote quote;

  /// Who wrote the original; null when you did.
  final String? name;
  final Color? hue;
  final VoidCallback? onTap;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<ReplyQuote>("quote", quote))
      ..add(StringProperty("name", name))
      ..add(ColorProperty("hue", hue))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onTap", onTap));
  }

  @override
  Widget build(BuildContext c) {
    final ColorScheme cs = Theme.of(c).colorScheme;
    final PreviewPresentation preview = quotePreview(
      quote,
      (body) => previewOf(plain(body)),
    );
    final bool hasThumb = quote.media != null && QuoteThumb.shows(quote.media!);
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (name case final who?)
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(14, 0, 14, 3),
              child: Text(
                who,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: type(12.5, FontWeight.w500, hue),
              ),
            ),
          Container(
            padding: const EdgeInsetsDirectional.fromSTEB(14, 7, 6, 7),
            decoration: BoxDecoration(
              border: Border.all(color: cs.outline),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [
                if (!hasThumb && preview.icon != null)
                  Icon(preview.icon, size: 16, color: cs.onSurfaceVariant),
                Flexible(
                  child: Padding(
                    padding: const EdgeInsetsDirectional.only(end: 8),
                    child: Text(
                      preview.text,
                      style: type(14, FontWeight.w400, cs.onSurfaceVariant),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                if (hasThumb)
                  QuoteThumb(
                    media: quote.media!,
                    fallback: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(
                        QuoteThumb.icon(quote.media!),
                        size: 20,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Swipe to reply (swipe.png, selfreply.png): theirs slide right, yours
/// left; a 44 dp outlined circle with the reply arrow fades in beside the
/// bubble and fills with a haptic tick at the 56 dp threshold, where the
/// swipe stops. Release past it replies; the bubble snaps back in 180 ms
/// on M3's emphasized-decelerate curve, with no overshoot (Eli 12-09). Touch
/// drags it; a mouse drag never does (it selects text, and mice reply from
/// the hover actions). On desktop a sideways trackpad or Shift+wheel scroll
/// pulls it the same way and lets go when the fingers lift: when three
/// deltas in a row shrink into the trackpad's momentum, whose tail is
/// ignored, or after 80 ms without one (Eli 12-03, 12-09). In a channel
/// every message goes left, theirs too, as a drag right leaves it (#466).
class SwipeToReply extends HookWidget {
  const new({
    required this.own,
    required this.onReply,
    required this.child,
    this.channel = false,
    super.key,
  });
  final bool own;

  /// In a channel, where the pull is away from the drag that leaves it.
  final bool channel;

  /// Null where the network carries no replies (#402): nothing pulls.
  final VoidCallback? onReply;
  final Widget child;

  static const threshold = 56.0;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<bool>("own", own))
      ..add(DiagnosticsProperty<bool>("channel", channel))
      ..add(ObjectFlagProperty<VoidCallback>.has("onReply", onReply));
  }

  @override
  Widget build(BuildContext c) {
    final AnimationController back = useAnimationController(
      duration: const Duration(milliseconds: 180),
    );
    final VoidCallback? onReply = this.onReply;
    final ValueNotifier<double> dx = useState<double>(0);
    final ObjectRef<double> from = useRef<double>(0);
    useEffect(() {
      void tick() =>
          dx.value = from.value * (1 - easeEnter.transform(back.value));
      back.addListener(tick);
      return () => back.removeListener(tick);
    }, const []);
    final bool leftward = channel
        ? Directionality.of(c) == TextDirection.ltr
        : own;
    final sign = leftward ? -1.0 : 1.0;
    final double pulled = (dx.value * sign).clamp(0.0, threshold);
    final bool armed = pulled >= threshold;
    final ColorScheme s = Theme.of(c).colorScheme;
    void pull(double by) {
      final bool was = (dx.value * sign) >= threshold;
      dx.value = ((dx.value + by) * sign).clamp(0.0, threshold) * sign;
      if (!was && (dx.value * sign) >= threshold) {
        unawaited(HapticFeedback.selectionClick());
      }
    }

    void release() {
      if ((dx.value * sign) >= threshold) onReply?.call();
      if (dx.value == 0) return;
      if (MediaQuery.disableAnimationsOf(c)) {
        dx.value = 0;
        return;
      }
      from.value = dx.value;
      back.forward(from: 0);
    }

    final ObjectRef<Timer?> scrollEnd = useRef<Timer?>(null);
    // The last sideways delta, how many shrank in a row, and whether this
    // scroll has let go and only its momentum is still arriving.
    final ObjectRef<double> lastDx = useRef<double>(0);
    final ObjectRef<int> shrinking = useRef(0);
    final ObjectRef<bool> coasting = useRef(false);
    useEffect(
      () =>
          () => scrollEnd.value?.cancel(),
      const [],
    );
    return Listener(
      onPointerSignal: (e) {
        if (onReply == null || e is! PointerScrollEvent) return;
        final Offset d = e.scrollDelta;
        // Only a clearly sideways scroll; vertical scrolling stays the list's.
        if (d.dx.abs() <= 2 * d.dy.abs() || d.dx == 0) return;
        GestureBinding.instance.pointerSignalResolver.register(e, (_) {
          scrollEnd.value?.cancel();
          scrollEnd.value = Timer(const Duration(milliseconds: 80), () {
            coasting.value = false;
            lastDx.value = 0;
            shrinking.value = 0;
            release();
          });
          if (coasting.value) return;
          // Momentum: three deltas in a row, each smaller than the last.
          // A slowing finger rarely does that; the fingers are up.
          shrinking.value = d.dx.abs() < lastDx.value.abs() * .9
              ? shrinking.value + 1
              : 0;
          lastDx.value = d.dx;
          if (shrinking.value >= 3 && dx.value != 0) {
            coasting.value = true;
            release();
            return;
          }
          back.stop();
          // The content follows the fingers, against the scroll delta.
          pull(-d.dx);
        });
      },
      child: RawGestureDetector(
        gestures: {
          if (onReply != null)
            _ReplyDrag: GestureRecognizerFactoryWithHandlers<_ReplyDrag>(
              _ReplyDrag.new,
              (drag) {
                drag
                  .._sign = sign
                  ..gestureSettings = MediaQuery.gestureSettingsOf(c)
                  ..supportedDevices = const {
                    PointerDeviceKind.touch,
                    PointerDeviceKind.stylus,
                    PointerDeviceKind.invertedStylus,
                  }
                  ..onlyAcceptDragOnThreshold = true
                  ..onStart = (_) {
                    back.stop();
                  }
                  ..onUpdate = (d) {
                    pull(d.delta.dx);
                  }
                  ..onEnd = (_) {
                    release();
                  };
              },
            ),
        },
        child: Stack(
          clipBehavior: Clip.none,
          alignment: own ? Alignment.centerRight : Alignment.centerLeft,
          children: [
            if (pulled > 4)
              Positioned(
                left: leftward ? null : 0,
                right: leftward ? 0 : null,
                width: pulled,
                child: Opacity(
                  opacity: (pulled / threshold).clamp(0.0, 1.0),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: armed ? s.secondaryContainer : null,
                        border: Border.all(color: s.outlineVariant, width: 1.5),
                      ),
                      child: Icon(
                        Icons.reply_rounded,
                        size: 24,
                        color: armed
                            ? s.onSecondaryContainer
                            : s.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
            Transform.translate(offset: Offset(dx.value, 0), child: child),
          ],
        ),
      ),
    );
  }
}

class _ReplyDrag extends HorizontalDragGestureRecognizer {
  late double _sign;

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind kind,
    double? slop,
  ) {
    if (!super.hasSufficientGlobalDistanceToAccept(kind, slop)) return false;
    if (globalDistanceMoved * _sign > 0) return true;
    resolve(GestureDisposition.rejected);
    return false;
  }
}

/// The side of the chat a reply line runs along.
enum LineSide { start, end }

/// Where a reply line enters a row from the one right above (`into`), its
/// original or another reply to that, and where one leaves it for the row
/// right below (`onward`). Null for no line. It takes a `loop` at the last
/// message from one side before the other side's, when the line runs across
/// from it.
typedef ReplyLine = ({LineSide? into, LineSide? onward, bool loop});

/// A row of the chat with its reply line. In a group the line runs in the
/// face column ([gutter]), in a 1:1 chat in the space beside the bubbles. It
/// turns in to the middle of a bubble or quote across from it, and stops just
/// short of what is in its way: a face, or a bubble on its own side. It comes
/// from the row above (`into`) or from this row's own quote, and leaves for
/// the row right below (`onward`). It runs straight by a bubble it does both
/// at, or loops once toward it (`loop`).
class ThreadLine extends HookWidget {
  const new({
    required this.line,
    required this.own,
    required this.quotesOwn,
    required this.gutter,
    required this.gap,
    required this.buildRow,
    this.quote,
    super.key,
  });
  final ReplyLine line;

  /// Whether this row's message is yours.
  final bool own;

  /// Whether [quote] is of a message of yours.
  final bool quotesOwn;

  /// The quote in this row, where a line can start: its face when it has one
  /// in the face column.
  final GlobalKey? quote;

  /// Whether the chat has a face column, as groups do.
  final bool gutter;

  /// The space above this row, which the line has to bridge.
  final double gap;

  /// Builds the row, with a key for its bubble and one for its sender's face.
  final Widget Function(Key bubble, Key face) buildRow;

  /// The line's distance from the edge it runs along: the middle of the face
  /// column when there is one.
  static double x({required bool gutter}) => gutter ? 14 : 18;

  /// How far in from that edge things have to be, to be clear of the line.
  static double clear({required bool gutter}) => x(gutter: gutter) + 12;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<ReplyLine>("line", line))
      ..add(DiagnosticsProperty<bool>("own", own))
      ..add(DiagnosticsProperty<bool>("quotesOwn", quotesOwn))
      ..add(DiagnosticsProperty<GlobalKey?>("quote", quote))
      ..add(DiagnosticsProperty<bool>("gutter", gutter))
      ..add(DoubleProperty("gap", gap))
      ..add(
        ObjectFlagProperty<Widget Function(Key, Key)>.has("buildRow", buildRow),
      );
  }

  @override
  Widget build(BuildContext c) {
    final GlobalKey bubble = useMemoized(GlobalKey.new);
    final GlobalKey face = useMemoized(GlobalKey.new);
    final Rect? Function(GlobalKey?) place = useMemoized(
      () =>
          (key) => _placeIn(c, key),
    );
    final ColorScheme scheme = Theme.of(c).colorScheme;
    return CustomPaint(
      painter: line.into == null && line.onward == null && quote == null
          ? null
          : _ThreadPainter(
              line: line,
              own: own,
              quotesOwn: quotesOwn,
              place: place,
              bubble: bubble,
              face: face,
              quote: quote,
              gutter: gutter,
              gap: gap,
              // The mocks' line: the outline tone at 60%, flattened onto the
              // background so the strokes of neighbouring rows don't darken
              // where they meet.
              color: Color.alphaBlend(
                scheme.outline.withValues(alpha: .6),
                scheme.surface,
              ),
              rtl: Directionality.of(c) == TextDirection.rtl,
            ),
      child: buildRow(bubble, face),
    );
  }
}

/// Where the widget under [target] is in [row], once both are laid out.
/// [target] keys a widget with a render object of its own: an element on its
/// way out may still be found here, and must not be asked to search for one.
Rect? _placeIn(BuildContext row, GlobalKey? target) {
  final BuildContext? anchor = target?.currentContext;
  final RenderObject? box = anchor is RenderObjectElement && anchor.mounted
      ? anchor.renderObject
      : null;
  final RenderObject? within = row.findRenderObject();
  if (box is! RenderBox ||
      !box.attached ||
      !box.hasSize ||
      within is! RenderBox ||
      !within.attached) {
    return null;
  }
  return box.localToGlobal(Offset.zero, ancestor: within) & box.size;
}

class _ThreadPainter extends CustomPainter {
  const new({
    required this.line,
    required this.own,
    required this.quotesOwn,
    required this.place,
    required this.bubble,
    required this.face,
    required this.quote,
    required this.gutter,
    required this.gap,
    required this.color,
    required this.rtl,
  });
  final ReplyLine line;
  final bool own;
  final bool quotesOwn;

  /// Where a keyed part of the row is, once laid out.
  final Rect? Function(GlobalKey?) place;
  final GlobalKey bubble;
  final GlobalKey face;
  final GlobalKey? quote;
  final bool gutter;
  final double gap;
  final Color color;
  final bool rtl;

  /// The space between the line's end and what it stops short of.
  static const _clear = 4.0;

  @override
  void paint(Canvas canvas, Size size) {
    final Rect? at = place(bubble);
    if (at == null) return;
    final Rect? pill = place(quote);
    // A quote's line runs at the start, unless it carries on at the end and
    // there is room for it there.
    final LineSide from =
        line.into ??
        (line.onward == LineSide.end && !(own && quotesOwn)
            ? LineSide.end
            : LineSide.start);
    final double x = ThreadLine.x(gutter: gutter);
    // Bubbles of theirs start 36 in, just past the face column.
    final double reach = own || !gutter ? 26 : 36 - x - _clear;
    final path = Path();

    // The line's place on [side], and which way is in toward the bubbles.
    ({double px, double dir}) along(LineSide side) =>
        (side == LineSide.start) == rtl
        ? (px: size.width - x, dir: -1)
        : (px: x, dir: 1);
    void stroke(
      LineSide side,
      double top,
      double bottom, {
      required bool out,
      required bool in_,
    }) {
      final (:double px, :double dir) = along(side);
      final double r = math.min(18, (bottom - top) / (out && in_ ? 2 : 1));
      if (r <= 0) return;
      if (out) {
        path
          ..moveTo(px + dir * reach, top)
          ..lineTo(px + dir * r, top)
          ..quadraticBezierTo(px, top, px, top + r);
      } else {
        path.moveTo(px, top);
      }
      if (in_) {
        path
          ..lineTo(px, bottom - r)
          ..quadraticBezierTo(px, bottom, px + dir * r, bottom)
          ..lineTo(px + dir * reach, bottom);
      } else {
        path.lineTo(px, bottom);
      }
    }

    // What the line stops short of on [side], if it can't turn in to the
    // bubble: a face, or a bubble on that side.
    Rect? blockOn(LineSide side) => gutter
        ? (own ? null : place(face))
        : own == (side == LineSide.end)
        ? at
        : null;
    final Rect? block = blockOn(from);
    final double end = block == null ? at.center.dy : block.top - _clear;
    // The line leaves a quote across from it by a hook, and one on its own
    // side from below.
    final across = quotesOwn == (from == LineSide.start);
    final double? start = line.into != null
        ? _clear - gap
        : pill == null || !gutter && !across && block != null
        ? null
        : across
        ? pill.center.dy
        : pill.bottom + _clear;
    final bool out = line.into == null && across;
    if (start != null && line.onward == from && block == null && !line.loop) {
      stroke(from, start, size.height + _clear, out: out, in_: false);
    } else if (start != null && line.onward == from && block == null) {
      // The line loops once toward the bubble, crosses itself and carries on
      // down.
      final (:double px, :double dir) = along(from);
      final double h = math.min(18, (end - start) / (out ? 2 : 1));
      final double far = px + dir * 18;
      stroke(from, start, end - h, out: out, in_: false);
      path
        ..moveTo(px, end - h)
        ..cubicTo(px, end + h * .45, far, end + h * .7, far, end)
        ..cubicTo(far, end - h * .7, px, end - h * .45, px, end + h)
        ..lineTo(px, size.height + _clear);
    } else {
      if (start != null) stroke(from, start, end, out: out, in_: block == null);
      if (line.onward case final side?) {
        final Rect? below = blockOn(side);
        // It meets the next row's line just past a face at the foot of this
        // one. Under a bubble in its way, the next row's line does it all.
        if (gutter || below == null) {
          stroke(
            side,
            below == null ? at.center.dy : below.bottom + _clear,
            size.height + _clear,
            out: below == null,
            in_: false,
          );
        }
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..strokeWidth = 2.75
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(_ThreadPainter o) =>
      o.line != line ||
      o.own != own ||
      o.quotesOwn != quotesOwn ||
      o.quote != quote ||
      o.gutter != gutter ||
      o.gap != gap ||
      o.color != color ||
      o.rtl != rtl;
}

/// The line under your message, per msgstates2: "Sending…" with a clock while
/// in flight, or "Waiting for connection" while [offline] (#458);
/// "Tap to retry" in the error colour when it failed; otherwise
/// "Seen by Petra" under the last of your messages each reader read, like
/// Beeper's (Parker 12-08): two names, then a count; tap for the full list,
/// which is the caller's shared people sheet ([onSeenBy]).
class DeliveryLine extends StatelessWidget {
  const new({
    required this.event,
    required this.readers,
    required this.names,
    this.offline = false,
    this.onSeenBy,
    super.key,
  });
  final Event event;

  /// The chat has no connection, so a queued message isn't being sent.
  final bool offline;

  /// Readers whose last read is at or after this message (and before your
  /// next one), so each face appears once.
  final List<ReadReceipt> readers;
  final String Function(String userId) names;

  /// Opens the list of everyone who has seen this message.
  final VoidCallback? onSeenBy;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<Event>("event", event))
      ..add(FlagProperty("offline", value: offline, ifTrue: "offline"))
      ..add(IterableProperty<ReadReceipt>("readers", readers))
      ..add(ObjectFlagProperty<String Function(String)>.has("names", names))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onSeenBy", onSeenBy));
  }

  @override
  Widget build(BuildContext c) {
    final ColorScheme scheme = Theme.of(c).colorScheme;
    final TextStyle small = type(12, FontWeight.w500, c.muted).merge(figures);
    switch (event.delivery) {
      case Delivery.queued when offline:
        return _row([
          Icon(Symbols.cloud_off_rounded, size: 14, color: c.muted),
          const SizedBox(width: 4),
          Flexible(child: Text("Waiting for connection", style: small)),
        ]);
      case Delivery.queued:
        final int? progress = event.uploadPercent;
        if (progress != null && progress < 100) {
          return _row([
            SizedBox.square(
              dimension: 14,
              child: CircularProgressIndicator(
                value: progress / 100,
                strokeWidth: 2,
                backgroundColor: scheme.surfaceContainerHighest,
              ),
            ),
            const SizedBox(width: 6),
            Text("Uploading $progress%", style: small),
          ]);
        }
        return _row([
          Icon(Symbols.schedule_rounded, size: 14, color: c.muted),
          const SizedBox(width: 4),
          Text("Sending…", style: small),
        ]);
      case Delivery.failed:
        return _row([
          Icon(Symbols.error_rounded, size: 14, color: scheme.error, fill: 1),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              // A permanent bridge rejection has nothing to retry.
              event.rejected ?? "${c.tap} to retry",
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: small.copyWith(color: scheme.error),
            ),
          ),
        ]);
      case Delivery.received ||
          Delivery.sent ||
          Delivery.delivered ||
          Delivery.read ||
          Delivery.system:
    }
    // Beeper's "Seen by" line: up to three names, then a count of others,
    // deduplicating shared display names; tapping opens the full list.
    final List<String> who = {for (final r in readers) names(r.userId)}
        .toList();
    final String seen = switch (who) {
      [final a] => a,
      [final a, final b] => "$a and $b",
      [final a, final b, final c] => "$a, $b and $c",
      _ => "${who.take(3).join(", ")} & ${who.length - 3} others",
    };
    return GestureDetector(
      onTap: onSeenBy,
      child: Semantics(
        label: "Read by ${who.join(", ")}",
        child: _row([
          Flexible(
            child: Text(
              "Seen by $seen",
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: small,
            ),
          ),
        ]),
      ),
    );
  }

  Widget _row(List<Widget> children) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 3, 4, 0),
    child: Row(mainAxisSize: MainAxisSize.min, children: children),
  );
}

/// A reader's initial in a circle. The core does not expose member avatars
/// yet, so faces are initials.
class Face extends StatelessWidget {
  const new(this.name, {required this.size, this.userId, super.key});
  final String? userId;
  final String name;
  final double size;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("name", name))
      ..add(StringProperty("userId", userId))
      ..add(DoubleProperty("size", size));
  }

  @override
  Widget build(BuildContext c) {
    final ColorScheme scheme = Theme.of(c).colorScheme;
    final String letter =
        name.replaceFirst("@", "").characters.firstOrNull ?? "?";
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: nameHue(userId ?? name),
        shape: BoxShape.circle,
        border: Border.all(color: scheme.surface, width: size > 20 ? 0 : 1.5),
      ),
      child: Text(
        letter.toUpperCase(),
        style: TextStyle(
          fontSize: size * .5,
          height: 1,
          color: initialInk,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
