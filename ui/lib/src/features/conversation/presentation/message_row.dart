import "dart:async";

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        DoubleProperty,
        FlagProperty,
        ObjectFlagProperty,
        StringProperty;
import "package:flutter/gestures.dart" show PointerDeviceKind;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";
import "package:riverpod_annotation/experimental/scope.dart";

import "../../../app/theme.dart";
import "../../../components/ago.dart";
import "../../../components/identity.dart";
import "../../../shared/browser_menu.dart";
import "../../../shared/clock.dart";
import "../../networks/registry.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";
import "../application/chat.dart";
import "../application/composer.dart";
import "../application/derived.dart";
import "../application/message_actions.dart";
import "../application/timeline_row.dart";
import "../domain/sender_label.dart";
import "chat_history.dart";
import "chat_visuals.dart";
import "hover_actions.dart";
import "message_content.dart";
import "message_dialogs.dart";
import "message_parts.dart";
import "photo_stack.dart";
import "reaction_people.dart";
import "reaction_pills.dart";
import "row_anchors.dart";
import "sender_face.dart";
import "tapback.dart";
import "thread_summary.dart";
import "time_reveal.dart";
import "timeline_divider.dart";

/// The pane a chat's rows sit in: how wide it is, and where history stops,
/// for the oldest row's divider, once that's known.
class TimelinePane extends InheritedWidget {
  const new({
    required this.width,
    required this.start,
    required super.child,
    super.key,
  });
  final double width;
  final HistoryStart? start;

  /// The width bubbles size to, for a row under the timeline.
  static double widthOf(BuildContext c) =>
      c.dependOnInheritedWidgetOfExactType<TimelinePane>()?.width ?? 0;

  static HistoryStart? startOf(BuildContext c) =>
      c.dependOnInheritedWidgetOfExactType<TimelinePane>()?.start;

  @override
  bool updateShouldNotify(TimelinePane old) =>
      width != old.width || start != old.start;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DoubleProperty("width", width))
      ..add(StringProperty("start", start?.text));
  }
}

bool _sameRun(Event? a, Event? b) =>
    a != null &&
    b != null &&
    a.delivery != Delivery.system &&
    b.delivery != Delivery.system &&
    a.delivery != Delivery.failed &&
    b.delivery != Delivery.failed &&
    (a.delivery == Delivery.received) == (b.delivery == Delivery.received) &&
    a.sender != null &&
    a.sender == b.sender &&
    a.roomId == b.roomId &&
    sameRunTime(a.time, b.time);

/// Where [c]'s widget is on screen.
Rect _onScreen(BuildContext c) {
  final box = c.findRenderObject()! as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}

/// One message row under its own [ProviderScope] (#291), drawn from its
/// [TimelineRow]: it rebuilds only when that changes, not with the rest of
/// the chat.
@Dependencies([
  currentChat,
  currentRowKey,
  shownRoom,
  chatRooms,
  chatOffline,
  ChatHistory,
  Composer,
  MessageActions,
  MessageDialogs,
])
class MessageRow extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final (String personId, ThreadRef? thread) = ref.watch(
      currentChatProvider.select((c) => (c.person.id, c.thread)),
    );
    final RowKey key = ref.watch(currentRowKeyProvider);
    final TimelineRow? r = ref.watch(
      timelineRowsProvider(
        session,
        personId,
        room: ref.watch(shownRoomProvider),
        thread: thread,
      ).select((rows) => rows[key]),
    );
    // Only a message on its way says it is waiting for a connection (#458).
    final bool offline =
        (r?.below.delivery ?? false) && ref.watch(chatOfflineProvider);
    if (r == null) return const SizedBox.shrink();
    // Slides with every other row when times are swiped into view (#400).
    return TimeShift(child: _MessageRow(r, offline: offline));
  }
}

@Dependencies([
  currentChat,
  chatRooms,
  ChatHistory,
  Composer,
  MessageActions,
  MessageDialogs,
])
class _MessageRow extends ConsumerWidget {
  const new(this.row, {required this.offline});
  final TimelineRow row;
  final bool offline;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final (String personId, bool channel) = ref.watch(
      currentChatProvider.select(
        (c) => (c.person.id, c.person.kind == Kind.channels),
      ),
    );
    // A new registry can change what every adapter allows (link previews,
    // members).
    ref.watch(networkRegistryProvider(session));
    final HistoryStart? start = TimelinePane.startOf(c);
    final Composer composer = ref.watch(composerProvider.notifier);
    final MessageActions actions = ref.watch(messageActionsProvider.notifier);
    final bool Function(String room, bool Function(RoomSummary) feature)
    carries = actions.carries;
    final MessageDialogs dialogs = ref.watch(messageDialogsProvider.notifier);
    final TimelineRow r = row;
    final Event e = r.event;
    final Event? prev = r.prev;
    final Widget? divider = _dividerAbove(r, start);
    final ChatHistory history = ref.watch(chatHistoryProvider.notifier);
    if (e.delivery == Delivery.system) {
      return _Notice(
        e,
        divider,
        summary: history.anchors.summaries[(e.roomId, e.id)] ??= GlobalKey(),
        onThread: () => history.openThreadOf(e),
      );
    }
    final RowAnchors anchors = history.anchors;
    final Event? next = r.next;
    final own = e.delivery != Delivery.received;
    final (String, String) key = (e.roomId, e.id);
    final List<MessageLink> links = messageLinks(e, actions.chat(e.roomId));
    // An earlier photo of a stack: the stack's last row draws it (#399).
    if (r.folded) return SizedBox.shrink(key: anchors.rows[key]);
    final IList<Event>? stack = r.stack;
    // What acts on the whole row goes to the photo the pointer means.
    final StackAim? aim = stack == null
        ? null
        : anchors.aims[key] ??= StackAim();
    // Who wrote what (stock2 5-7, Beeper): the name above the first bubble
    // of a run, the face beside its last.
    final bool face = !own && r.groupRoom;
    final bool firstInRun = !_sameRun(prev, e);
    final bool joinsNext = _sameRun(e, next);
    final List<TapbackEntry> taps = tapbacksOf(e);
    final RowFooter below = r.below;
    // Identity still groups names and faces across a footer; only the two
    // edges on either side of it untuck.
    final RowFooter? above = firstInRun ? null : r.above;
    final Map<String, RowReader> names = {
      for (final x in r.readers) x.receipt.userId: x,
    };
    // Sent, delivered or read, shown with the time (#400). A stack with a
    // photo still on its way, or one that failed, says that under it instead.
    final String? status =
        stack != null &&
            stack.any(
              (m) =>
                  m.delivery == Delivery.queued ||
                  m.delivery == Delivery.failed,
            )
        ? null
        : sentStatus(e, r.read);
    final BorderRadius corners = bubbleCorners(
      own: own,
      first:
          above == null ||
          above.delivery ||
          above.retry != null ||
          (prev != null && (prev.reactions.isNotEmpty || prev.thread != null)),
      last:
          !joinsNext ||
          below.delivery ||
          below.retry != null ||
          taps.isNotEmpty ||
          e.thread != null,
    );
    return Padding(
      key: anchors.rows[key],
      // Runs sit 2 dp apart, runs 8 dp.
      padding: EdgeInsets.only(
        top: prev == null
            ? 0
            : firstInRun || divider != null
            ? 8
            : 2,
      ),
      child: ThreadLine(
        into: r.line.into,
        onward: r.line.onward,
        hook: r.line.hook,
        ring: own,
        loop: r.loop,
        // Your reply's pill face starts the line (threadsend1).
        from:
            own &&
                !r.line.into &&
                (r.line.onward || e.reply != null && r.groupRoom)
            ? anchors.faces[key] ??= GlobalKey()
            : null,
        x: 14,
        reach: 16,
        gap: prev == null
            ? 0
            : firstInRun || divider != null
            ? 8
            : 2,
        buildRow: (bubbleKey) => Column(
          crossAxisAlignment: own
              ? CrossAxisAlignment.end
              : CrossAxisAlignment.start,
          children: [
            ?divider,
            // A preview repeats the target only when it isn't right above.
            if (e.reply case final q? when !r.originalAbove)
              _QuotePill(
                q,
                r,
                face: r.groupRoom ? anchors.faces[key] ??= GlobalKey() : null,
              ),
            // A 1:1 header already says who it is.
            if (face && firstInRun) SenderName(e),
            // A lit bubble's highlight gets room of its own, or it would run
            // over the bubbles 2 dp away.
            AnimatedPadding(
              duration: c.withTheme(_Lit.fade),
              padding: EdgeInsets.symmetric(vertical: r.flash ? _Lit.pad : 0),
              // Its time waits past the edge for a sideways swipe (#400).
              child: withFace(
                time: writtenClock(e),
                status: status,
                own: own,
                face: face,
                shown: !joinsNext,
                e: e,
                child: SwipeToReply(
                  own: own,
                  channel: channel,
                  onReply: carries(e.roomId, (r) => r.replies)
                      ? () => composer.startReply(aim?.photo ?? e)
                      : null,
                  child: Builder(
                    builder: (bubble) => HoverActions(
                      own: own,
                      narrow: TimelinePane.widthOf(c) < 600,
                      time: status == null
                          ? writtenClock(e)
                          : "${writtenClock(e)} · $status",
                      onReact: r.reactions == false
                          ? null
                          : (at) => dialogs.openEmoji(aim?.photo ?? e, at: at),
                      onReply: carries(e.roomId, (r) => r.replies)
                          ? () => composer.startReply(aim?.photo ?? e)
                          : null,
                      onThread: actions.threads(e)
                          ? () => history.openThreadOf(aim?.photo ?? e)
                          : null,
                      onMore: (at) => dialogs.openMenu(
                        aim?.photo ?? e,
                        from: _onScreen(aim?.cell ?? bubble),
                        at: at,
                      ),
                      onLeave: aim?.clear,
                      child: GestureDetector(
                        // A finger's hold; a mouse's
                        // press-and-drag selects text.
                        supportedDevices: const {
                          PointerDeviceKind.touch,
                          PointerDeviceKind.stylus,
                          PointerDeviceKind.invertedStylus,
                          PointerDeviceKind.unknown,
                        },
                        onLongPress: () =>
                            dialogs.openMenu(e, from: _onScreen(bubble)),
                        child: GestureDetector(
                          onTap: () => dialogs.tap(e),
                          // Loom's menu, not the browser's too.
                          onSecondaryTapDown: (_) => skipBrowserMenu(),
                          onSecondaryTapUp: (d) => dialogs.openMenu(
                            e,
                            from: _onScreen(bubble),
                            at: d.globalPosition & Size.zero,
                          ),
                          child: _Lit(
                            on: r.flash,
                            corners: corners,
                            child: messageBubble(
                              c,
                              key: bubbleKey,
                              corners: corners,
                              maxWidth: bubbleMax(c, TimelinePane.widthOf(c)),
                              own: own,
                              tile: isTile(e),
                              flush: links.isNotEmpty || isAttachment(e),
                              failed: e.delivery == Delivery.failed,
                              mention: e.mentionsMe,
                              child: stack == null
                                  ? MessageContent(
                                      e,
                                      links: links,
                                      corners: corners,
                                      onMenu: (p) => dialogs.openMenu(
                                        e,
                                        from: _onScreen(bubble),
                                        at: p & Size.zero,
                                      ),
                                    )
                                  : PhotoStack(
                                      photos: stack.unlockView,
                                      corners: corners,
                                      arrival: anchors.joins[key],
                                      aim: aim,
                                      onOpen: (photo) => unawaited(
                                        dialogs.openLightbox(photo),
                                      ),
                                      onMenu: (photo, cell, pointer) =>
                                          unawaited(
                                            dialogs.openMenu(
                                              photo,
                                              from: _onScreen(cell),
                                              at: pointer == null
                                                  ? null
                                                  : pointer & Size.zero,
                                            ),
                                          ),
                                    ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // A stack shows each of its photos' reactions under it.
            for (final (m, pills) in [
              for (final m in stack ?? [e]) (m, tapbacksOf(m)),
            ])
              if (pills.isNotEmpty)
                Padding(
                  padding: EdgeInsetsDirectional.fromSTEB(
                    own ? 15 : (face ? 51 : 15),
                    4,
                    own ? 4 : 15,
                    0,
                  ),
                  child: ReactionPills(
                    roomId: m.roomId,
                    personId: personId,
                    loadMembers: actions.chat(m.roomId).members,
                    entries: pills,
                    own: own,
                    onInspect: (k) => unawaited(dialogs.whoReacted(m, k)),
                    onToggle: actions.reacts(m)
                        ? (k) => unawaited(actions.react(m, k))
                        : null,
                  ),
                ),
            if (below.retry case (:final on, :final reaction))
              TapbackRetry(
                bad: reaction,
                onRetry: (k) => unawaited(actions.retry(on, reaction: k)),
              ),
            if (e.edited)
              Padding(
                padding: EdgeInsetsDirectional.fromSTEB(
                  face ? 51 : 15,
                  3,
                  15,
                  0,
                ),
                child: Text(
                  "Edited",
                  style: type(12, FontWeight.w500, c.muted),
                ),
              ),
            // A stack has the thread of each of its photos under it too.
            for (final m in stack ?? [e])
              Padding(
                key: ValueKey(("thread", m.id)),
                padding: EdgeInsetsDirectional.only(start: face ? 36 : 0),
                child: ThreadSummaryPill(
                  key: history.anchors.summaries[(m.roomId, m.id)] ??=
                      GlobalKey(),
                  m.thread,
                  alignment: own
                      ? AlignmentDirectional.centerEnd
                      : AlignmentDirectional.centerStart,
                  onTap: () => history.openThreadOf(m),
                ),
              ),
            if (below.delivery)
              Padding(
                padding: EdgeInsetsDirectional.fromSTEB(
                  own ? 15 : (face ? 47 : 11),
                  0,
                  own ? 0 : 15,
                  0,
                ),
                child: DeliveryLine(
                  // A stack is still sending while any photo in it is.
                  event:
                      stack
                          ?.where((m) => m.delivery == Delivery.queued)
                          .firstOrNull ??
                      e,
                  readers: [for (final x in r.readers) x.receipt],
                  names: (id) => names[id]?.name ?? id,
                  offline: offline,
                  onSeenBy: () => unawaited(
                    showSeenBy(
                      c,
                      readers: [for (final x in r.readers) x.receipt.userId],
                      readAt: (id) => switch (names[id]?.receipt.ts) {
                        null => null,
                        final BigInt ts =>
                          "Read ${clock(DateTime.fromMillisecondsSinceEpoch(ts.toInt()))}",
                      },
                      room: actions.chat(e.roomId).members ? e.roomId : null,
                      known: {
                        for (final x in r.readers)
                          x.receipt.userId: (name: x.name, avatar: x.avatar),
                      },
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<TimelineRow>("row", row))
      ..add(FlagProperty("offline", value: offline, ifTrue: "offline"));
  }
}

/// The divider above [r], if it gets one (see [gapAbove]). The "New" line
/// (#250) is that same divider, so it joins the day or the network changing
/// at the same row and two dividers never touch (#371).
Widget? _dividerAbove(TimelineRow r, HistoryStart? start) {
  _RowDivider? divider({required bool fresh}) {
    final TimelineGap? gap = gapAbove(
      r.prev,
      r.event,
      merged: r.merged,
      start: start,
      replies: switch (r.startsReplies) {
        final int count? when count > 0 => (
          text: repliesLabel(count),
          short: null,
        ),
        _ => null,
      },
      fresh: fresh,
    );
    return gap == null ? null : _RowDivider(r, gap);
  }

  final _RowDivider? rest = divider(fresh: false);
  final NewLine? line = r.newLine;
  if (line == null) return rest;
  final _RowDivider? fresh = divider(fresh: true);
  // The top of all history is its start, never new.
  if (fresh == null || !fresh.gap.fresh) return rest;
  return NewLineFold(
    shown: line.shown,
    line: fresh,
    rest: rest,
    arrival: line.opens,
  );
}

/// The divider above a row (see [gapAbove]).
class _RowDivider extends ConsumerWidget {
  const new(this.row, this.gap);
  final TimelineRow row;
  final TimelineGap gap;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final Control? controls = currentControls(c);
    return TimelineDivider(
      start: gap.start,
      network: gap.network
          ? (
              mark: roomMark(controls, row.event.roomId, row.network, 16),
              label:
                  controls?.label(row.event.roomId, row.network.label) ??
                  row.network.label,
            )
          : null,
      day: gap.day
          ? dayLabel(row.event.time, ref.watch(nowProvider(Tick.day)))
          : null,
      fresh: gap.fresh,
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<TimelineRow>("row", row))
      ..add(DiagnosticsProperty<TimelineGap>("gap", gap));
  }
}

/// A quiet line of text for what isn't a message: a room change (#241),
/// a call (#254), or a message that can't be read here.
class _Notice extends StatelessWidget {
  const new(
    this.event,
    this.divider, {
    required this.summary,
    required this.onThread,
  });
  final Event event;
  final Widget? divider;

  /// Of the thread's summary, among the chat's anchors.
  final GlobalKey summary;

  /// Opens the thread under a removed message.
  final VoidCallback onThread;

  @override
  Widget build(BuildContext c) {
    final Event e = event;
    final text = Text(
      e.body,
      textAlign: TextAlign.center,
      style: type(13, FontWeight.w400, c.muted),
    );
    final IconData? icon = switch (e.kind) {
      "utd" => Symbols.lock_rounded,
      "state_join" => Symbols.person_add_rounded,
      "state_leave" => Symbols.person_remove_rounded,
      "state_profile" => Symbols.badge_rounded,
      "state_room" => Symbols.edit_rounded,
      "state_lock" => Symbols.shield_lock_rounded,
      "call_video" => Symbols.videocam_rounded,
      // "call" is one whose events don't say voice or video.
      "call_voice" || "call" => Symbols.call_rounded,
      _ => null,
    };
    return Column(
      children: [
        ?divider,
        Padding(
          padding: const EdgeInsets.all(8),
          child: icon != null
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 6,
                  children: [
                    Icon(icon, size: 15, color: c.muted),
                    Flexible(child: text),
                  ],
                )
              : text,
        ),
        ThreadSummaryPill(key: summary, e.thread, onTap: onThread),
      ],
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<Event>("event", event))
      ..add(DiagnosticsProperty<GlobalKey>("summary", summary))
      ..add(ObjectFlagProperty<VoidCallback>.has("onThread", onThread));
  }
}

/// The highlight around a bubble a jump went to, [pad] past its edges.
class _Lit extends StatelessWidget {
  const new({required this.on, required this.corners, required this.child});
  final bool on;

  /// The bubble's own, which the highlight's run parallel to.
  final BorderRadius corners;
  final Widget child;

  static const double pad = 6;
  static const fade = Duration(milliseconds: 300);

  @override
  Widget build(BuildContext c) => Stack(
    clipBehavior: Clip.none,
    children: [
      Positioned.fill(
        left: -pad,
        top: -pad,
        right: -pad,
        bottom: -pad,
        child: IgnorePointer(
          child: AnimatedContainer(
            duration: c.withTheme(fade),
            decoration: BoxDecoration(
              color: Theme.of(c).colorScheme.primary
                  .withValues(alpha: on ? .32 : 0),
              borderRadius:
                  corners + const BorderRadius.all(Radius.circular(pad)),
            ),
          ),
        ),
      ),
      child,
    ],
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(FlagProperty("on", value: on, ifTrue: "on"))
      ..add(DiagnosticsProperty<BorderRadius>("corners", corners));
  }
}

/// The original a reply answers, above it on the original's side: yours
/// at the end, theirs at the start beside the face column, as wide as a
/// bubble may be. Tapping it jumps to the original when it is loaded.
@Dependencies([currentChat, ChatHistory])
class _QuotePill extends ConsumerWidget {
  const new(this.quote, this.row, {this.face});
  final ReplyQuote quote;
  final TimelineRow row;

  /// Anchors the original's face, where the thread line starts.
  final GlobalKey? face;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final (String peerName, bool inChat) = ref.watch(
      currentChatProvider.select((c) => (c.person.name, c.thread == null)),
    );
    final Event? original = row.original;
    final String me = session.userId();
    final bool mine =
        quote.sender == me || (quote.sender == null && original?.sender == me);
    final String? name = replyQuoteSenderName(
      quote,
      me: me,
      groupRoom: row.groupRoom,
      original: original,
      peerName: peerName,
    );
    final pill = Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: bubbleMax(c, TimelinePane.widthOf(c)),
        ),
        child: ReplyQuoteView(
          quote: quote,
          name: mine ? null : name,
          hue: nameHue(quote.sender ?? original?.sender ?? name ?? ""),
          onTap: original != null
              ? () => unawaited(
                  ref
                      .read(chatHistoryProvider.notifier)
                      .jumpTo(original, older: row.originalOlder),
                )
              // It may be in a thread, or further back (#236).
              : inChat
              ? () => unawaited(
                  ref
                      .read(chatHistoryProvider.notifier)
                      .openQuoted(room: row.event.roomId, id: quote.eventId),
                )
              : null,
        ),
      ),
    );
    if (mine) {
      return Align(alignment: AlignmentDirectional.centerEnd, child: pill);
    }
    if (face == null) {
      return Align(alignment: AlignmentDirectional.centerStart, child: pill);
    }
    // In a group the original's small face stands in the face column
    // beside the pill, where the thread line starts (threads4, Beeper).
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        SizedBox(
          width: 36,
          child: Padding(
            padding: const EdgeInsetsDirectional.only(start: 5, bottom: 13),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: SenderFace(
                key: face,
                name: name ?? "",
                avatar: original?.senderAvatar,
                size: 18,
              ),
            ),
          ),
        ),
        Flexible(child: pill),
      ],
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<ReplyQuote>("quote", quote))
      ..add(DiagnosticsProperty<GlobalKey?>("face", face))
      ..add(DiagnosticsProperty<TimelineRow>("row", row));
  }
}
