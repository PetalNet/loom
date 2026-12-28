import "dart:async";
import "dart:math" as math;

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        DoubleProperty,
        FlagProperty,
        ObjectFlagProperty,
        StringProperty;
import "package:flutter/rendering.dart" show RenderSliver;
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";
import "package:riverpod_annotation/experimental/scope.dart";

import "../../../app/theme.dart";
import "../../../components/ago.dart";
import "../../../components/empty_state.dart";
import "../../../components/knot_loader.dart";
import "../../../components/network_mark.dart";
import "../../../components/scroll_edge_fade.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../application/chat.dart";
import "../application/composer.dart";
import "../application/derived.dart";
import "../application/history.dart";
import "../application/message_actions.dart";
import "../application/message_selection.dart";
import "../application/receipts.dart";
import "../application/timeline.dart";
import "../application/timeline_row.dart";
import "bar_glass.dart";
import "chat_controls.dart";
import "chat_history.dart";
import "jump_controls.dart";
import "message_arrival.dart";
import "message_dialogs.dart";
import "message_row.dart";
import "time_reveal.dart";
import "timeline_divider.dart";
import "typing.dart";

/// The gap the newest message keeps above the controls.
const _edge = 8.0;

/// The open chat's messages, scrolling on under the controls below them.
@Dependencies([
  currentChat,
  chatRooms,
  shownRooms,
  shownTimeline,
  chatOffline,
  chatControls,
  ChatHistory,
  Composer,
  MessageActions,
  MessageDialogs,
  MessageSelection,
  Receipts,
])
class ChatMessages extends HookConsumerWidget {
  const new({
    required this.behind,
    this.keyboard = 0,
    this.over = 0,
    super.key,
  });

  /// Set to how far messages have gone under the header: 0 with none there, 1
  /// from 16 dp.
  final ValueNotifier<double> behind;

  /// How far the keyboard reaches up under the message bar.
  final double keyboard;

  /// How much of the top is under what floats over it. Messages pass behind
  /// that, and the oldest one rests below it.
  final double over;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<ValueNotifier<double>>("behind", behind))
      ..add(DoubleProperty("keyboard", keyboard))
      ..add(DoubleProperty("over", over));
  }

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final (person: Contact p, room: _, :ThreadRef? thread) = ref.watch(
      currentChatProvider,
    );
    // Only whether the chat loaded: each new snapshot already rebuilds
    // through the timeline below when it changes what shows.
    final ({bool hasError, bool hasValue}) s = ref.watch(
      mergedConversationProvider(
        session,
        p.id,
        thread: thread,
      ).select((s) => (hasValue: s.hasValue, hasError: s.hasError)),
    );
    final (
      rooms: ISet<String>? shown,
      :IList<Event> events,
      :IList<Event> loaded,
    ) = ref.watch(
      shownTimelineProvider,
    );
    final List<Event> list = events.unlockView;
    final List<Endpoint> chips = ref
        .watch(chipOrderProvider(session, p.id))
        .unlockView;
    final (String? local, bool group) = ref.watch(
      chatRoomsProvider.select((r) => (r.local, r.group)),
    );
    final ChatHistory history = ref.watch(chatHistoryProvider.notifier);
    final IMap<String, bool> missing = thread == null
        ? ref.watch(
            historyReachProvider(session, p.id).select((r) => r.missing),
          )
        : const IMapConst({});
    // Networks whose messages did not load at all: the others show, and it
    // is said over them.
    final IMap<String, Unloaded> unloaded = thread == null
        ? ref.watch(roomLoadsProvider(session, p.id))
        : const IMapConst({});
    final List<Endpoint> routes = [
      for (final r in p.routes)
        if (shown?.contains(r.roomId) ?? true) r,
    ];
    // A chat that shows nothing but its own failure says it once.
    final Missing? gone = s.hasError
        ? null
        : missingMessages(unloaded, routes);
    final (
      :bool paging,
      :bool atStart,
      :int unread,
      :bool unreadBelow,
      :bool barOnTop,
    ) = ref.watch(
      chatHistoryProvider.select(
        (s) => (
          paging: s.paging,
          atStart: s.atStart,
          unread: s.unread,
          unreadBelow: s.unreadBelow,
          barOnTop: s.barOnTop,
        ),
      ),
    );
    // How many threads have a reply that came in out of sight.
    final int replies = ref.watch(
      receiptsProvider.select((r) => r.threads.length),
    );
    final ChatControls controls = ref.watch(chatControlsProvider)..over = over;
    final ScrollController scroll = controls.scroll;
    final ObjectRef<({double keyboard, double panel})> laid = useRef((
      keyboard: keyboard,
      panel: 0,
    ));
    final UniqueKey center = useMemoized(UniqueKey.new);
    // What is above the oldest message.
    final GlobalKey oldest = useMemoized(GlobalKey.new);
    // From where the oldest message is, and not from how far the list
    // scrolls: a short chat scrolls too, by the room under the controls.
    void follow() {
      final edge = oldest.currentContext?.findRenderObject() as RenderSliver?;
      if (edge == null || !scroll.hasClients) return;
      final ScrollPosition at = scroll.position;
      final double over =
          edge.constraints.precedingScrollExtent -
          at.viewportDimension -
          at.pixels;
      behind.value = (over / 16).clamp(0, 1);
    }

    useEffect(() {
      scroll.addListener(follow);
      return () => scroll.removeListener(follow);
      // ignore_keys: follow
    }, [scroll]);

    return NotificationListener<SizeChangedLayoutNotification>(
      onNotification: (_) {
        WidgetsBinding.instance.addPostFrameCallback((_) => history.measure());
        return true;
      },
      child: SizeChangedLayoutNotifier(
        // The controls are laid out first, so what they take is known here on
        // the same frame (#390).
        child: LayoutBuilder(
          builder: (c, _) {
            final double under = controls.under;
            final (keyboard: double was, :double panel) = laid.value;
            laid.value = (keyboard: keyboard, panel: controls.panel);
            // The keyboard lifts the whole chat. One that gives way to a panel
            // leaves the message bar where it is, and what is being read too.
            if (scroll.hasClients &&
                keyboard != was &&
                (panel > 0 || controls.panel > 0) &&
                !controls.panelLifted &&
                !history.pinned()) {
              scroll.position.correctBy(keyboard - was);
            }
            return UnfadedScrollbar(
              controller: scroll,
              overhang: under,
              // A chat loading, failed or with nothing to show has no
              // history to scroll.
              scrolls:
                  s.hasValue &&
                  !s.hasError &&
                  !(list.isEmpty && atStart && !paging),
              child: Stack(
                key: history.area,
                // History paints on under the controls, which paint after it.
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    left: 0,
                    top: 0,
                    right: 0,
                    bottom: -under,
                    child: Builder(
                      builder: (c) {
                        if (!s.hasValue || s.hasError) {
                          // Errors are red, in the error colour (stock3, 11).
                          return s.hasError
                              ? EmptyState(
                                  Symbols.error_rounded,
                                  "Can't load this chat",
                                  "Loom will retry when the connection is back.",
                                  onRetry: () {
                                    if (thread != null) {
                                      return ref.invalidate(
                                        threadTimelineProvider(session, thread),
                                      );
                                    }
                                    for (final Endpoint r in p.routes) {
                                      ref.invalidate(
                                        timelineProvider(session, r.roomId),
                                      );
                                    }
                                  },
                                )
                              : const KnotLoader();
                        }
                        // Loaded back to the room's start with nothing to
                        // show (#330, Eli 12-10).
                        if (list.isEmpty && atStart && !paging) {
                          // An on-device bridge keeps its messages on
                          // the device that runs it (#146).
                          if (local != null) {
                            return EmptyState(
                              Symbols.devices_rounded,
                              onAnotherDevice(local),
                              localBridgeLine,
                              mark: Mark(networkOf(local), size: 48),
                            );
                          }
                          if (thread != null) {
                            return const EmptyState(
                              Symbols.forum_rounded,
                              "Can't show this thread",
                              "Its messages are not available here.",
                            );
                          }
                          return const EmptyState(
                            Symbols.chat_bubble_rounded,
                            "No messages yet",
                            "Send a message to start the chat.",
                          );
                        }
                        // J2 overlays history. Reserve only the normal inset
                        // below the newest message, not a row for the button.
                        // What you are reading holds still (Eli 12-05):
                        // history up to the split row is the center sliver,
                        // so older pages add above it, and newer rows and
                        // the typing bubble sit below it, where growing
                        // never moves what is on screen.
                        final int split = history.splitAt(list);
                        final ({String? short, String text})? start =
                            local != null
                            ? (text: onAnotherDevice(local), short: null)
                            : atStart && thread == null
                            ? conversationStart
                            : null;
                        // The oldest row's divider says where history
                        // starts; only an empty chat says it alone.
                        final ({String? short, String text})? alone =
                            list.isEmpty ? start : null;
                        @Dependencies([
                          currentChat,
                          chatRooms,
                          shownRooms,
                          chatOffline,
                          ChatHistory,
                          Composer,
                          MessageActions,
                          MessageDialogs,
                          MessageSelection,
                        ])
                        Widget row(int i) {
                          final (String, String) key = (
                            list[i].roomId,
                            list[i].id,
                          );
                          return ProviderScope(
                            key: ValueKey(key),
                            overrides: [
                              currentRowKeyProvider.overrideWithValue(key),
                            ],
                            child: MessageArrival(
                              arrival: history.anchors.arrivals[key],
                              child: const MessageRow(),
                            ),
                          );
                        }

                        const edge = EdgeInsets.symmetric(horizontal: 16);
                        // Networks the chat goes on without (#518).
                        final Missing? without = paging
                            ? null
                            : olderMissing(missing, [
                                // What did not load at all is said above.
                                for (final r in routes)
                                  if (!unloaded.containsKey(r.roomId)) r,
                              ]);
                        return RepaintBoundary(
                          child: NotificationListener<ScrollMetricsNotification>(
                            onNotification: (_) {
                              history.holdBottom();
                              scheduleMicrotask(history.fillUp);
                              follow();
                              return false;
                            },
                            // Bubbles size to the pane, not the window.
                            child: LayoutBuilder(
                              builder: (_, box) {
                                return TimelinePane(
                                  width: box.maxWidth,
                                  start: start,
                                  // Formatted on two lines to keep this change small beside others.
                                  child: TimeReveal(
                                    onHeld: history.touch,
                                    // Bubbles and buttons take their own taps;
                                    // what is left is the background's.
                                    child: GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      excludeFromSemantics: true,
                                      onTap: history.unlight,
                                      child: CustomScrollView(
                                        controller: scroll,
                                        scrollBehavior: UnfadedScrollbar.none(
                                          c,
                                        ),
                                        reverse: true,
                                        physics: _Pinned(history.pinned),
                                        center: center,
                                        slivers: [
                                          // The newest message sits clear of the controls and
                                          // of the eased edge above them.
                                          // Laid out after what is below
                                          // the centre, so it knows how
                                          // much that is.
                                          SliverLayoutBuilder(
                                            builder: (_, at) => SliverToBoxAdapter(
                                              child: SizedBox(
                                                height: math.max(
                                                  under + _edge,
                                                  (controls.floor ?? 0) -
                                                      at.precedingScrollExtent,
                                                ),
                                              ),
                                            ),
                                          ),
                                          // Typing is watched here, so it
                                          // rebuilds this sliver alone.
                                          Consumer(
                                            builder: (_, ref, _) {
                                              final List<Typer> typers =
                                                  // Nobody says whether they type
                                                  // in the chat or in a thread.
                                                  thread != null
                                                  ? const []
                                                  : watchTyping(
                                                      ref,
                                                      p.routes,
                                                      chips,
                                                      shown,
                                                    ).typers;
                                              return SliverPadding(
                                                padding: edge,
                                                sliver: SliverToBoxAdapter(
                                                  // It closes as the message
                                                  // it gave way to opens, one
                                                  // motion (#25).
                                                  child: ArrivalSlot(
                                                    child: typers.isEmpty
                                                        ? null
                                                        // Each typer's own face, even when
                                                        // they sent the message above (Eli
                                                        // 12-09: "I don't know who's typing").
                                                        : TimeShift(
                                                            child: TypingBubble(
                                                              face: group
                                                                  ? TypingFaces(
                                                                      typers:
                                                                          typers,
                                                                    )
                                                                  : null,
                                                            ),
                                                          ),
                                                  ),
                                                ),
                                              );
                                            },
                                          ),
                                          SliverPadding(
                                            padding: edge,
                                            sliver: SliverList.builder(
                                              itemCount:
                                                  list.length - split - 1,
                                              itemBuilder: (c, k) =>
                                                  row(split + 1 + k),
                                            ),
                                          ),
                                          SliverPadding(
                                            key: center,
                                            padding: edge,
                                            // The oldest slot (top) shows history
                                            // loading.
                                            sliver: SliverList.builder(
                                              itemCount:
                                                  split +
                                                  1 +
                                                  (paging ||
                                                          alone != null ||
                                                          without != null
                                                      ? 1
                                                      : 0),
                                              itemBuilder: (c, k) => k <= split
                                                  ? row(split - k)
                                                  : without != null
                                                  ? NetworkNotice(
                                                      without.text,
                                                      onRetry: without.waiting
                                                          ? null
                                                          : () => unawaited(
                                                              history
                                                                  .retryOlder(),
                                                            ),
                                                    )
                                                  : alone != null && !paging
                                                  ? TimelineDivider(
                                                      start: alone,
                                                    )
                                                  : const Padding(
                                                      padding: EdgeInsets.all(
                                                        12,
                                                      ),
                                                      child: SizedBox.square(
                                                        dimension: 32,
                                                        child: FittedBox(
                                                          child: KnotLoader(),
                                                        ),
                                                      ),
                                                    ),
                                            ),
                                          ),
                                          SliverToBoxAdapter(
                                            key: oldest,
                                            child: SizedBox(height: 8 + over),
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
                      },
                    ),
                  ),
                  if (s.hasValue && !s.hasError) ...[
                    HeaderShadow(behind: behind),
                    // History fades through the message bar (#392): the
                    // ramp starts where messages meet the bar and ends
                    // partway down it, and the bar's own glass thins to
                    // match, so there is no line at the bar's edge. Only
                    // the bar is glass: with anything above it (the send
                    // label, an error, the @ menu), or with no bar,
                    // history is gone 12 px under the controls' top
                    // edge, before it could show behind their text. The
                    // ramp is there always, with no threshold to pop in
                    // at (#155), and at rest it never covers the newest
                    // message.
                    ScrollEdgeFade(
                      extent: under + (barOnTop ? 0 : _edge),
                      clearance: math.max(
                        0,
                        under - (barOnTop ? barFadeDepth : 12),
                      ),
                      overhang: under,
                    ),
                  ],
                  // Jump up (jumpdown2, P2): a tonal pill under the header that
                  // jumps to the first unread from when the chat was opened.
                  // Under it, what is new in a thread whose summary is out of
                  // sight (#236).
                  Positioned(
                    top: 8 + over,
                    left: 16,
                    right: 16,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 8,
                      children: [
                        if (gone != null)
                          Semantics(
                            liveRegion: true,
                            child: NetworkNotice(
                              gone.text,
                              floating: true,
                              onRetry: gone.waiting
                                  ? null
                                  : ref
                                        .read(
                                          roomLoadsProvider(
                                            session,
                                            p.id,
                                          ).notifier,
                                        )
                                        .retry,
                            ),
                          ),
                        if (unread > 0)
                          if (history.unreadIn(loaded.unlockView).first
                              case final first?)
                            JumpPill(
                              "$unread unread since ${clockTime(first.time)}",
                              down: unreadBelow,
                              onTap: () => unawaited(history.jumpToUnread()),
                            ),
                        AnimatedSwitcher(
                          duration: c.motion,
                          child: replies == 0
                              ? const SizedBox.shrink()
                              : Semantics(
                                  liveRegion: true,
                                  child: JumpPill(
                                    replies == 1
                                        ? "New reply in a thread"
                                        : "New replies in $replies threads",
                                    icon: Symbols.forum_rounded,
                                    onTap: history.openNewReply,
                                  ),
                                ),
                        ),
                      ],
                    ),
                  ),
                  // Jump down (stock2b, 6): a small round button at the bottom right,
                  // floating over history only while scrolled up, with a
                  // count of what came in since (Eli 12-08 19:06). It fades
                  // in and out quickly, as Beeper's does, rather than
                  // popping.
                  Positioned(
                    right: 16,
                    bottom: 36,
                    child: JumpControls(
                      personId: p.id,
                      thread: thread,
                      onTap: history.jumpDown,
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Keeps a chat that is at its newest message there on the very frame that
/// anything below it, or the message itself, changes size.
class _Pinned extends BouncingScrollPhysics {
  const new(this.pinned, {super.parent});
  final bool Function() pinned;

  @override
  _Pinned applyTo(ScrollPhysics? ancestor) =>
      _Pinned(pinned, parent: buildParent(ancestor));

  @override
  double adjustPositionForNewDimensions({
    required ScrollMetrics oldPosition,
    required ScrollMetrics newPosition,
    required bool isScrolling,
    required double velocity,
  }) => !isScrolling && pinned()
      ? newPosition.minScrollExtent
      : super.adjustPositionForNewDimensions(
          oldPosition: oldPosition,
          newPosition: newPosition,
          isScrolling: isScrolling,
          velocity: velocity,
        );
}

/// What is said of the networks a chat goes on without, and whether their
/// messages may still come.
typedef Missing = ({String text, bool waiting});

/// Which of [routes]' older messages the chat goes on without. Null when none
/// of theirs is missing.
Missing? olderMissing(IMap<String, bool> missing, Iterable<Endpoint> routes) {
  final List<Endpoint> gone = [
    for (final r in routes)
      if (missing.containsKey(r.roomId)) r,
  ];
  if (gone.isEmpty) return null;
  final String who = {for (final r in gone) r.network.label}.join(" and ");
  final bool waiting = gone.every((r) => missing[r.roomId]!);
  return (
    text: waiting
        ? "Still waiting for older messages from $who"
        : "Couldn't load older messages from $who",
    waiting: waiting,
  );
}

/// Which of [routes] have no messages to show because theirs did not load.
/// Null when all loaded.
Missing? missingMessages(
  IMap<String, Unloaded> unloaded,
  Iterable<Endpoint> routes,
) {
  final List<Endpoint> gone = [
    for (final r in routes)
      if (unloaded.containsKey(r.roomId)) r,
  ];
  if (gone.isEmpty) return null;
  final String who = {for (final r in gone) r.network.label}.join(" and ");
  final bool waiting = gone.every((r) => unloaded[r.roomId]!.waiting);
  return (
    text: waiting
        ? "Still waiting for messages from $who"
        : "Couldn't load messages from $who",
    waiting: waiting,
  );
}

/// Says that a network's messages are not here: at the top of the history, or
/// [floating] over the chat. With no [onRetry] they are still on their way,
/// and there is nothing to press.
class NetworkNotice extends StatelessWidget {
  const new(this.text, {this.onRetry, this.floating = false, super.key});
  final String text;
  final VoidCallback? onRetry;
  final bool floating;

  @override
  Widget build(BuildContext context) {
    final ThemeData look = Theme.of(context);
    final ColorScheme s = look.colorScheme;
    final Widget said = Padding(
      padding: EdgeInsets.fromLTRB(16, 4, onRetry == null ? 16 : 4, 4),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 40),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            // Still, unlike a spinner: a network may stay away for hours.
            Icon(
              onRetry == null
                  ? Symbols.hourglass_empty_rounded
                  : Symbols.error_rounded,
              size: 18,
              color: onRetry == null ? s.onSurfaceVariant : s.error,
            ),
            Flexible(
              child: Text(
                text,
                style: look.textTheme.bodyMedium?.copyWith(
                  color: s.onSurfaceVariant,
                ),
              ),
            ),
            if (onRetry case final retry?)
              TextButton(onPressed: retry, child: const Text("Try again")),
          ],
        ),
      ),
    );
    return Padding(
      // Floating, it is inset already.
      padding: EdgeInsets.symmetric(
        horizontal: floating ? 0 : 16,
        vertical: floating ? 0 : 4,
      ),
      child: floating
          ? Material(
              color: s.surfaceContainerHigh,
              elevation: 1,
              shadowColor: Colors.black,
              borderRadius: BorderRadius.circular(24),
              child: said,
            )
          : Center(child: said),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("text", text))
      ..add(ObjectFlagProperty<VoidCallback>.has("onRetry", onRetry))
      ..add(FlagProperty("floating", value: floating, ifTrue: "floating"));
  }
}
