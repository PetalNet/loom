// The full-screen viewer of shared reels, posts and stories
// (docs/shared-posts.md): reels like reels, posts like posts.
import "dart:async";
import "dart:math" as math;
import "dart:ui" as ui show ImageFilter;

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        FlagProperty,
        IterableProperty,
        ObjectFlagProperty,
        StringProperty,
        ValueListenable;
import "package:flutter/gestures.dart";
import "package:flutter/services.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";
import "package:video_player/video_player.dart";

import "../../../app/theme.dart";
import "../../../components/ago.dart";
import "../../../shared/clock.dart";
import "../../../shared/open_page.dart";
import "../../media/application/media.dart";
import "../../media/application/viewable.dart";
import "../../media/data/video_source.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../application/actions.dart";
import "../application/feed.dart";
import "share_card.dart";

/// From here a post is one card with its words beside it, and a reel stands
/// in the middle of the window.
const _wide = 1100.0;

/// How many pages of history without a reel or post are loaded before the
/// viewer waits for another swipe.
const _emptyPages = 10;

class ShareViewer extends HookConsumerWidget {
  const new({
    required this.feed,
    required this.initial,
    required this.actions,
    required this.onCurrent,
    super.key,
  });

  final ValueListenable<ShareFeed> feed;

  /// The [shareKey] of the share that was tapped.
  final String initial;
  final ShareCalls actions;

  /// Told which share is on screen.
  final ValueChanged<String> onCurrent;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final ShareFeed shown = useValueListenable(feed);
    final IList<Event> items = shown.items;
    final ObjectRef<String> current = useRef(initial);
    final int found = items.indexWhere((e) => shareKey(e) == current.value);
    // What was on screen may have been deleted: stay where it was.
    final ObjectRef<int> last = useRef(found < 0 ? 0 : found);
    final int at = items.isEmpty
        ? 0
        : found >= 0
        ? found
        : last.value.clamp(0, items.length - 1);
    final PageController pager = usePageController(initialPage: at);
    final ValueNotifier<int> page = useState(at);
    final ObjectRef<int> origin = useRef(at);
    // A newer share arriving moves every page along: stay on this one,
    // before the list is laid out again.
    if (items.isNotEmpty && at != last.value && pager.hasClients) {
      final ScrollPosition p = pager.position;
      origin.value += at - last.value;
      p.correctBy((at - last.value) * p.viewportDimension);
      page.value = at;
    }
    last.value = at;
    if (items.isNotEmpty) current.value = shareKey(items[at]);
    // The choice of sound holds until the viewer closes.
    final ValueNotifier<bool> sound = useState(false);
    useEffect(() {
      if (items.isEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (c.mounted) Navigator.of(c).maybePop();
        });
      }
      return null;
    }, [items.isEmpty]);
    // Older history comes as the end does.
    final ObjectRef<int> fruitless = useRef(0);
    final ObjectRef<int> had = useRef(items.length);
    if (items.length > had.value) fruitless.value = 0;
    had.value = items.length;
    final bool nearEnd = items.length - page.value <= 2;
    useEffect(() {
      if (nearEnd &&
          !shown.paging &&
          !shown.atStart &&
          fruitless.value < _emptyPages) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!c.mounted) return;
          fruitless.value++;
          actions.older();
        });
      }
      return null;
      // A turned page is a reason to ask again.
      // ignore_keys: actions, page.value
    }, [nearEnd, shown.paging, shown.atStart, page.value]);

    void go(int step) {
      if (!pager.hasClients) return;
      final int to = (page.value + step).clamp(0, items.length - 1);
      if (to == page.value) return;
      fruitless.value = 0;
      if (c.motion == Duration.zero) {
        pager.jumpToPage(to);
      } else {
        pager.animateToPage(to, duration: c.enterMotion, curve: easeEnter);
      }
    }

    // One wheel gesture moves one item, however long it runs on.
    final ObjectRef<Timer?> wheel = useRef<Timer?>(null);
    useEffect(
      () =>
          () => wheel.value?.cancel(),
      const [],
    );
    void onWheel(PointerScrollEvent e) {
      final bool running = wheel.value?.isActive ?? false;
      wheel.value?.cancel();
      wheel.value = Timer(const Duration(milliseconds: 250), () {});
      if (!running && e.scrollDelta.dy != 0) go(-e.scrollDelta.dy.sign.toInt());
    }

    void close() => Navigator.of(c).maybePop();
    final bool wide = MediaQuery.sizeOf(c).width >= _wide;
    final ThemeData dark = theme(night: true);

    return Theme(
      data: dark,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): close,
          const SingleActivator(LogicalKeyboardKey.arrowUp): () => go(1),
          const SingleActivator(LogicalKeyboardKey.arrowDown): () => go(-1),
        },
        child: Focus(
          autofocus: true,
          child: Material(
            color: Colors.black,
            child: SafeArea(
              child: Stack(
                children: [
                  Positioned.fill(
                    child: Listener(
                      onPointerDown: (_) => origin.value = page.value,
                      child: PageView.builder(
                        controller: pager,
                        scrollDirection: Axis.vertical,
                        reverse: true,
                        // The view's own snapping would take the spring's
                        // place: _OnePage snaps.
                        pageSnapping: false,
                        physics: _OnePage(
                          origin: origin,
                          still: MediaQuery.disableAnimationsOf(c),
                        ),
                        itemCount: items.length,
                        onPageChanged: (i) {
                          page.value = i;
                          last.value = i;
                          current.value = shareKey(items[i]);
                          fruitless.value = 0;
                          onCurrent(shareKey(items[i]));
                        },
                        itemBuilder: (_, i) => Listener(
                          key: ValueKey(shareKey(items[i])),
                          behavior: HitTestBehavior.opaque,
                          onPointerSignal: (e) {
                            if (e is! PointerScrollEvent) return;
                            GestureBinding.instance.pointerSignalResolver
                                .register(e, (_) => onWheel(e));
                          },
                          child: _Page(
                            event: items[i],
                            actions: actions,
                            wide: wide,
                            current: i == page.value,
                            sound: sound,
                          ),
                        ),
                      ),
                    ),
                  ),
                  // While a page turns, its contents hear nothing: the rest
                  // of the gesture is heard here.
                  Positioned.fill(
                    child: Listener(
                      behavior: HitTestBehavior.translucent,
                      onPointerSignal: (e) {
                        if (e is! PointerScrollEvent ||
                            !pager.hasClients ||
                            !pager.position.isScrollingNotifier.value) {
                          return;
                        }
                        GestureBinding.instance.pointerSignalResolver.register(
                          e,
                          (_) => onWheel(e),
                        );
                      },
                    ),
                  ),
                  PositionedDirectional(
                    top: 8,
                    start: 8,
                    child: _Round(
                      tooltip: "Close",
                      icon: Symbols.close_rounded,
                      onPressed: close,
                    ),
                  ),
                  // At either end, the arrow that would do nothing is gone.
                  if (wide)
                    PositionedDirectional(
                      end: 16,
                      top: 0,
                      bottom: 0,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        spacing: 12,
                        children: [
                          if (page.value < items.length - 1)
                            _Round(
                              tonal: true,
                              tooltip: "Previous",
                              icon: Symbols.keyboard_arrow_up_rounded,
                              onPressed: () => go(1),
                            ),
                          if (page.value > 0)
                            _Round(
                              tonal: true,
                              tooltip: "Next",
                              icon: Symbols.keyboard_arrow_down_rounded,
                              onPressed: () => go(-1),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<ValueListenable<ShareFeed>>("feed", feed))
      ..add(StringProperty("initial", initial))
      ..add(DiagnosticsProperty<ShareCalls>("actions", actions))
      ..add(
        ObjectFlagProperty<ValueChanged<String>>.has("onCurrent", onCurrent),
      );
  }
}

/// One swipe, one item, on the page's spring; with reduced motion it is there
/// as the finger lifts.
class _OnePage extends PageScrollPhysics {
  const new({required this.origin, required this.still, super.parent});
  final ObjectRef<int> origin;
  final bool still;

  @override
  _OnePage applyTo(ScrollPhysics? ancestor) =>
      _OnePage(origin: origin, still: still, parent: buildParent(ancestor));

  @override
  SpringDescription get spring => _snap;
  static final _snap = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 490,
  );

  @override
  double get minFlingDistance => 12;
  @override
  double get minFlingVelocity => 120;
  @override
  double get dragStartDistanceMotionThreshold => 3;

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    final double extent = position.viewportDimension;
    if (extent <= 0 || position.outOfRange) {
      return super.createBallisticSimulation(position, velocity);
    }
    if (velocity == 0 &&
        (position.pixels / extent - (position.pixels / extent).round()).abs() <
            .00001) {
      return null;
    }
    // Keep the release speed, but land on one neighbour at most. A slow
    // drag must cross a quarter screen. A short flick only needs velocity.
    final double delta = position.pixels / extent - origin.value;
    final int direction = velocity.abs() >= minFlingVelocity
        ? velocity.sign.toInt()
        : delta.abs() >= .25
        ? delta.sign.toInt()
        : 0;
    final int target = origin.value + (direction == delta.sign ? direction : 0);
    final double end = (target * extent).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    final double distance = end - position.pixels;
    if (distance == 0) return null;
    if (still) return _Arrived(end);
    // Limit entry speed to the critical spring's non-overshooting solution.
    final double limit =
        distance.abs() * math.sqrt(spring.stiffness / spring.mass);
    final double speed = velocity.sign == distance.sign
        ? velocity.clamp(-limit, limit)
        : 0;
    return ScrollSpringSimulation(
      spring,
      position.pixels,
      end,
      speed,
      tolerance: toleranceFor(position),
    );
  }
}

class _Arrived extends Simulation {
  new(this.at);
  final double at;

  @override
  double x(double time) => at;

  @override
  double dx(double time) => 0;

  @override
  bool isDone(double time) => true;
}

/// A button on top of a picture.
class _Round extends StatelessWidget {
  const new({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.tonal = false,
  });

  /// Off the picture, on a dark page, where a shade would not show.
  final bool tonal;
  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext c) => tonal
      ? IconButton.filledTonal(
          tooltip: tooltip,
          onPressed: onPressed,
          icon: Icon(icon),
        )
      : IconButton(
          tooltip: tooltip,
          onPressed: onPressed,
          style: IconButton.styleFrom(
            backgroundColor: const Color(0x66000000),
            foregroundColor: Colors.white,
          ),
          icon: Icon(icon),
        );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("tooltip", tooltip))
      ..add(DiagnosticsProperty<IconData>("icon", icon))
      ..add(ObjectFlagProperty<VoidCallback>.has("onPressed", onPressed))
      ..add(FlagProperty("tonal", value: tonal, ifTrue: "tonal"));
  }
}

/// One share: a reel or a story in the reel layout, or a post in its own.
class _Page extends HookConsumerWidget {
  const new({
    required this.event,
    required this.actions,
    required this.wide,
    required this.current,
    required this.sound,
  });
  final Event event;
  final ShareCalls actions;
  final bool wide;
  final bool current;
  final ValueNotifier<bool> sound;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final ColorScheme scheme = _colors(c, ref);
    final post = event.share!.kind == ShareKind.post;
    return Theme(
      data: Theme.of(c).copyWith(colorScheme: scheme),
      child: Builder(builder: (c) => post ? _post(c, ref) : _reel(c, ref)),
    );
  }

  /// The colours of the picture on screen.
  ColorScheme _colors(BuildContext c, WidgetRef ref) {
    final String? source = posterSource(event);
    final LoomSession session = ref.watch(currentSessionProvider);
    final Uint8List? bytes = source == null
        ? null
        : ref.watch(mediaBytesProvider(session, source)).value;
    final Future<ColorScheme?> scheme = useMemoized(() async {
      if (bytes == null) return null;
      try {
        return await ColorScheme.fromImageProvider(
          provider: ResizeImage(MemoryImage(bytes), width: 64),
          brightness: Brightness.dark,
        );
      } on Object {
        return null;
      }
    }, [bytes]);
    return useFuture(scheme).data ?? Theme.of(c).colorScheme;
  }

  String _from(WidgetRef ref) {
    final DateTime now = ref.watch(nowProvider(Tick.day));
    return "From ${actions.sender(event)} · ${dayLabel(event.time, now)}";
  }

  /// Send and Open, in Instagram's order. Nothing is shown that would do
  /// nothing.
  List<Widget> _buttons(BuildContext c) => [
    if (actions.canSend(event))
      _Round(
        tonal: wide,
        tooltip: "Send",
        icon: Symbols.send_rounded,
        onPressed: () => actions.send(c, event),
      ),
    if (event.share!.url case final url?)
      _Round(
        tonal: wide,
        tooltip: "Open",
        icon: Symbols.open_in_new_rounded,
        onPressed: () => unawaited(openPage(url)),
      ),
  ];

  /// [_buttons] with their names, under a post, where there is room.
  List<Widget> _named(BuildContext c) => [
    if (actions.canSend(event))
      FilledButton.tonalIcon(
        onPressed: () => actions.send(c, event),
        icon: const Icon(Symbols.send_rounded, size: 18),
        label: const Text("Send"),
      ),
    if (event.share!.url case final url?)
      FilledButton.tonalIcon(
        onPressed: () => unawaited(openPage(url)),
        icon: const Icon(Symbols.open_in_new_rounded, size: 18),
        label: const Text("Open"),
      ),
  ];

  /// A reply and reactions, which both go to the chat.
  Widget? _replyBar(BuildContext c) {
    final bool replies = actions.replies(event);
    final List<String> quick = actions.quick(event);
    if (!replies && quick.isEmpty) return null;
    final ColorScheme scheme = Theme.of(c).colorScheme;
    final own = event.delivery != Delivery.received;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Row(
            spacing: 4,
            children: [
              if (replies)
                Expanded(
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      alignment: AlignmentDirectional.centerStart,
                      foregroundColor: scheme.onSurfaceVariant,
                    ),
                    onPressed: () {
                      Navigator.of(c).maybePop();
                      actions.reply(event);
                    },
                    child: Text(
                      own ? "Reply" : "Reply to ${actions.sender(event)}",
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                )
              else
                const Spacer(),
              for (final emoji in quick)
                IconButton(
                  isSelected: event.myReactions.containsKey(emoji),
                  style: IconButton.styleFrom(
                    backgroundColor: event.myReactions.containsKey(emoji)
                        ? scheme.primaryContainer
                        : null,
                  ),
                  onPressed: () => actions.react(event, emoji),
                  icon: Text(
                    emoji,
                    style: const TextStyle(
                      fontFamily: emojiFamily,
                      fontSize: 20,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// The post's author wrote this; who sent it here is above it.
  Widget _words(BuildContext c, WidgetRef ref, {int? lines}) {
    final ColorScheme scheme = Theme.of(c).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Text(_from(ref), style: type(13, FontWeight.w600, scheme.onSurface)),
        if (event.share!.caption case final caption?)
          Text(
            caption,
            maxLines: lines,
            overflow: lines == null ? null : TextOverflow.ellipsis,
            style: type(14, FontWeight.w400, scheme.onSurface),
          ),
      ],
    );
  }

  Widget _reel(BuildContext c, WidgetRef ref) {
    final ColorScheme scheme = Theme.of(c).colorScheme;
    final Widget? bar = _replyBar(c);
    if (!wide) {
      return Column(
        children: [
          Expanded(
            child: _Reel(
              event: event,
              current: current,
              sound: sound,
              words: _words(c, ref, lines: 2),
              buttons: _buttons(c),
            ),
          ),
          ?bar,
        ],
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        // A soft glow of its own colours, which holds still.
        ExcludeSemantics(
          child: Opacity(
            opacity: .35,
            child: ImageFiltered(
              imageFilter: ui.ImageFilter.blur(sigmaX: 64, sigmaY: 64),
              child: SharePoster(event),
            ),
          ),
        ),
        Column(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 16, 88, 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  spacing: 24,
                  children: [
                    Expanded(
                      child: Align(
                        alignment: AlignmentDirectional.bottomEnd,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 320),
                          child: _words(c, ref, lines: 8),
                        ),
                      ),
                    ),
                    AspectRatio(
                      aspectRatio: 9 / 16,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: ColoredBox(
                          color: scheme.surface,
                          child: _Reel(
                            event: event,
                            current: current,
                            sound: sound,
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Align(
                        alignment: AlignmentDirectional.bottomStart,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 12,
                          children: _buttons(c),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            ?bar,
          ],
        ),
      ],
    );
  }

  Widget _post(BuildContext c, WidgetRef ref) {
    final ColorScheme scheme = Theme.of(c).colorScheme;
    final Widget? bar = _replyBar(c);
    final Widget picture = AspectRatio(
      aspectRatio: postShape(event.media),
      child: isVideo(event)
          // A video in a post plays in place, silent.
          ? _Reel(event: event, current: current)
          : SharePoster(event),
    );
    if (!wide) {
      return ColoredBox(
        color: scheme.surface,
        child: LayoutBuilder(
          builder: (_, box) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // A top bar, level with Close.
              SizedBox(
                height: 64,
                child: Padding(
                  padding: const EdgeInsetsDirectional.only(start: 64, end: 16),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(
                      _from(ref),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: type(16, FontWeight.w500, scheme.onSurface),
                    ),
                  ),
                ),
              ),
              // Its own height, right under the bar, leaving the buttons and
              // the reply bar theirs on a short screen.
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: math.max(
                    0,
                    math.min(box.maxHeight * .6, box.maxHeight - 240),
                  ),
                ),
                child: Align(heightFactor: 1, child: picture),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Row(spacing: 8, children: _named(c)),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    event.share!.caption ?? "",
                    style: type(14, FontWeight.w400, scheme.onSurface),
                  ),
                ),
              ),
              ?bar,
            ],
          ),
        ),
      );
    }
    // A plain page, one card: no glow. The card is as wide as its picture
    // asks, so that there are no bars beside it.
    const side = 360.0;
    return ColoredBox(
      color: scheme.surface,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(88, 32, 88, 32),
        child: LayoutBuilder(
          builder: (_, box) {
            final double shape = postShape(event.media);
            final double most = math.min(720, box.maxHeight);
            final double across = math.min(
              most * shape,
              math.min(1080, box.maxWidth) - side,
            );
            return Center(
              child: SizedBox(
                width: across + side,
                // A wide picture leaves the words their height.
                height: math.max(across / shape, math.min(480, most)),
                child: Material(
                  color: scheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(16),
                  clipBehavior: Clip.antiAlias,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        width: across,
                        child: Center(child: picture),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Padding(
                              padding: const EdgeInsets.all(16),
                              child: Text(
                                _from(ref),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: type(
                                  16,
                                  FontWeight.w500,
                                  scheme.onSurface,
                                ),
                              ),
                            ),
                            Divider(height: 1, color: scheme.outlineVariant),
                            Expanded(
                              child: SingleChildScrollView(
                                padding: const EdgeInsets.all(16),
                                child: Text(
                                  event.share!.caption ?? "",
                                  style: type(
                                    14,
                                    FontWeight.w400,
                                    scheme.onSurface,
                                  ),
                                ),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                              child: Row(spacing: 8, children: _named(c)),
                            ),
                            ?bar,
                          ],
                        ),
                      ),
                    ],
                  ),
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
      ..add(DiagnosticsProperty<Event>("event", event))
      ..add(DiagnosticsProperty<ShareCalls>("actions", actions))
      ..add(FlagProperty("wide", value: wide, ifTrue: "wide"))
      ..add(FlagProperty("current", value: current, ifTrue: "current"))
      ..add(DiagnosticsProperty<ValueNotifier<bool>>("sound", sound));
  }
}

/// A picture or video filling its box. With [words] and [buttons] they lie
/// over it, at the bottom. A video plays only while [current]; with no
/// [sound] to turn on it stays silent.
class _Reel extends HookConsumerWidget {
  const new({
    required this.event,
    required this.current,
    this.sound,
    this.words,
    this.buttons = const [],
  });
  final Event event;
  final bool current;
  final ValueNotifier<bool>? sound;
  final Widget? words;
  final List<Widget> buttons;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final MediaInfo media = event.media!;
    final bool video = isVideo(event);
    final Uint8List? bytes = video && current
        ? ref.watch(mediaBytesProvider(session, media.source)).value
        : null;
    final (VideoPlayerController, void Function())? player = useMemoized(
      () => bytes == null
          ? null
          : videoFromBytes(
              bytes,
              media.mimetype ?? "video/mp4",
              media.filename,
            ),
      [bytes, media],
    );
    final VideoPlayerController? controller = player?.$1;
    final ValueNotifier<VideoPlayerController?> ready =
        useState<VideoPlayerController?>(null);
    final bool loud = useValueListenable(
      sound ?? useMemoized(() => ValueNotifier(false)),
    );
    useEffect(() {
      if (controller == null) return null;
      // Before it is ready, so that it never starts out loud.
      unawaited(controller.setVolume((sound?.value ?? false) ? 1 : 0));
      unawaited(
        controller.initialize().then((_) async {
          await controller.setLooping(true);
          await controller.play();
          if (c.mounted) ready.value = controller;
        }, onError: (Object _) {}),
      );
      return () {
        unawaited(controller.dispose());
        player!.$2();
      };
    }, [player, controller, sound]);
    final VideoPlayerController? playing = ready.value == controller
        ? controller
        : null;
    useEffect(() {
      if (playing != null) unawaited(playing.setVolume(loud ? 1 : 0));
      return null;
    }, [playing, loud]);
    // Holding clears everything off the video.
    final ValueNotifier<bool> held = useState(false);
    final ValueNotifier<bool> fast = useState(false);
    void release() {
      held.value = false;
      if (!fast.value) return;
      fast.value = false;
      if (playing != null) unawaited(playing.setPlaybackSpeed(1));
    }

    void toggle() {
      if (playing == null) return;
      unawaited(playing.value.isPlaying ? playing.pause() : playing.play());
    }

    return LayoutBuilder(
      builder: (c, box) {
        final int w = media.width ?? 0;
        final int h = media.height ?? 0;
        // A tall clip fills a tall window; anything else is shown whole.
        final bool fills =
            h > 0 && w / h <= .7 && box.maxWidth / box.maxHeight <= .7;
        final BoxFit fit = fills ? BoxFit.cover : BoxFit.contain;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: video ? toggle : null,
          onLongPressStart: (details) {
            held.value = true;
            final double x = details.localPosition.dx / box.maxWidth;
            if (playing != null &&
                playing.value.isPlaying &&
                event.share?.kind == ShareKind.reel &&
                (x < .25 || x > .75)) {
              fast.value = true;
              unawaited(playing.setPlaybackSpeed(2));
            }
          },
          onLongPressEnd: (_) => release(),
          onLongPressCancel: release,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (playing != null)
                FittedBox(
                  fit: fit,
                  clipBehavior: Clip.hardEdge,
                  child: SizedBox.fromSize(
                    size: playing.value.size.isEmpty
                        ? const Size(9, 16)
                        : playing.value.size,
                    child: VideoPlayer(playing),
                  ),
                )
              else
                SharePoster(event, fit: fit),
              if (fast.value)
                const Positioned(
                  top: 24,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Colors.black54,
                        borderRadius: BorderRadius.all(Radius.circular(20)),
                      ),
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 7,
                        ),
                        child: Text(
                          "2×",
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              AnimatedOpacity(
                opacity: held.value ? 0 : 1,
                duration: c.motion,
                child: IgnorePointer(
                  ignoring: held.value,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (words != null)
                        const IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.center,
                                end: Alignment.bottomCenter,
                                colors: [Color(0x00000000), Color(0xcc000000)],
                              ),
                            ),
                          ),
                        ),
                      // None over a video that is not playing: it would do nothing.
                      if (playing != null && sound != null)
                        PositionedDirectional(
                          top: 8,
                          end: 8,
                          child: _Round(
                            tooltip: loud ? "Turn sound off" : "Turn sound on",
                            icon: loud
                                ? Symbols.volume_up_rounded
                                : Symbols.volume_off_rounded,
                            onPressed: () => sound!.value = !loud,
                          ),
                        ),
                      if (words case final words?)
                        PositionedDirectional(
                          start: 16,
                          end: 8,
                          bottom: 44,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            spacing: 12,
                            children: [
                              Expanded(child: words),
                              Column(
                                mainAxisSize: MainAxisSize.min,
                                spacing: 12,
                                children: buttons,
                              ),
                            ],
                          ),
                        ),
                      if (playing != null && sound != null)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: _Progress(playing),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<Event>("event", event))
      ..add(FlagProperty("current", value: current, ifTrue: "current"))
      ..add(DiagnosticsProperty<ValueNotifier<bool>?>("sound", sound))
      ..add(IterableProperty<Widget>("buttons", buttons));
  }
}

/// How far the video is, which can be dragged.
class _Progress extends HookWidget {
  const new(this.controller);
  final VideoPlayerController controller;

  @override
  Widget build(BuildContext c) {
    final VideoPlayerValue value = useValueListenable(controller);
    final int total = value.duration.inMilliseconds;
    final double done = total == 0
        ? 0
        : (value.position.inMilliseconds / total).clamp(0, 1);
    final ValueNotifier<double?> scrub = useState<double?>(null);
    final double fraction = scrub.value ?? done;
    Future<void> commit(double target) async {
      if (total <= 0) return;
      scrub.value = target;
      try {
        await controller.seekTo(value.duration * target);
      } finally {
        if (c.mounted && scrub.value == target) scrub.value = null;
      }
    }

    return LayoutBuilder(
      builder: (context, box) {
        double at(double x) => (x / box.maxWidth).clamp(0.0, 1.0);
        return Semantics(
          label: "Progress",
          value: "${(fraction * 100).round()}%",
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) => unawaited(commit(at(d.localPosition.dx))),
            onHorizontalDragStart: (d) => scrub.value = at(d.localPosition.dx),
            onHorizontalDragUpdate: (d) => scrub.value = at(d.localPosition.dx),
            onHorizontalDragEnd: (_) {
              if (scrub.value case final target?) unawaited(commit(target));
            },
            onHorizontalDragCancel: () => scrub.value = null,
            child: SizedBox(
              height: 44,
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Directionality(
                  textDirection: TextDirection.ltr,
                  child: LinearProgressIndicator(
                    value: fraction,
                    minHeight: scrub.value == null ? 3 : 8,
                    backgroundColor: const Color(0x55ffffff),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(
      DiagnosticsProperty<VideoPlayerController>("controller", controller),
    );
  }
}
