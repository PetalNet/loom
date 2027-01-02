import "dart:async";
import "dart:convert";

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
import "../../../components/confirm_dialog.dart";
import "../../../components/identity.dart";
import "../../../shared/browser_menu.dart";
import "../../../shared/clock.dart";
import "../../networks/registry.dart";
import "../../people/application/address_book.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";
import "../../settings/presentation/chat_preferences.dart";
import "../application/chat.dart";
import "../application/composer.dart";
import "../application/derived.dart";
import "../application/message_actions.dart";
import "../application/message_selection.dart";
import "../application/timeline_row.dart";
import "../domain/agent_parts.dart";
import "../domain/agent_run.dart";
import "../domain/sender_label.dart";
import "agent_turn.dart";
import "chat_history.dart";
import "chat_visuals.dart";
import "hover_actions.dart";
import "message_content.dart";
import "message_dialogs.dart";
import "message_parts.dart";
import "photo_stack.dart";
import "piece_view.dart";
import "reaction_people.dart";
import "reaction_pills.dart";
import "row_anchors.dart";
import "selectable_row.dart";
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
  shownRooms,
  chatRooms,
  chatOffline,
  ChatHistory,
  Composer,
  MessageActions,
  MessageDialogs,
  MessageSelection,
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
        rooms: ref.watch(shownRoomsProvider),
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
  MessageSelection,
])
class _MessageRow extends ConsumerWidget {
  const new(this.row, {required this.offline});
  final TimelineRow row;
  final bool offline;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final (String personId, bool channel, bool agentChat) = ref.watch(
      currentChatProvider.select(
        (c) => (
          c.person.id,
          c.person.kind == Kind.channels,
          c.person.agent || c.person.kind == Kind.agents,
        ),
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
    // The menu's quick reactions, as far as three fit on the hover bar.
    final IList<String> saved = ref.watch(
      controlProvider(
        session,
      ).select((prefs) => reactionsFor(prefs, roomScope(e.roomId)).quick.lock),
    );
    final List<String>? choices = actions
        .chat(e.roomId)
        .reactions(actions.network(e.roomId));
    final List<String> quick =
        r.reactions == false ||
            e.delivery == Delivery.queued ||
            !actions.reacts(e)
        ? const []
        : (choices == null
                  ? saved
                  : {...saved.where(choices.contains), ...choices})
              .take(3)
              .toList();
    final bool emoji = isEmojiOnly(e);
    final (String, String) key = (e.roomId, e.id);
    final List<MessageLink> links = messageLinks(e, actions.chat(e.roomId));
    // An earlier photo of a stack: the stack's last row draws it (#399).
    if (r.folded) return SizedBox.shrink(key: anchors.rows[key]);
    final IList<Event>? stack = r.stack;
    // A stack's caption and reply are its first photo's, and so is what acts
    // on the caption.
    final Event head = stack?.first ?? e;
    final bool captioned =
        stack != null && (head.media?.caption?.trim().isNotEmpty ?? false);
    final whole = captioned ? head : e;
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
    final bool isFirstBubble =
        above == null ||
        above.delivery ||
        above.retry != null ||
        (prev != null && (prev.reactions.isNotEmpty || prev.thread != null));
    final bool isLastBubble =
        !joinsNext ||
        below.delivery ||
        below.retry != null ||
        taps.isNotEmpty ||
        e.thread != null;
    final bool agent =
        !own &&
        e.sender != null &&
        ref.watch(
          addressBookProvider(session)
              .select((book) => book.isAgentUser(e.sender!)),
        );
    // The image owns its corners. Captions in an agent conversation
    // sit below the tile, outside the prompt's coloured surface.
    final bool agentPhoto =
        (agent || own && agentChat) &&
        head.delivery != Delivery.failed &&
        head.share == null &&
        !isSticker(head) &&
        isPicture(head);
    final BorderRadius corners = agentPhoto
        ? BorderRadius.circular(12)
        : bubbleCornersFor(
            c,
            own: own,
            first: isFirstBubble,
            last: isLastBubble,
          );
    // The quote is left out only when a line joins this row to the one right
    // above: the original, or another reply to it.
    final ReplyQuote? quote = r.line.into == null ? head.reply : null;
    // What is under a bubble stays clear of a line going on down past it.
    double beside(LineSide side, [double otherwise = 15]) =>
        r.line.onward == side
        ? ThreadLine.clear(gutter: r.groupRoom)
        : otherwise;
    final double ownStart = beside(LineSide.start);
    final double theirEnd = beside(LineSide.end);
    // Runs sit 2 dp apart, runs 8 dp.
    final double gap = prev == null
        ? 0
        : firstInRun || divider != null
        ? 8
        : 2;
    final List<Event> picks = [
      for (final m in stack ?? [e])
        if (selectable(m)) m,
    ];
    final bool selecting = ref.watch(
      messageSelectionProvider.select((s) => s.isNotEmpty),
    );
    final bool editorial =
        agent &&
        !emoji &&
        e.media == null &&
        e.share == null &&
        e.poll == null &&
        (e.kind == "text" || e.kind == "notice");
    final double width = editorial
        ? (TimelinePane.widthOf(c) - 32).clamp(160.0, 840.0)
        : bubbleMax(c, TimelinePane.widthOf(c));
    @Dependencies([currentChat, ChatHistory])
    Widget turn(Widget content) {
      if (!editorial) return content;
      final String? target = e.eventId;
      final AgentRun? run = AgentRun.read(
        e,
        ref.read(addressBookProvider(session)).isAgentUser,
      );
      final bool supportsUndo =
          run != null &&
          target != null &&
          AgentParts(e).revert &&
          ref.watch(
            currentChatProvider.select((chat) => chat.thread == null),
          ) &&
          session is AgentMessages &&
          ref.watch(
            roomMapProvider(session)
                .select((rooms) => rooms.value?[e.roomId]?.encrypted == true),
          );
      Future<bool> revert(bool clear) async {
        if (!supportsUndo ||
            !await c.confirm(
              title: clear ? "Clear staged undo?" : "Undo to here?",
              action: clear ? "Clear" : "Stage undo",
              note: clear ? "Ask the agent to restore the staged changes." : "The agent may restore files to this point. This does not commit the undo.",
              subject: Text(
                e.body,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
            ) ||
            !c.mounted ||
            !ref.read(addressBookProvider(session)).isAgentUser(e.sender!) ||
            ref.read(roomMapProvider(session)).value?[e.roomId]?.encrypted !=
                true ||
            !ref.read(timelineListProvider(session, personId)).contains(e)) {
          return false;
        }
        await (session as AgentMessages).sendAgentMessage(
          roomId: e.roomId,
          body: clear ? "Clear staged undo" : "Stage undo to this turn",
          field: "dev.petalnet.loom.control",
          data: jsonEncode({
            "v": 1,
            "action": clear ? "revert_clear" : "revert_stage",
            "event_id": target,
          }),
          replyTo: target,
        );
        return true;
      }

      return AgentTurn(
        key: ValueKey((e.roomId, e.id)),
        event: e,
        run: run,
        revert: supportsUndo ? revert : null,
        onReact: selecting || !actions.reacts(e) || r.reactions == false
            ? null
            : () => dialogs.openEmoji(e),
        selecting: selecting,
        child: e.agentParts != null && e.eventId != null && !selecting
            ? PieceView(e, content, key: ValueKey(e.agentParts))
            : content,
      );
    }

    return SelectableRow(
      events: picks,
      child: Padding(
        key: anchors.rows[key],
        padding: EdgeInsets.only(top: gap),
        child: ThreadLine(
          line: r.line,
          own: own,
          quotesOwn:
              quote != null && _quotesMe(quote, r.original, session.userId()),
          quote: quote == null ? null : anchors.quotes[key] ??= GlobalKey(),
          gutter: r.groupRoom,
          gap: gap,
          buildRow: (bubbleKey, faceKey) => Column(
            crossAxisAlignment: own
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.start,
            children: [
              ?divider,
              if (quote != null)
                _QuotePill(
                  quote,
                  r,
                  start: anchors.quotes[key] ??= GlobalKey(),
                ),
              // A 1:1 header already says who it is.
              if (face && firstInRun)
                if (agent) agentByline(e, faceKey) else SenderName(e),
              // A lit bubble's highlight gets room of its own, or it would run
              // over the bubbles 2 dp away.
              TickedLine(
                events: picks,
                own: own,
                child: AnimatedPadding(
                  duration: c.withTheme(_Lit.fade),
                  padding: EdgeInsets.symmetric(
                    vertical: r.flash ? _Lit.pad : 0,
                  ),
                  // Its time waits past the edge for a sideways swipe (#400).
                  child: withFace(
                    time: writtenClock(e),
                    status: status,
                    own: own,
                    face: face,
                    faceKey: faceKey,
                    shown: !agent && !joinsNext,
                    e: e,
                    child: SwipeToReply(
                      own: own,
                      channel: channel,
                      onReply: carries(e.roomId, (r) => r.replies)
                          ? () => composer.startReply(aim?.photo ?? whole)
                          : null,
                      child: Builder(
                        builder: (bubble) => HoverActions(
                          own: own,
                          off: selecting,
                          narrow: TimelinePane.widthOf(c) < 600,
                          time: status == null
                              ? writtenClock(e)
                              : "${writtenClock(e)} · $status",
                          quick: quick,
                          onQuick: (emoji) => unawaited(
                            actions.react(aim?.photo ?? whole, emoji),
                          ),
                          onReact: r.reactions == false
                              ? null
                              : (at) => dialogs.openEmoji(
                                  aim?.photo ?? whole,
                                  at: at,
                                ),
                          onReply: carries(e.roomId, (r) => r.replies)
                              ? () => composer.startReply(aim?.photo ?? whole)
                              : null,
                          onThread: actions.threads(e)
                              ? () => history.openThreadOf(aim?.photo ?? whole)
                              : null,
                          onMore: (at) => dialogs.openMenu(
                            aim?.photo ?? whole,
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
                            onLongPress: () => dialogs.openMenu(
                              whole,
                              from: _onScreen(bubble),
                            ),
                            child: GestureDetector(
                              onTap: () => dialogs.tap(whole),
                              // Loom's menu, not the browser's too.
                              onSecondaryTapDown: (_) => skipBrowserMenu(),
                              onSecondaryTapUp: (d) => dialogs.openMenu(
                                whole,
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
                                  maxWidth: width,
                                  own: own,
                                  first: isFirstBubble,
                                  last: isLastBubble,
                                  tile:
                                      agentPhoto ||
                                      editorial ||
                                      isTile(e) && !captioned ||
                                      emoji && e.delivery != Delivery.failed,
                                  // Rounded corners would cut into the glyphs,
                                  // and into a story's line; a share's card
                                  // rounds itself.
                                  clip:
                                      !agentPhoto &&
                                      !editorial &&
                                      !emoji &&
                                      e.share == null,
                                  flush:
                                      links.isNotEmpty ||
                                      isAttachment(e) ||
                                      e.share != null,
                                  failed: e.delivery == Delivery.failed,
                                  mention: e.mentionsMe,
                                  child: turn(
                                    MessageContent(
                                      head,
                                      editorial: editorial || agentPhoto,
                                      maxWidth: width,
                                      links: links,
                                      corners: corners,
                                      onMenu: (p) => dialogs.openMenu(
                                        head,
                                        from: _onScreen(bubble),
                                        at: p & Size.zero,
                                      ),
                                      stack: stack == null
                                          ? null
                                          : PhotoStack(
                                              photos: stack.unlockView,
                                              // A captioned bubble rounds what is
                                              // in it.
                                              corners: captioned && !agentPhoto
                                                  ? BorderRadius.zero
                                                  : corners,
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
                  ),
                ),
              ),
              // A stack shows each of its photos' reactions under it.
              for (final m in stack ?? [e])
                ReactionPills(
                  key: ValueKey(("reactions", m.id)),
                  // Each pill has its own gaps, the one beside it included.
                  padding: EdgeInsetsDirectional.only(
                    start: own ? ownStart - Tapbacks.beside : (face ? 51 : 15),
                    end: own ? 4 : theirEnd - Tapbacks.beside,
                  ),
                  roomId: m.roomId,
                  personId: personId,
                  loadMembers: actions.chat(m.roomId).members,
                  entries: tapbacksOf(m),
                  own: own,
                  onInspect: (k) => unawaited(dialogs.whoReacted(m, k)),
                  onToggle: actions.reacts(m)
                      ? (k) => unawaited(actions.react(m, k))
                      : null,
                ),
              if (below.retry case (:final on, :final reaction))
                TapbackRetry(
                  bad: reaction,
                  onRetry: (k) => unawaited(actions.retry(on, reaction: k)),
                ),
              if (whole.edited)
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
                  padding: EdgeInsetsDirectional.only(
                    start: own ? beside(LineSide.start, 0) : (face ? 36 : 0),
                    end: own ? 0 : beside(LineSide.end, 0),
                  ),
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
                    own ? ownStart : (face ? 47 : 11),
                    0,
                    own ? 0 : theirEnd,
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
                            "Read ${clockTime(DateTime.fromMillisecondsSinceEpoch(ts.toInt()))}",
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
    final double clear = ThreadLine.clear(gutter: row.groupRoom);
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
      indent: row.line.into == LineSide.start ? clear : 0,
      endIndent: row.line.into == LineSide.end ? clear : 0,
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

/// Whether [quote] is of a message of yours ([me]).
bool _quotesMe(ReplyQuote quote, Event? original, String me) =>
    quote.sender == me || (quote.sender == null && original?.sender == me);

/// The original a reply answers, above it on the original's side: yours
/// at the end, theirs at the start beside the face column, as wide as a
/// bubble may be. Tapping it jumps to the original when it is loaded.
@Dependencies([currentChat, ChatHistory])
class _QuotePill extends ConsumerWidget {
  const new(this.quote, this.row, {required this.start});
  final ReplyQuote quote;
  final TimelineRow row;

  /// Anchors where the reply line starts: the original's face in the face
  /// column, else this pill.
  final GlobalKey start;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final (String peerName, bool inChat) = ref.watch(
      currentChatProvider.select((c) => (c.person.name, c.thread == null)),
    );
    final Event? original = row.original;
    final String me = session.userId();
    final bool mine = _quotesMe(quote, original, me);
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
        key: mine || !row.groupRoom ? start : null,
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
    if (!row.groupRoom) {
      return Align(alignment: AlignmentDirectional.centerStart, child: pill);
    }
    // In a group the original's small face stands in the face column
    // beside the pill, where the line starts (threads4, Beeper).
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        SizedBox(
          width: 36,
          child: Padding(
            padding: const EdgeInsetsDirectional.only(start: 5, bottom: 13),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: SizedBox(
                key: start,
                child: SenderFace(
                  name: name ?? "",
                  avatar: original?.senderAvatar,
                  size: 18,
                ),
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
      ..add(DiagnosticsProperty<GlobalKey>("start", start))
      ..add(DiagnosticsProperty<TimelineRow>("row", row));
  }
}
