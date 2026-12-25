import "dart:async";
import "dart:math" as math;

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        DoubleProperty,
        IntProperty,
        IterableProperty,
        ObjectFlagProperty,
        clampDouble,
        defaultTargetPlatform,
        kIsWeb;
import "package:flutter/gestures.dart";
import "package:flutter/services.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";
import "package:share_plus/share_plus.dart";
import "package:video_player/video_player.dart";

import "../../../app/theme.dart";
import "../../../components/ago.dart";
import "../../../components/loom_dialog.dart";
import "../../../components/rounded_menu_item.dart";
import "../../../components/small_image.dart";
import "../../../shared/native_image.dart";
import "../../../shared/page_swipe.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../application/arrival.dart";
import "../application/media.dart";
import "../application/source_resolver.dart";
import "../application/viewable.dart";
import "../data/copy_image.dart";
import "../data/save_photo.dart";
import "../data/share_files.dart"
    if (dart.library.js_interop) "../data/share_files_web.dart";
import "../data/video_source.dart";
import "photo_problem.dart";

/// Lightbox A (stock2, 8) with the locked extras (lightbox2): black, the
/// sender and time up top, swipe between the chat's photos, a thumbnail
/// strip, and Reply and React (where the network carries them), Share (where
/// the device can share files) and Save
/// in the reaction-bar pill.
/// Pinch, Ctrl and the wheel, or double-tap zooms; the chrome hides and a
/// minimap and the zoom level show. On Android, tap a photo to toggle the controls. Swipe up
/// (or Info in the menu) opens the Info dialog (lbinfo).
class Lightbox extends HookConsumerWidget {
  const new({
    required this.items,
    required this.initial,
    required this.sender,
    required this.avatar,
    required this.arrival,
    required this.reacts,
    required this.replies,
    this.onReply,
    this.onReact,
    super.key,
  });

  /// The chat's photo messages, oldest first.
  final List<Event> items;
  final int initial;

  /// The sender's name for an event ("You" for your own).
  final String Function(Event) sender;

  /// The sender's 32 dp avatar for the header (lightbox2).
  final Widget Function(Event) avatar;

  /// The network an event came through, and how.
  final Arrival Function(Event) arrival;

  /// Whether an event's network takes reactions (#35).
  final bool Function(Event) reacts;

  /// Whether an event can be replied to on its network (#402).
  final bool Function(Event) replies;

  /// Starts a reply to, or a reaction on, the photo's message. Null where
  /// there is no composer to take it (the shared media page), which leaves
  /// the action out.
  final ValueChanged<Event>? onReply;
  final ValueChanged<Event>? onReact;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final ValueNotifier<int> page = useState(initial);
    final PageController pager = usePageController(initialPage: initial);
    final ValueNotifier<double> scale = useState<double>(1);
    final ValueNotifier<_View?> view = useState<_View?>(null);
    final ValueNotifier<bool> hidePhotoControls = useState(false);
    // What Save, Share or Copy did, in place of the subtitle for a few
    // seconds (no snackbars, Eli).
    final ValueNotifier<String?> notice = useState<String?>(null);
    useEffect(() {
      if (notice.value == null) return null;
      final t = Timer(const Duration(seconds: 4), () => notice.value = null);
      return t.cancel;
    }, [notice.value]);
    void say(String text) {
      if (c.mounted) notice.value = text;
    }

    final Event e = items[page.value];
    final MediaInfo media = e.media!;
    final bool zoomed = _isZoom(scale.value);
    final bool android =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final bool controlsHidden =
        zoomed || (hidePhotoControls.value && !isVideo(e));
    final now = DateTime.now();
    final int w = media.width ?? 0;
    final int h = media.height ?? 0;
    final bool odd = w > 0 && h > 0 && (h / w > 2.2 || w / h > 2.5);
    final bool zooms = !isVideo(e);
    useEffect(() {
      if (!zooms) return null;
      holdPagePinch(held: true);
      return () => holdPagePinch(held: false);
    }, [zooms]);
    // From the second finger on, the swipes let go, or the page's would win a
    // pinch where one finger stays still. A page already moving keeps its drag.
    final ObjectRef<int> fingers = useRef(0);
    final ValueNotifier<bool> pinching = useState(false);
    void lift(PointerEvent _) {
      if (--fingers.value < 2) pinching.value = false;
    }

    final bool still = zoomed || pinching.value;
    final String subtitle = [
      "${dayLabel(e.written ?? e.time, now)} ${clock(e.written ?? e.time)}",
      if (media.durationMs case final d?)
        _length(Duration(milliseconds: d.toInt())),
      if (odd) "$w × $h",
      if (items.length > 1) "${page.value + 1} of ${items.length}",
    ].join(" · ");
    void close() => Navigator.pop(c);
    void info() => unawaited(_info(c, ref, e, say));
    void toggleControls() => hidePhotoControls.value = !hidePhotoControls.value;
    void act(ValueChanged<Event> f) {
      close();
      f(e);
    }

    const Color white = Colors.white;
    // The room the header takes above a photo and the strip, dots and pill
    // take below it: a photo is fitted between them, never under them (#62).
    final clear = EdgeInsets.only(top: 64, bottom: items.length > 1 ? 164 : 88);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): close,
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
            pager.previousPage(duration: c.motion, curve: Curves.ease),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
            pager.nextPage(duration: c.motion, curve: Curves.ease),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: SafeArea(
            child: Stack(
              children: [
                Positioned.fill(
                  child: Listener(
                    onPointerDown: (_) {
                      if (++fingers.value > 1 &&
                          zooms &&
                          pager.page == page.value) {
                        pinching.value = true;
                      }
                    },
                    onPointerUp: lift,
                    onPointerCancel: lift,
                    child: GestureDetector(
                      onVerticalDragEnd: still
                          ? null
                          : (d) {
                              if ((d.primaryVelocity ?? 0) < -300) info();
                              if ((d.primaryVelocity ?? 0) > 600) close();
                            },
                      child: PageView.builder(
                        controller: pager,
                        physics: still
                            ? const NeverScrollableScrollPhysics()
                            : null,
                        itemCount: items.length,
                        onPageChanged: (i) {
                          page.value = i;
                          scale.value = 1;
                          view.value = null;
                        },
                        itemBuilder: (_, i) => isVideo(items[i])
                            ? _Video(
                                key: ValueKey(items[i].id),
                                media: items[i].media!,
                                bottom: clear.bottom,
                              )
                            : _Photo(
                                key: ValueKey(items[i].id),
                                media: items[i].media!,
                                clear: clear,
                                still: still,
                                onTap: android && !zoomed
                                    ? toggleControls
                                    : null,
                                onZoom: (s, r) {
                                  // One that is no longer the open photo may
                                  // still be coming to rest.
                                  if (i != page.value) return;
                                  scale.value = s;
                                  view.value = r;
                                },
                              ),
                      ),
                    ),
                  ),
                ),
                // Header: close, sender and time, menu.
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: AnimatedOpacity(
                    opacity: controlsHidden ? 0 : 1,
                    duration: c.motion,
                    child: IgnorePointer(
                      ignoring: controlsHidden,
                      child: ColoredBox(
                        color: Colors.black.withValues(alpha: .6),
                        child: SizedBox(
                          height: 64,
                          child: Row(
                            children: [
                              const SizedBox(width: 4),
                              IconButton(
                                tooltip: "Close",
                                color: white,
                                onPressed: close,
                                icon: const Icon(Symbols.close_rounded),
                              ),
                              const SizedBox(width: 4),
                              avatar(e),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      sender(e),
                                      style: type(16, FontWeight.w500, white),
                                    ),
                                    Text(
                                      notice.value ?? subtitle,
                                      style: type(
                                        12,
                                        FontWeight.w400,
                                        white.withValues(alpha: .75),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              PopupMenuButton<String>(
                                tooltip: "More",
                                iconColor: white,
                                onSelected: (v) => switch (v) {
                                  "Info" => info(),
                                  "Copy image" => unawaited(_copy(ref, e, say)),
                                  _ => unawaited(_save(ref, e, say)),
                                },
                                itemBuilder: (_) => [
                                  for (final v in [
                                    "Info",
                                    if (canCopyImage && !isVideo(e))
                                      "Copy image",
                                    "Save",
                                  ])
                                    RoundedMenuItem(
                                      value: v,
                                      first: v == "Info",
                                      last: v == "Save",
                                      child: Text(v),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                // Zoom: a minimap of where you are, and the zoom level.
                if (zoomed) ...[
                  if (view.value case final r?)
                    Positioned(
                      top: 16,
                      left: 16,
                      child: _Minimap(media: media, at: r),
                    ),
                  Positioned(
                    bottom: 24,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: _Pill(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          child: Text(
                            "${scale.value.toStringAsFixed(1)}×",
                            style: type(13, FontWeight.w500, white),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 16,
                  child: AnimatedOpacity(
                    opacity: controlsHidden ? 0 : 1,
                    duration: c.motion,
                    child: IgnorePointer(
                      ignoring: controlsHidden,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (items.length > 1)
                            _Strip(
                              items: items,
                              current: page.value,
                              onPick: (i) => pager.animateToPage(
                                i,
                                duration: c.motion,
                                curve: Curves.ease,
                              ),
                            ),
                          const SizedBox(height: 12),
                          // Page dots (stock2, 8): the current photo is a
                          // wide pill, the rest small dots.
                          if (items.length > 1) ...[
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              spacing: 6,
                              children: [
                                for (
                                  var i = 0;
                                  i < math.min(items.length, 9);
                                  i++
                                )
                                  AnimatedContainer(
                                    duration: c.motion,
                                    width: i == math.min(page.value, 8)
                                        ? 16
                                        : 6,
                                    height: 6,
                                    decoration: BoxDecoration(
                                      color: i == math.min(page.value, 8)
                                          ? white
                                          : white.withValues(alpha: .4),
                                      borderRadius: BorderRadius.circular(3),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 12),
                          ],
                          _Pill(
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (final (label, icon, f) in [
                                  if (onReply case final reply? when replies(e))
                                    (
                                      "Reply",
                                      Symbols.reply_rounded,
                                      () => act(reply),
                                    ),
                                  if (onReact case final react? when reacts(e))
                                    (
                                      "React",
                                      Symbols.add_reaction_rounded,
                                      () => act(react),
                                    ),
                                  if (canShareFiles)
                                    (
                                      "Share",
                                      Symbols.share_rounded,
                                      () => unawaited(_share(ref, e, say)),
                                    ),
                                  (
                                    "Save",
                                    Symbols.download_rounded,
                                    () => unawaited(_save(ref, e, say)),
                                  ),
                                ])
                                  TextButton.icon(
                                    style: TextButton.styleFrom(
                                      foregroundColor: white,
                                      textStyle: type(14, FontWeight.w500),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 16,
                                      ),
                                    ),
                                    onPressed: f,
                                    icon: Icon(icon, size: 20),
                                    label: Text(label),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<Uint8List> _bytes(WidgetRef ref, Event e) async {
    final LoomSession session = ref.read(currentSessionProvider);
    return Uint8List.fromList(
      await session.resolveMediaBytes(source: e.media!.source),
    );
  }

  String _mime(MediaInfo m) => m.mimetype ?? "image/jpeg";

  Future<void> _save(WidgetRef ref, Event e, ValueChanged<String> say) async {
    final LoomSession session = ref.read(currentSessionProvider);
    say(await savePhoto(session, e.media!));
  }

  Future<void> _share(WidgetRef ref, Event e, ValueChanged<String> say) async {
    try {
      final MediaInfo m = e.media!;
      await SharePlus.instance.share(
        ShareParams(
          files: [
            XFile.fromData(
              await _bytes(ref, e),
              mimeType: _mime(m),
              name: m.filename,
            ),
          ],
          fileNameOverrides: [m.filename],
          // Save is its own button; a failed share must not download too.
          downloadFallbackEnabled: false,
        ),
      );
    } on Object {
      say("Sharing isn't available here. Use Save instead.");
    }
  }

  Future<void> _copy(WidgetRef ref, Event e, ValueChanged<String> say) async {
    try {
      await copyImage(await _bytes(ref, e));
      say("Image copied");
    } on PictureTooLarge {
      say("This image is too large to copy.");
    } on Object {
      say("Could not copy this image.");
    }
  }

  /// The Info dialog (lbinfo): quick actions, then what Loom knows about the
  /// file and how it arrived. Rows only show for data Loom actually has.
  Future<void> _info(
    BuildContext c,
    WidgetRef ref,
    Event e,
    ValueChanged<String> say,
  ) => showLoomDialog<void>(
    context: c,
    backgroundColor: Theme.of(c).colorScheme.surfaceContainerLow,
    constraints: const BoxConstraints(maxWidth: 480),
    builder: (s) {
      final MediaInfo m = e.media!;
      final ColorScheme cs = Theme.of(s).colorScheme;
      final Arrival came = arrival(e);
      Widget row(IconData icon, String title, [String? detail]) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        child: Row(
          spacing: 16,
          children: [
            Icon(icon, size: 22, color: cs.onSurfaceVariant),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: type(15, FontWeight.w400, cs.onSurface)),
                  if (detail != null)
                    Text(
                      detail,
                      style: type(12.5, FontWeight.w400, cs.onSurfaceVariant),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
      Widget head(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
        child: Text(t, style: type(13, FontWeight.w600, cs.onSurfaceVariant)),
      );
      final String size = [
        if (m.width != null && m.height != null) "${m.width} × ${m.height}",
        if (m.size case final b?) _bytesLabel(b.toInt()),
      ].join(" · ");
      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  spacing: 8,
                  children: [
                    for (final (label, icon, f) in [
                      (
                        "Copy image",
                        Symbols.content_copy_rounded,
                        canCopyImage
                            ? () {
                                Navigator.pop(s);
                                unawaited(_copy(ref, e, say));
                              }
                            : null,
                      ),
                      // Text detection, editing and similar-photo search
                      // need on-device tools Loom does not have yet.
                      ("Text", Symbols.document_scanner_rounded, null),
                      ("Edit", Symbols.crop_rounded, null),
                      ("Similar", Symbols.image_search_rounded, null),
                    ])
                      Expanded(
                        child: Tooltip(
                          message: f == null
                              ? "$label isn't available yet"
                              : label,
                          child: Opacity(
                            opacity: f == null ? .38 : 1,
                            child: Material(
                              color: cs.surfaceContainerHigh,
                              borderRadius: BorderRadius.circular(16),
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                onTap: f,
                                child: SizedBox(
                                  height: 72,
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    spacing: 6,
                                    children: [
                                      Icon(icon, size: 22, color: cs.onSurface),
                                      Text(
                                        label,
                                        style: type(
                                          12.5,
                                          FontWeight.w500,
                                          cs.onSurface,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              head("About"),
              row(
                Symbols.schedule_rounded,
                "Sent ${dayLabel(e.time, DateTime.now())} · ${clock(e.time)}",
                sender(e),
              ),
              if (e.written case final t?)
                row(
                  Symbols.edit_rounded,
                  "Written ${dayLabel(t, DateTime.now())} · ${clock(t)}",
                ),
              row(
                Symbols.image_rounded,
                size.isEmpty ? m.filename : size,
                [if (size.isNotEmpty) m.filename, ?m.mimetype].join(" · "),
              ),
              head("Delivery"),
              row(
                Symbols.sync_alt_rounded,
                "Came through ${came.through}",
                came.how,
              ),
            ],
          ),
        ),
      );
    },
  );

  static String _bytesLabel(int b) => b >= 1 << 20
      ? "${(b / (1 << 20)).toStringAsFixed(1)} MB"
      : "${(b / 1024).round()} KB";

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(IterableProperty<Event>("items", items))
      ..add(IntProperty("initial", initial))
      ..add(ObjectFlagProperty<String Function(Event)>.has("sender", sender))
      ..add(ObjectFlagProperty<Widget Function(Event)>.has("avatar", avatar))
      ..add(ObjectFlagProperty<Arrival Function(Event)>.has("arrival", arrival))
      ..add(ObjectFlagProperty<bool Function(Event)>.has("reacts", reacts))
      ..add(ObjectFlagProperty<bool Function(Event)>.has("replies", replies))
      ..add(ObjectFlagProperty<ValueChanged<Event>?>.has("onReply", onReply))
      ..add(ObjectFlagProperty<ValueChanged<Event>?>.has("onReact", onReact));
  }
}

/// The density a PNG declares in its pHYs chunk, as a device scale
/// (144 dpi is 2), or null when it declares none or is not a PNG.
double? declaredScale(Uint8List b) {
  if (b.length < 8 || b[0] != 0x89 || b[1] != 0x50) return null;
  final d = ByteData.sublistView(b);
  var i = 8;
  while (i + 8 <= b.length) {
    final int len = d.getUint32(i);
    final type = String.fromCharCodes(b.sublist(i + 4, i + 8));
    if (type == "IDAT" || type == "IEND") return null;
    if (type == "pHYs" && len == 9 && i + 17 <= b.length) {
      // Unit 1 is metres; 72 dpi is about 2835 px/m.
      if (b[i + 16] != 1) return null;
      final double s = d.getUint32(i + 8) / 2834.6;
      // Round to the nearest half: 72 dpi is 1, 144 is 2, 216 is 3.
      final double r = (s * 2).round() / 2;
      return r >= 1 ? r : null;
    }
    i += 12 + len;
  }
  return null;
}

final _retinaHint = RegExp(r"@2x(?=\.|$)", caseSensitive: false);

/// Image pixels per logical pixel at natural size (#159).
double imageScale(
  Uint8List b,
  double devicePixelRatio, {
  String? filename,
  String? source,
}) {
  if (declaredScale(b) case final scale?) return scale;
  if (_retinaHint.hasMatch(filename ?? "")) return 2;
  if (source != null) {
    try {
      final String? name = Uri.tryParse(source)?.pathSegments.lastOrNull;
      if (name != null && _retinaHint.hasMatch(name)) return 2;
    } on FormatException {
      // URI parsing can succeed even when the path contains invalid UTF-8.
      // The image is already loaded, so ignore the optional density hint.
    }
  }
  return devicePixelRatio;
}

/// Whether a photo at [scale] counts as zoomed. Fingers that let go just short
/// of its own size leave it a touch larger, which no one can see: that goes
/// back to rest.
bool _isZoom(double scale) => scale > 1.02;

/// Where a zoomed photo is looked at: the size it opened at, and the part of
/// it on screen, as fractions of it.
typedef _View = ({Size photo, Rect part});

class _Photo extends HookConsumerWidget {
  const new({
    required this.media,
    required this.clear,
    required this.still,
    required this.onTap,
    required this.onZoom,
    super.key,
  });
  final MediaInfo media;

  /// What the lightbox's controls cover at the page's edges. The photo opens
  /// fitted inside the rest; a zoom can go past it, as the controls hide.
  final EdgeInsets clear;

  /// Two fingers are down or the photo is zoomed, so a drag is the zoom's.
  final bool still;
  final VoidCallback? onTap;

  /// Zoom level and, once zoomed, what is on screen.
  final void Function(double scale, _View? view) onZoom;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final AsyncValue<({Uint8List bytes, int eighths, int width, int height})>
    bytes = ref.watch(wholePictureProvider(session, media.source));
    final TransformationController ctrl = useTransformationController();
    final TickerProvider tick = useSingleTickerProvider();
    final AnimationController anim = useMemoized(
      () => AnimationController(vsync: tick, duration: c.motion),
    );
    useEffect(() => anim.dispose, const []);
    final ObjectRef<Offset> tap = useRef<Offset>(Offset.zero);
    final ObjectRef<VoidCallback?> last = useRef<VoidCallback?>(null);
    final GlobalKey page = useMemoized(GlobalKey.new);
    final GlobalKey picture = useMemoized(GlobalKey.new);
    // A screenshot longer than the page scrolls in it (#159). A zoom moves
    // the page about instead, past its edges to the rest of the screenshot,
    // and hands that back to the scrolling when it is over.
    final ScrollController scroll = useScrollController();
    final ValueNotifier<bool> moved = useState(false);
    final ObjectRef<bool> held = useRef(false);
    final ObjectRef<Matrix4> before = useRef(Matrix4.identity());
    // At rest since the last touch: what is left of its fling is dropped.
    final ObjectRef<bool> settled = useRef(false);
    // Zoomed in steps, and since when no more have come.
    final ObjectRef<bool> stepped = useRef(false);
    final ObjectRef<Duration?> quiet = useRef(null);
    final ObjectRef<bool> waiting = useRef(false);
    final double dpr = MediaQuery.devicePixelRatioOf(c);

    /// How much of a long screenshot is above and below the page.
    EdgeInsets beyond() {
      if (!scroll.hasClients) return EdgeInsets.zero;
      final ScrollPosition at = scroll.position;
      if (!at.hasPixels || !at.hasContentDimensions) return EdgeInsets.zero;
      return EdgeInsets.only(
        top: math.max(0, at.pixels),
        bottom: math.max(0, at.maxScrollExtent - at.pixels),
      );
    }

    /// Where the photo is on the page before any zoom.
    Rect? shown() {
      final RenderObject? of = page.currentContext?.findRenderObject();
      final RenderObject? box = picture.currentContext?.findRenderObject();
      if (of == null || box is! RenderBox || !box.hasSize) return null;
      if (box.size.isEmpty) return null;
      return MatrixUtils.transformRect(
        box.getTransformTo(of),
        Offset.zero & box.size,
      );
    }

    /// The page moved down by [y] at [scale], and across by [x], as far as
    /// there is photo to show.
    Matrix4 place(double scale, double x, double y) {
      final Size size = page.currentContext!.size!;
      final EdgeInsets more = beyond();
      return Matrix4.translationValues(
        clampDouble(x, size.width * (1 - scale), 0),
        clampDouble(
          y,
          size.height - scale * (size.height + more.bottom),
          scale * more.top,
        ),
        0,
      )..scaleByDouble(scale, scale, 1, 1);
    }

    /// Hands what a zoom that is over moved back to the scrolling, after the
    /// frame, when nothing is in the middle of moving the photo.
    void settleSoon() {
      if (waiting.value) return;
      waiting.value = true;
      WidgetsBinding.instance
        ..addPostFrameCallback((now) {
          waiting.value = false;
          if (!c.mounted || held.value || ctrl.value.isIdentity()) return;
          if (_zoomed(ctrl.value)) return;
          // A browser sends a trackpad's pinch in steps smaller than what
          // counts as a zoom, so give the next one time to come.
          final bool more =
              stepped.value &&
              now - (quiet.value ??= now) < const Duration(milliseconds: 200);
          if (more || anim.isAnimating) return settleSoon();
          if (scroll.hasClients) {
            final ScrollPosition at = scroll.position;
            final double middle = at.viewportDimension / 2;
            final double by = ctrl.toScene(Offset(0, middle)).dy - middle;
            if (by.abs() > .01) {
              scroll.jumpTo(
                clampDouble(
                  at.pixels + by,
                  at.minScrollExtent,
                  at.maxScrollExtent,
                ),
              );
            }
          }
          settled.value = true;
          ctrl.value = Matrix4.identity();
        })
        ..ensureVisualUpdate();
    }

    useEffect(() {
      void report() {
        final Matrix4 m = ctrl.value;
        // The viewer's fling sets where the photo is, not how far it moved,
        // so after the scrolling took that over it would be added again.
        if (settled.value && !m.isIdentity()) {
          ctrl.value = Matrix4.identity();
          return;
        }
        final double scale = m.getMaxScaleOnAxis();
        moved.value = !m.isIdentity();
        final Rect? photo = _zoomed(m) ? shown() : null;
        if (photo == null) {
          onZoom(scale, null);
        } else {
          final Rect seen = MatrixUtils.transformRect(
            Matrix4.inverted(m),
            Offset.zero & page.currentContext!.size!,
          );
          double x(double at) =>
              clampDouble((at - photo.left) / photo.width, 0, 1);
          double y(double at) =>
              clampDouble((at - photo.top) / photo.height, 0, 1);
          onZoom(scale, (
            photo: photo.size,
            part: Rect.fromLTRB(
              x(seen.left),
              y(seen.top),
              x(seen.right),
              y(seen.bottom),
            ),
          ));
        }
        if (!m.isIdentity() && !_zoomed(m)) settleSoon();
      }

      ctrl.addListener(report);
      return () => ctrl.removeListener(report);
      // They only read what the hooks above hold.
      // ignore_keys: shown, settleSoon
    }, [onZoom]);

    void doubleTap() {
      settled.value = false;
      final double s = _zoomed(ctrl.value) ? 1 : 2.5;
      // About the photo's nearest point: a tap beside a thin one must not
      // zoom into the black.
      Offset at = ctrl.toScene(tap.value);
      if (shown() case final photo?) {
        at = Offset(
          clampDouble(at.dx, photo.left, photo.right),
          clampDouble(at.dy, photo.top, photo.bottom),
        );
      }
      final Offset from = MatrixUtils.transformPoint(ctrl.value, at);
      final tween = Matrix4Tween(
        begin: ctrl.value,
        end: place(s, from.dx - at.dx * s, from.dy - at.dy * s),
      );
      void step() => ctrl.value = tween.evaluate(
        CurveTween(curve: Curves.easeOut).animate(anim),
      );

      // Only the newest double-tap drives the animation.
      if (last.value case final old?) anim.removeListener(old);
      last.value = step;
      anim
        ..addListener(step)
        ..forward(from: 0);
    }

    // The viewer zooms at any turn of the wheel. Over a long screenshot a
    // plain one scrolls instead, so that is put back as it was, or, in a
    // zoom, moved along.
    void wheel(PointerSignalEvent e) {
      stepped.value = !_plainWheel(e) || beyond() == EdgeInsets.zero;
      if (stepped.value) return;
      final Matrix4 m = before.value;
      final Offset at = MatrixUtils.transformPoint(m, Offset.zero);
      ctrl.value = _zoomed(m)
          ? place(
              m.getMaxScaleOnAxis(),
              at.dx,
              at.dy - (e as PointerScrollEvent).scrollDelta.dy,
            )
          : m;
    }

    return LayoutBuilder(
      builder: (c, box) {
        final Size size = box.biggest;
        final Size free = clear.deflateSize(size);
        // Its own size, as its sender may not have said, or said wrong.
        if (bytes.value
            case (
                  bytes: final data,
                  :final eighths,
                  width: final w,
                  height: final h,
                )?) {
          final double px = imageScale(
            data,
            dpr,
            filename: media.filename,
            source: media.source,
          );
          // One this tall keeps its width and scrolls rather than shrink to
          // the page's height (#159).
          final bool tall = h / w > 2.2;
          final double openingScale = math.min(
            1,
            math.min(free.width * px / w, tall ? 1.0 : free.height * px / h),
          );
          // To twice the zoom where a pixel of the photo fills one of the
          // screen: a panorama opens as a thin strip. There is an end to it
          // for a picture that is hardly more than a line.
          final double most = clampDouble(
            2 * px / (openingScale * dpr),
            6,
            400,
          );
          final image = FittedBox(
            key: picture,
            fit: BoxFit.scaleDown,
            child: ValueListenableBuilder(
              valueListenable: ctrl,
              builder: (_, transform, _) {
                // After opening, keep smooth sampling until a zoom makes a
                // decoded pixel larger than a physical display pixel.
                final double zoom = transform.getMaxScaleOnAxis();
                final bool magnified =
                    zoom > 1 &&
                    openingScale * zoom * dpr / (px * eighths / 8) > 1;
                return NativeImage(
                  bytes: data,
                  child: Image(
                    image: fullImage(data, eighths, scale: px),
                    gaplessPlayback: true,
                    filterQuality: magnified
                        ? FilterQuality.none
                        : FilterQuality.high,
                  ),
                );
              },
            ),
          );
          final bool zooming = still || moved.value;
          return GestureDetector(
            onTap: onTap,
            onDoubleTapDown: (d) => tap.value = d.localPosition,
            onDoubleTap: doubleTap,
            child: Listener(
              onPointerSignal: wheel,
              child: InteractiveViewer(
                transformationController: ctrl,
                maxScale: most,
                boundaryMargin: zooming ? beyond() : EdgeInsets.zero,
                onInteractionStart: (_) {
                  held.value = true;
                  settled.value = false;
                  stepped.value = false;
                  quiet.value = null;
                  before.value = ctrl.value.clone();
                },
                onInteractionEnd: (_) {
                  held.value = false;
                  if (!ctrl.value.isIdentity()) settleSoon();
                },
                child: SizedBox.fromSize(
                  key: page,
                  size: size,
                  child: tall
                      // It scrolls under the controls and comes to rest
                      // clear of them at either end; one that fits sits
                      // centred.
                      ? SingleChildScrollView(
                          controller: scroll,
                          physics: zooming
                              ? const NeverScrollableScrollPhysics()
                              : null,
                          // A zoomed page shows what is past its edges.
                          clipBehavior: Clip.none,
                          child: Listener(
                            behavior: HitTestBehavior.opaque,
                            onPointerSignal: _claimZoom,
                            child: Padding(
                              padding: clear,
                              child: ConstrainedBox(
                                constraints: BoxConstraints(
                                  minWidth: free.width,
                                  maxWidth: free.width,
                                  minHeight: free.height,
                                ),
                                child: Center(child: image),
                              ),
                            ),
                          ),
                        )
                      : Padding(
                          padding: clear,
                          child: Center(child: image),
                        ),
                ),
              ),
            ),
          );
        }
        return Center(
          child: bytes.hasError
              ? Padding(
                  padding: clear,
                  child: PhotoProblem(media: media, error: bytes.error),
                )
              : const CircularProgressIndicator(color: Colors.white),
        );
      },
    );
  }

  static bool _zoomed(Matrix4 m) => _isZoom(m.getMaxScaleOnAxis());

  /// A turn of a mouse's wheel without Ctrl. Browsers send Ctrl and the wheel
  /// as a scale instead, but not for a Mac's own Ctrl key.
  static bool _plainWheel(PointerSignalEvent e) =>
      e is PointerScrollEvent &&
      e.kind != PointerDeviceKind.trackpad &&
      e.scrollDelta.dy != 0 &&
      !HardwareKeyboard.instance.isControlPressed;

  /// Keeps Ctrl and the wheel, which zooms, from scrolling as well: the first
  /// to answer for the event has it.
  static void _claimZoom(PointerSignalEvent e) {
    if (e is PointerScrollEvent && HardwareKeyboard.instance.isControlPressed) {
      GestureBinding.instance.pointerSignalResolver.register(e, (_) {});
    }
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<MediaInfo>("media", media))
      ..add(DiagnosticsProperty<EdgeInsets>("clear", clear))
      ..add(DiagnosticsProperty<bool>("still", still))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onTap", onTap))
      ..add(
        ObjectFlagProperty<void Function(double, _View?)>.has("onZoom", onZoom),
      );
  }
}

/// Where you are in a zoomed photo: the photo in miniature, the visible part
/// outlined.
class _Minimap extends HookConsumerWidget {
  const new({required this.media, required this.at});
  final MediaInfo media;
  final _View at;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final AsyncValue<Uint8List> bytes = ref.watch(
      mediaBytesProvider(session, media.source),
    );
    final (:Size photo, :Rect part) = at;
    // The photo's own shape, but never so thin that the outline is lost.
    final Size fitted = applyBoxFit(
      BoxFit.contain,
      photo,
      const Size(96, 160),
    ).destination;
    final double width = math.max(16, fitted.width);
    final double height = math.max(16, fitted.height);
    return Container(
      width: width,
      height: height,
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: Colors.white54),
      ),
      decoration: BoxDecoration(
        color: Colors.black,
        borderRadius: BorderRadius.circular(4),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          if (bytes.value case final d?)
            Positioned.fill(
              child: Image(
                image: SmallImage(
                  d,
                  side: (96 * MediaQuery.devicePixelRatioOf(c)).ceil(),
                  most: photoPixels,
                ),
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
                fit: BoxFit.fill,
                gaplessPlayback: true,
              ),
            ),
          Positioned(
            left: part.left * width,
            top: part.top * height,
            width: part.width * width,
            height: part.height * height,
            child: DecoratedBox(
              key: const ValueKey("minimap view"),
              decoration: BoxDecoration(
                border: Border.all(color: Colors.white, width: 1.5),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<MediaInfo>("media", media))
      ..add(DiagnosticsProperty<_View>("at", at));
  }
}

/// Thumbnails of the chat's photos; the current one is outlined.
class _Strip extends ConsumerWidget {
  const new({required this.items, required this.current, required this.onPick});
  final List<Event> items;
  final int current;
  final ValueChanged<int> onPick;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    return SizedBox(
      height: 48,
      child: Center(
        child: ListView.separated(
          shrinkWrap: true,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          itemCount: items.length,
          separatorBuilder: (_, _) => const SizedBox(width: 4),
          itemBuilder: (c, i) {
            final MediaInfo m = items[i].media!;
            // A video without a poster gets a play mark, not broken bytes.
            if (isVideo(items[i]) && m.thumbnail == null) {
              return GestureDetector(
                onTap: () => onPick(i),
                child: Container(
                  width: i == current ? 48 : 40,
                  height: 48,
                  decoration: BoxDecoration(
                    color: Colors.white12,
                    borderRadius: BorderRadius.circular(6),
                    border: i == current
                        ? Border.all(color: Colors.white, width: 2)
                        : null,
                  ),
                  child: const Icon(
                    Symbols.play_arrow_rounded,
                    color: Colors.white,
                  ),
                ),
              );
            }
            return GestureDetector(
              onTap: () => onPick(i),
              child: Container(
                width: i == current ? 48 : 40,
                height: 48,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  border: i == current
                      ? Border.all(color: Colors.white, width: 2)
                      : null,
                ),
                clipBehavior: Clip.antiAlias,
                child: Consumer(
                  builder: (_, ref, _) => switch (ref.watch(
                    mediaBytesProvider(
                      session,
                      m.thumbnail ?? m.source,
                      width: m.thumbnail == null ? 96 : null,
                      height: m.thumbnail == null ? 96 : null,
                    ),
                  )) {
                    AsyncData(:final Uint8List value) => Image(
                      image: SmallImage(value, side: 192),
                      errorBuilder: (_, _, _) =>
                          const ColoredBox(color: Colors.white12),
                      fit: BoxFit.cover,
                    ),
                    _ => const ColoredBox(color: Colors.white12),
                  },
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(IterableProperty<Event>("items", items))
      ..add(IntProperty("current", current))
      ..add(ObjectFlagProperty<ValueChanged<int>>.has("onPick", onPick));
  }
}

/// The reaction-bar pill on black.
class _Pill extends StatelessWidget {
  const new({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext c) => Container(
    padding: const EdgeInsets.all(4),
    decoration: BoxDecoration(
      color: const Color(0xff282a2f),
      borderRadius: BorderRadius.circular(28),
    ),
    child: child,
  );
}

/// 0:42, 12:05, 1:02:09.
String _length(Duration d) {
  String two(int n) => n.toString().padLeft(2, "0");
  final int m = d.inMinutes.remainder(60);
  final String s = two(d.inSeconds.remainder(60));
  return d.inHours > 0 ? "${d.inHours}:${two(m)}:$s" : "$m:$s";
}

/// A video page (lightbox2, Video): the core downloads and decrypts the
/// file, then it plays in the same viewer.
class _Video extends HookConsumerWidget {
  const new({required this.media, required this.bottom, super.key});
  final MediaInfo media;
  final double bottom;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final AsyncValue<Uint8List> bytes = ref.watch(
      mediaBytesProvider(session, media.source),
    );
    if (bytes.value case final data?) {
      return _Player(bytes: data, media: media, bottom: bottom);
    }
    return Center(
      child: bytes.hasError
          ? Text(
              "Could not load this video.",
              style: type(14, FontWeight.w400, Colors.white),
            )
          : const CircularProgressIndicator(color: Colors.white),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<MediaInfo>("media", media))
      ..add(DoubleProperty("bottom", bottom));
  }
}

/// Starts muted and playing; tap pauses. An accent scrubber with times,
/// then small pills for sound and speed. Captions and picture-in-picture
/// stay greyed out until Loom has a source for them.
class _Player extends HookWidget {
  const new({required this.bytes, required this.media, required this.bottom});
  final Uint8List bytes;
  final MediaInfo media;
  final double bottom;

  static const _speeds = [1.0, 1.5, 2.0, 0.5];

  @override
  Widget build(BuildContext c) {
    // A new video gets a new player; the effect below disposes the old one.
    final (VideoPlayerController, void Function()) player = useMemoized(
      () =>
          videoFromBytes(bytes, media.mimetype ?? "video/mp4", media.filename),
      [bytes, media],
    );
    final VideoPlayerController ctrl = player.$1;
    final ValueNotifier<VideoPlayerController?> failed =
        useState<VideoPlayerController?>(null);
    useEffect(() {
      unawaited(
        ctrl.initialize().then(
          (_) async {
            await ctrl.setVolume(0);
            await ctrl.play();
          },
          onError: (Object _) {
            if (c.mounted) failed.value = ctrl;
          },
        ),
      );
      return () {
        unawaited(ctrl.dispose());
        player.$2();
      };
    }, [player, ctrl]);
    final VideoPlayerValue v = useValueListenable(ctrl);
    final ColorScheme cs = Theme.of(c).colorScheme;
    const Color white = Colors.white;
    final int total = v.duration.inMilliseconds;
    final int at = math.min(math.max(v.position.inMilliseconds, 0), total);
    void toggle() => unawaited(v.isPlaying ? ctrl.pause() : ctrl.play());
    Widget pill(IconData icon, String label, VoidCallback? onTap) => Material(
      color: const Color(0xff282a2f),
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              Icon(
                icon,
                size: 16,
                color: onTap == null ? Colors.white38 : white,
              ),
              Text(
                label,
                style: type(
                  13,
                  FontWeight.w500,
                  onTap == null ? Colors.white38 : white,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return Padding(
      padding: EdgeInsets.only(top: 64, bottom: bottom),
      child: Column(
        children: [
          Expanded(
            child: Center(
              child: GestureDetector(
                onTap: toggle,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    AspectRatio(
                      aspectRatio: v.isInitialized ? v.aspectRatio : 16 / 9,
                      child: VideoPlayer(ctrl),
                    ),
                    if (v.isInitialized)
                      AnimatedOpacity(
                        opacity: v.isPlaying ? 0 : 1,
                        duration: c.motion,
                        child: Container(
                          width: 56,
                          height: 56,
                          decoration: const BoxDecoration(
                            color: Color(0x99000000),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            v.isPlaying
                                ? Symbols.pause_rounded
                                : Symbols.play_arrow_rounded,
                            color: white,
                            size: 32,
                          ),
                        ),
                      )
                    else if (failed.value == ctrl)
                      Text(
                        "Could not play this video.",
                        style: type(14, FontWeight.w400, white),
                      )
                    else
                      const CircularProgressIndicator(color: white),
                  ],
                ),
              ),
            ),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Text(
                    _length(Duration(milliseconds: at)),
                    style: type(12, FontWeight.w400, white),
                  ),
                  Expanded(
                    child: Slider(
                      value: total > 0 ? at / total : 0,
                      activeColor: cs.primary,
                      inactiveColor: Colors.white24,
                      thumbColor: cs.primary,
                      onChanged: total > 0
                          ? (f) => unawaited(
                              ctrl.seekTo(
                                Duration(milliseconds: (f * total).round()),
                              ),
                            )
                          : null,
                    ),
                  ),
                  Text(
                    _length(v.duration),
                    style: type(12, FontWeight.w400, white),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              pill(
                v.volume == 0
                    ? Symbols.volume_off_rounded
                    : Symbols.volume_up_rounded,
                v.volume == 0 ? "Muted" : "Sound",
                () => unawaited(ctrl.setVolume(v.volume == 0 ? 1 : 0)),
              ),
              pill(
                Symbols.speed_rounded,
                "${v.playbackSpeed.toString().replaceAll(RegExp(r"\.0$"), "")}×",
                () => unawaited(
                  ctrl.setPlaybackSpeed(
                    _speeds[(_speeds.indexOf(v.playbackSpeed) + 1) %
                        _speeds.length],
                  ),
                ),
              ),
              pill(Symbols.closed_caption_rounded, "CC", null),
              pill(Symbols.picture_in_picture_alt_rounded, "PiP", null),
            ],
          ),
        ],
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<Uint8List>("bytes", bytes))
      ..add(DiagnosticsProperty<MediaInfo>("media", media))
      ..add(DoubleProperty("bottom", bottom));
  }
}
