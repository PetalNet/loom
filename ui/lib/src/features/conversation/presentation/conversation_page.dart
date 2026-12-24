// TextBubble, MessageHolder, TimestampSeparator, DeliveredIndicator, Reaction and
// ConversationTextField adapted from OpenBubbles / BlueBubbles (Apache-2.0).
// Loom supplies projected Matrix events and composer routes; see third_party/openbubbles/NOTICE.
import "dart:async";
import "dart:math" as math;

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        DoubleProperty,
        FlagProperty,
        IntProperty,
        ObjectFlagProperty,
        StringProperty,
        defaultTargetPlatform,
        kIsWeb;
import "package:flutter/gestures.dart"
    show PointerDeviceKind, kDoubleTapTimeout;
import "package:flutter/services.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";
import "package:riverpod_annotation/experimental/scope.dart";

import "../../../app/screens.dart" as screens;
import "../../../app/theme.dart";
import "../../../components/ago.dart";
import "../../../components/avatar.dart";
import "../../../components/confirm_dialog.dart";
import "../../../components/empty_state.dart";
import "../../../components/identity.dart";
import "../../../components/knot_loader.dart";
import "../../../components/network_mark.dart";
import "../../../components/photo.dart";
import "../../../components/scroll_edge_fade.dart";
import "../../../shared/browser_menu.dart";
import "../../composer/data/attachment_input.dart"
    if (dart.library.js_interop) "../../composer/data/attachment_input_web.dart";
import "../../composer/data/location.dart";
import "../../ghost/ghost_ui.dart";
import "../../inbox/application/room_reads.dart";
import "../../media/application/source_resolver.dart";
import "../../media/data/save_attachment.dart";
import "../../media/presentation/link_card.dart";
import "../../networks/chat_adapter.dart";
import "../../networks/reaction_catalog.dart" show tapbacks;
import "../../networks/registry.dart";
import "../../people/application/ignored.dart";
import "../../push/data/web_notify.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";
import "../../settings/presentation/chat_preferences.dart";
import "../../settings/presentation/route_settings_page.dart";
import "../application/chat.dart";
import "../application/composer.dart";
import "../application/derived.dart";
import "../application/timeline.dart";
import "../application/timeline_row.dart";
import "../domain/photo_stack.dart";
import "../domain/sender_label.dart";
import "bar_glass.dart";
import "body_blocks.dart";
import "body_text.dart";
import "bubble_style.dart";
import "chat_controls.dart";
import "chat_header.dart";
import "chat_visuals.dart";
import "composer_bar.dart";
import "expandable_body.dart";
import "hover_actions.dart";
import "jump_controls.dart";
import "location_card.dart";
import "message_arrival.dart";
import "message_menu.dart";
import "message_parts.dart";
import "message_text.dart";
import "network_chips.dart";
import "photo_stack.dart";
import "reaction_people.dart";
import "reaction_pills.dart";
import "select_text.dart";
import "sender_face.dart";
import "tapback.dart";
import "time_reveal.dart";
import "timeline_divider.dart";
import "typing.dart";

class Conversation extends StatelessWidget {
  const new({
    required this.session,
    required this.person,
    required this.tick,
    super.key,
    this.initialRoom,
    this.matches = const [],
  });
  final LoomSession session;
  final Contact person;
  final String? initialRoom;

  /// Search hits, newest first, identified within their original room.
  final List<(String, String)> matches;
  final VoidCallback tick;

  @override
  Widget build(BuildContext context) => ProviderScope(
    overrides: [
      currentChatProvider.overrideWithValue((
        session: session,
        person: person,
        room: initialRoom,
      )),
    ],
    child: ChatPage(this),
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(DiagnosticsProperty<Contact>("person", person))
      ..add(StringProperty("initialRoom", initialRoom))
      ..add(IntProperty("matchCount", matches.length))
      ..add(ObjectFlagProperty<VoidCallback>.has("tick", tick));
  }
}

/// A bridge protocol's network. The chat's own `networkOf` takes a room.
Network _bridgeNetwork(String protocol) => networkOf(protocol);

/// The chat inside its scope.
@Dependencies([
  currentChat,
  heard,
  PickedRoute,
  chatRoute,
  shownRoom,
  chatRooms,
  chatOffline,
  chatFailing,
  networkNames,
  chatAdapter,
  chatControls,
  Composer,
])
class ChatPage extends ConsumerStatefulWidget {
  const new(this.chat, {super.key});
  final Conversation chat;

  @override
  ConsumerState<ChatPage> createState() => _ConversationState();
}

class _ConversationState extends ConsumerState<ChatPage> {
  late Endpoint route = ref.read(chatRouteProvider);
  String? get _visibleRoom => ref.read(shownRoomProvider);

  // All per-row derivations, unread boundaries, pagination triggers and
  // automatic receipts must agree on which messages are actually visible.
  TimelineListProvider get _visibleTimeline => timelineListProvider(
    widget.chat.session,
    widget.chat.person.id,
    room: _visibleRoom,
  );
  String? _shownRoom;

  /// The shown timeline's subscription: the rows' keys and the unread and
  /// receipt bookkeeping follow it outside build, and it moves with the
  /// shown room.
  ProviderSubscription<IList<Event>>? _timelineSub;

  void _listenTimeline() {
    _timelineSub?.close();
    _timelineSub = ref.listenManual(_visibleTimeline, (prev, next) {
      _noteArrivals(prev, next);
      _indexRows(next.unlockView);
      _onTimeline(next.unlockView);
    });
    _indexRows(_timelineSub!.read().unlockView);
  }

  /// Messages that came in on this frame, which their rows ease in (#25).
  final _arrivals = <(String, String), Arrival>{};

  /// Photos that came in on this frame and join a stack already on screen
  /// (#399), by the stack's row: the stack plays those itself.
  final _joins = <(String, String), Arrival>{};

  /// Which photo of a stack the pointer means, by the stack's row.
  final _aims = <(String, String), StackAim>{};

  void _noteArrivals(IList<Event>? prev, IList<Event> next) {
    if (prev == null) return;
    (String, String) key(Event e) => (e.roomId, e.id);
    final keys = arrivedKeys(
      prev.map(key).toList(),
      next.map(key).toList(),
    );
    if (keys.isEmpty) return;
    // Worked out from the new list itself: the rows derived from it are not
    // yet rebuilt when this hears of it.
    final list = next.unlockView;
    final at = {
      for (final (i, e) in list.indexed)
        if (keys.contains(key(e))) i,
    };
    // An earlier photo of a stack takes no room: the stack's row, which
    // came in with it, shows it.
    final folded = <int>{};
    // New photos joining ones already on screen, by the stack's row. That
    // row is not new, so the stack moves them in itself (#399).
    final joins = <int, int>{};
    for (final MapEntry(key: first, value: count) in photoStacks(
      list,
    ).entries) {
      final last = first + count - 1;
      if (!at.contains(last)) continue;
      final joined = [
        for (var i = first; i <= last; i++)
          if (at.contains(i)) i,
      ];
      folded.addAll(joined.where((i) => i != last));
      if (joined.length < count) joins[last] = joined.length;
    }
    final arrived = [
      for (final i in at)
        if (!folded.contains(i))
          if (joins[i] case final joined?)
            _joins[key(list[i])] = Arrival(joined: joined)
          else
            _arrivals[key(list[i])] = Arrival(),
    ];
    // A row not built on the frame its message came in on is below the
    // fold: scrolled to later, it is already history.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final a in arrived) {
        a.expire();
      }
      _arrivals.removeWhere((_, a) => arrived.contains(a));
      _joins.removeWhere((_, a) => arrived.contains(a));
    });
  }

  /// Resets what belonged to the previously shown room once the shown room
  /// changes: a route pick, the combined-chat setting, or new routes. Those
  /// events call this; build only reads [_shownRoom].
  void _syncVisibleRoom() {
    if (_shownRoom == _visibleRoom) return;
    _shownRoom = _visibleRoom;
    _pageGeneration++;
    paging = false;
    atStart = false;
    _splitKey = null;
    _splitIndex = -1;
    unreadAtOpen = 0;
    _listenTimeline();
    seen = _timelineSub!.read().lastOrNull?.id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _view.clearCount();
      if (scroll.hasClients) scroll.jumpTo(scroll.position.minScrollExtent);
      if (ref.read(_visibleTimeline).isEmpty && !paging && !atStart) {
        unawaited(older());
      }
      _scheduleRead();
    });
  }

  EventAnnotations? get annotations => widget.chat.session is EventAnnotations
      ? widget.chat.session as EventAnnotations
      : null;
  // Held for as long as the page is open, also before its first build.
  late final ChatControls _controls = ref
      .listenManual(chatControlsProvider, (_, _) {})
      .read();
  late final Composer _composer = ref
      .listenManual(composerProvider.notifier, (_, _) {})
      .read();
  ScrollController get scroll => _controls.scroll;
  late final AppLifecycleListener _lifecycle;
  late final void Function() _stopAttachments;
  late NetworkRegistry _registry;
  ChatAdapter _chat(String room) => _registry.forRoom(room).chat;

  /// Unread count across this person's rooms when the chat opened (the
  /// SDK's count of others' messages); the pill shows until it is used or
  /// the first unread has been on screen (#28).
  int unreadAtOpen = 0;

  /// The first unread row's key, worked out when asked rather than on
  /// every build.
  GlobalKey? get firstUnread {
    final list = _timelineSub?.read().unlockView;
    if (list == null) return null;
    final i = firstUnreadIndex(list, unreadAtOpen);
    return i == null ? null : _rows[(list[i].roomId, list[i].id)];
  }

  /// The first unread is built and below the view, so the pill points down.
  bool unreadBelow = false;

  /// Hides the pill once the first unread is on screen, and turns its arrow
  /// to where that message is. A row not built yet is up in history.
  void _checkUnread() {
    if (unreadAtOpen == 0 || !mounted) return;
    final row = firstUnread?.currentContext?.findRenderObject() as RenderBox?;
    final area = _timelineArea.currentContext?.findRenderObject() as RenderBox?;
    if (area == null || !area.hasSize) return;
    if (row == null || !row.attached || !row.hasSize) {
      if (unreadBelow) setState(() => unreadBelow = false);
      return;
    }
    final top = area.localToGlobal(Offset.zero).dy;
    final bottom = top + area.size.height - _under;
    final rowTop = row.localToGlobal(Offset.zero).dy;
    if (rowTop + row.size.height > top && rowTop < bottom) {
      setState(() => unreadAtOpen = 0);
    } else if ((rowTop >= bottom) != unreadBelow) {
      setState(() => unreadBelow = rowTop >= bottom);
    }
  }

  /// Height of the controls under the timeline (composer, reply bar, drafts,
  /// panels). History scrolls on under them and eases out above them (#155,
  /// Beeper), so the list reaches past its own box by this much.
  double _under = 0;
  final GlobalKey _body = GlobalKey();
  final GlobalKey _timelineArea = GlobalKey();

  /// The gap the newest message keeps above the controls.
  static const _edge = 8.0;

  /// How far the message bar's top is below the controls' top (a send label
  /// or an error row can sit above it). Null where there is no bar.
  double? _barTop;

  /// Nothing sits between the timeline and the message bar, so history
  /// fades through the bar itself (#392).
  bool get _barOnTop => _barTop != null && _barTop! < 1;

  void _measureUnder() {
    final body = _body.currentContext?.findRenderObject() as RenderBox?;
    final area = _timelineArea.currentContext?.findRenderObject() as RenderBox?;
    if (!mounted ||
        body == null ||
        area == null ||
        !body.hasSize ||
        !area.hasSize) {
      return;
    }
    final bottom = body
        .globalToLocal(area.localToGlobal(Offset(0, area.size.height)))
        .dy;
    final under = body.size.height - bottom;
    final bar = _controls.bar.currentContext?.findRenderObject() as RenderBox?;
    final barTop = bar == null || !bar.hasSize
        ? null
        : body.globalToLocal(bar.localToGlobal(Offset.zero)).dy - bottom;
    if ((under - _under).abs() > .5 ||
        (barTop == null) != (_barTop == null) ||
        ((barTop ?? 0) - (_barTop ?? 0)).abs() > .5) {
      setState(() {
        _under = under;
        _barTop = barTop;
      });
    }
  }

  /// Newest event seen; only a newer one (not older history) lights the dot.
  String? seen;

  @override
  void initState() {
    super.initState();
    _registry = ref.read(networkRegistryProvider(widget.chat.session));
    // A new registry can change what every adapter allows (link previews,
    // members), so the kept row widgets are dropped with the old one. The
    // watch in build rebuilds; these listeners only keep state in step and
    // never call setState, which a provider flush during a build forbids.
    ref.listenManual(networkRegistryProvider(widget.chat.session), (_, next) {
      _registry = next;
      _rowWidgets.clear();
    });
    // The combined-chat setting decides whether one room or all show.
    ref
      ..listenManual(shownRoomProvider, (_, _) => _syncVisibleRoom())
      ..listenManual(chatRouteProvider, (_, next) => route = next)
      // Receipts that failed or waited go out once the connection is back.
      ..listenManual(chatFailingProvider, (was, failing) {
        if ((was ?? false) && !failing) _scheduleRead();
      });
    _lifecycle = AppLifecycleListener(onResume: _scheduleRead);
    _stopAttachments = listenForAttachments(
      accepts: (point) {
        final state = ref.read(composerProvider);
        if (_chat(route.roomId).readOnly ||
            state.busy ||
            state.voice != null ||
            state.editing != null ||
            ModalRoute.of(context)?.isCurrent != true) {
          return false;
        }
        if (point == null) return _controls.text.field.hasFocus;
        final box = context.findRenderObject() as RenderBox?;
        return box != null && box.size.contains(box.globalToLocal(point));
      },
      onFiles: _composer.addPhotos,
    );
    final rooms = ref.read(unifiedRoomsProvider(widget.chat.session)).value;
    _shownRoom = _visibleRoom;
    final ids = {
      for (final r in widget.chat.person.routes)
        if (_shownRoom == null || r.roomId == _shownRoom) r.roomId,
    };
    for (final r in rooms ?? const <RoomSummary>[]) {
      if (!ids.contains(r.id) || r.unread == BigInt.zero) continue;
      unreadAtOpen += r.unread.toInt();
    }
    // What is under the timeline is measured once laid out (before the
    // unread check below uses it), and again on the SizeChangedLayoutNotifier
    // around it in build.
    WidgetsBinding.instance.addPostFrameCallback((_) => _measureUnder());
    _listenTimeline();
    _onTimeline(_timelineSub!.read().unlockView);
    // Nothing to show yet: a new room's create and join events are hidden,
    // so page back until history shows or the start is reached (#330).
    if (_timelineSub!.read().isEmpty) {
      unawaited(older());
    }
    scroll.addListener(() {
      if (scroll.hasClients &&
          scroll.position.extentAfter < 600 &&
          !paging &&
          !atStart) {
        unawaited(older());
      }
      _checkUnread();
      final p = scroll.hasClients ? scroll.position : null;
      final wasPinned = _pinned;
      _pinned = p == null || p.pixels <= p.minScrollExtent + 1;
      if (_pinned && !wasPinned) _scheduleRead();
      final up = p != null && p.pixels - p.minScrollExtent > 240;
      _view.scroll(up: up);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Coming back to this route sends the receipts held while covered.
    final current = ModalRoute.isCurrentOf(context) ?? true;
    if (current && !_wasCurrent) _scheduleRead();
    _wasCurrent = current;
  }

  /// v3 sync hands the timeline only what arrived live, so history comes
  /// from back-pagination: on open, then whenever the top is near.
  bool paging = false;
  bool atStart = false;
  int _pageGeneration = 0;

  Iterable<Endpoint> get _visibleRoutes => widget.chat.person.routes.where(
    (r) => _shownRoom == null || _shownRoom == r.roomId,
  );

  Future<void> older() async {
    final version = _pageGeneration;
    setState(() => paging = true);
    try {
      final done = await Future.wait([
        for (final r in _visibleRoutes) _chat(r.roomId).older(r.roomId),
      ]);
      if (version != _pageGeneration) return;
      atStart = done.every((d) => d);
    } on Object {
      // Offline or the room is gone; the header already says so.
    } finally {
      if (mounted && version == _pageGeneration) setState(() => paging = false);
    }
  }

  void jumpDown() {
    _view.clearCount();
    _controls.toBottom(const Duration(milliseconds: 250));
  }

  /// The list is lazy and reversed, so page up until the first unread is
  /// built, then bring it into view.
  Future<void> jumpToUnread(int length) async {
    for (var i = 0; i < 200 && firstUnread?.currentContext == null; i++) {
      if (!scroll.hasClients) return;
      final p = scroll.position;
      if (p.pixels >= p.maxScrollExtent) break;
      scroll.jumpTo(
        math.min(p.pixels + p.viewportDimension, p.maxScrollExtent),
      );
      await WidgetsBinding.instance.endOfFrame;
    }
    final target = firstUnread?.currentContext;
    if (target != null && target.mounted && mounted) {
      await Scrollable.ensureVisible(
        target,
        alignment: .9,
        duration: target.motion,
      );
    }
    if (mounted) setState(() => unreadAtOpen = 0);
  }

  int _match = 0;
  bool _openedMatch = false;

  void _jumpToMatch(int index) {
    final key = widget.chat.matches[index];
    final event = ref
        .read(_visibleTimeline)
        .where((e) => (e.roomId, e.id) == key)
        .firstOrNull;
    if (event == null || !_rows.containsKey(key)) return;
    final older = index >= _match;
    setState(() => _match = index);
    unawaited(jumpToEvent(event, older: older));
  }

  /// The original may be on either side of the tapped row in a merged chat.
  Future<void> jumpToEvent(Event e, {required bool older}) async {
    if (!scroll.hasClients) return;
    _flashTimer?.cancel();
    final seq = ++_jumpSeq;
    final key = (e.roomId, e.id);
    final row = _rows[key]!;
    final start = scroll.offset;
    _view.flash(null);
    for (
      var i = 0;
      i < 200 && row.currentContext == null && _rows.containsKey(key);
      i++
    ) {
      final p = scroll.position;
      final step = older ? p.viewportDimension : -p.viewportDimension;
      final next = (p.pixels + step).clamp(
        p.minScrollExtent,
        p.maxScrollExtent,
      );
      if (next == p.pixels) break;
      scroll.jumpTo(next);
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || seq != _jumpSeq || !scroll.hasClients) return;
    }
    final target = row.currentContext;
    if (target == null || !target.mounted) {
      final p = scroll.position;
      scroll.jumpTo(start.clamp(p.minScrollExtent, p.maxScrollExtent));
      return;
    }
    await Scrollable.ensureVisible(
      target,
      alignment: .5,
      duration: target.motion,
    );
    if (!mounted || seq != _jumpSeq || !target.mounted) return;
    _view.flash(key);
    _flashTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted && seq == _jumpSeq) _view.flash(null);
    });
  }

  /// The open time, the jump flash and what was hidden here (#291).
  TimelineView get _view => ref.read(
    timelineViewProvider(widget.chat.session, widget.chat.person.id).notifier,
  );

  int _jumpSeq = 0;
  Timer? _flashTimer;

  /// The newest row of the center sliver (see the timeline in build), by key
  /// and by its index last build, for when that row is replaced.
  (String, String)? _splitKey;
  int _splitIndex = -1;
  final _center = UniqueKey();

  /// At the newest message: content added below follows into view.
  bool _pinned = true;

  int _splitAt(List<Event> list) {
    if (list.isEmpty) return _splitIndex = -1;
    var i = _splitKey == null
        ? -1
        : list.indexWhere((e) => (e.roomId, e.id) == _splitKey);
    if (i < 0) {
      i = _splitIndex < 0
          ? list.length - 1
          : math.min(_splitIndex, list.length - 1);
    }
    // A photo that joins the split row's stack takes that row's place
    // (#399): the split goes with it, so the stack changes size above the
    // anchor and what is on screen never waits a frame to be re-pinned.
    while (i + 1 < list.length && stacksWith(list[i], list[i + 1])) {
      i++;
    }
    _splitKey = (list[i].roomId, list[i].id);
    return _splitIndex = i;
  }

  void _holdBottom() {
    if (!_pinned || !scroll.hasClients) return;
    final p = scroll.position;
    // A drag starts before bounce physics moves the first pixel. During
    // that window _pinned is still true. Jumping to a new extent (a message
    // or typing bubble) would cancel the gesture and move the page under it.
    if (p.isScrollingNotifier.value || _touching) return;
    if ((p.pixels - p.minScrollExtent).abs() > .5) {
      scroll.jumpTo(p.minScrollExtent);
    }
  }

  /// A finger rests on the timeline before it has scrolled, or is swiping
  /// the times in (#400): what it is on must not move under it.
  bool _touching = false;

  void _touch(bool held) {
    _touching = held;
    if (held) return;
    // After this frame: a scroll that took the finger over has started by
    // then, and keeps the page where it is.
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (mounted) _holdBottom();
      })
      ..scheduleFrame();
  }

  Map<(String, String), GlobalKey> _rows = {};

  /// The original's face beside each reply's pill, where its thread
  /// line starts. Pruned with [_rows], so rows that left (another room
  /// picked, a message hidden or removed) don't keep their keys.
  final _pillFaces = <(String, String), GlobalKey>{};

  /// Each shown row's widget, by row and the room shown, kept so a rebuild
  /// of the chat (the composer, typing, a room update) hands every row the
  /// identical widget and Flutter skips it. A row still rebuilds alone when
  /// its [TimelineRow] changes (#291).
  final _rowWidgets = <((String, String), String?), Widget>{};

  /// Keys each message row of [list], and drops what belonged to rows no
  /// longer shown. Runs as the shown timeline changes, not in build.
  void _indexRows(List<Event> list) {
    _rows = {
      for (final e in list)
        if (e.delivery != Delivery.system)
          (e.roomId, e.id): _rows[(e.roomId, e.id)] ?? GlobalKey(),
    };
    _pillFaces.removeWhere((key, _) => !_rows.containsKey(key));
    _aims.removeWhere((key, _) => !_rows.containsKey(key));
    _rowWidgets.removeWhere(
      (key, _) => key.$2 != _shownRoom || !_rows.containsKey(key.$1),
    );
    if (!_openedMatch &&
        widget.chat.matches.isNotEmpty &&
        _rows.containsKey(widget.chat.matches.first)) {
      _openedMatch = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _jumpToMatch(0);
      });
    }
  }

  double _bubbleMax(BuildContext c) => bubbleMax(c, _Screen.paneOf(c));

  /// Newest event per room this device sent a read receipt for.
  final _readUpTo = <String, String>{};

  @override
  void dispose() {
    _lifecycle.dispose();
    _flashTimer?.cancel();
    _readTimer?.cancel();
    _stopAttachments();
    _tapTimeout?.cancel();
    super.dispose();
  }

  /// Saves a file attachment's original bytes where the user picks (#92).
  Future<void> download(MediaInfo media) async {
    _composer.report(null);
    // Only the name: a bridged file name may carry a path.
    final name = media.filename
        .split(RegExp(r"[/\\]"))
        .last
        .replaceAll(RegExp(r"[\x00-\x1f\x7f]"), "")
        .trim();
    try {
      await saveAttachment(
        bytes: Uint8List.fromList(
          await widget.chat.session.resolveMediaBytes(source: media.source),
        ),
        filename: switch (name) {
          "" || "." || ".." => "attachment",
          _ => name,
        },
        mimeType: media.mimetype ?? "application/octet-stream",
      );
    } on Object {
      if (mounted) _composer.report("File not downloaded.");
    }
  }

  Network networkOf(String roomId) => widget.chat.person.routes
      .firstWhere((r) => r.roomId == roomId, orElse: () => route)
      .network;

  @override
  void didUpdateWidget(ChatPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Providers can't change while widgets build.
    scheduleMicrotask(() {
      if (!mounted) return;
      final room = widget.chat.initialRoom;
      _composer.follow(room == oldWidget.chat.initialRoom ? null : room);
    });
    if (widget.chat.person.id != oldWidget.chat.person.id) _listenTimeline();
  }

  /// Opens the emoji picker to react to [e]: its network's own choices where
  /// it has them, else every emoji, beside [at] on wide layouts.
  void openEmoji(Event e, {Rect? at}) {
    final choices = _chat(e.roomId).reactions(networkOf(e.roomId));
    if (choices != null) {
      if (_reacts(e)) unawaited(_reactionPicker(e, choices));
      return;
    }
    _composer.openEmoji(e, popover: context.isWide, at: at);
  }

  Future<void> _reactionPicker(Event e, List<String> choices) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (c) => Dialog(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Wrap(
            children: [
              for (final emoji in choices)
                TextButton(
                  onPressed: () => Navigator.pop(c, emoji),
                  child: Text(
                    emoji,
                    style: const TextStyle(
                      fontFamily: emojiFamily,
                      fontSize: 24,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (choice != null && mounted) await toggleTapback(e, choice);
  }

  /// Whether the room's network carries a feature, as its bridge reports
  /// it (#402). What it cannot carry is left out of the chat, not disabled.
  bool _carries(String room, bool Function(RoomSummary) feature) =>
      switch (ref.read(roomMapProvider(widget.chat.session))[room]) {
        final r? => feature(r),
        null => true,
      };

  bool _reacts(Event e) =>
      _chat(e.roomId).canReact(e) && _carries(e.roomId, (r) => r.reactions);
  bool _replies(Event e) =>
      _chat(e.roomId).canReply(e) && _carries(e.roomId, (r) => r.replies);

  /// Long-press on a bubble: the locked menu (longpress3). A mouse gets a
  /// context menu beside [at]. Delete asks first with the locked confirm
  /// dialog (confirm2, L1).
  Future<void> react(Event e, BuildContext bubble, {Rect? at}) async {
    widget.chat.tick();
    final box = bubble.findRenderObject()! as RenderBox;
    final own = e.delivery != Delivery.received;
    final from = box.localToGlobal(Offset.zero) & box.size;
    final adapter = _chat(e.roomId);
    final choices = adapter.reactions(networkOf(e.roomId));
    final quick = reactionsFor(
      ref,
      widget.chat.session,
      roomScope(e.roomId),
    ).quick;
    final picked = await showMessageMenu(
      context,
      event: e,
      session: widget.chat.session,
      own: own,
      from: from,
      at: at,
      reactions: _reacts(e),
      reply: _replies(e),
      // An edit would send its "* Name" line back as ordinary text.
      edit:
          e.kind != "emote" &&
          adapter.canChange(e, unsend: false) &&
          _carries(e.roomId, (r) => r.edits),
      delete:
          adapter.canChange(e, unsend: true) &&
          _carries(e.roomId, (r) => r.deletes),
      hide: !adapter.readOnly,
      ignore: adapter.canIgnore(e, networkOf(e.roomId)),
      save: _isAudio(e),
      moreReactions: choices == null,
      shortcuts: choices == null
          ? quick
          : {...quick.where(choices.contains), ...choices}.toList(),
    );
    if (!mounted) return;
    switch (picked) {
      case null || MessageAction.copy:
        return;
      case MessageAction.reply:
        _composer.startReply(e);
      case MessageAction.hide:
        _view.hide((e.roomId, e.id));
        try {
          await adapter.hide(ref.read(controlProvider(widget.chat.session)), e);
        } on Object {
          if (mounted) {
            _view.hide((e.roomId, e.id), hidden: false);
            _composer.report("Could not delete this message for you.");
          }
        }
      case MessageAction.ignore:
        if (!await context.confirmIgnore(eventSenderLabel(e))) return;
        try {
          await adapter.ignore(e);
        } on Object {
          if (mounted) _composer.report("Could not ignore this person.");
        }
      case MessageAction.save:
        await download(e.media!);
      case MessageAction.selectLong:
        await context.openPage<void>(
          SelectTextPage(
            body: e.body,
            sender: own ? "You" : widget.chat.person.name,
            time: e.written ?? e.time,
          ),
        );
      case MessageAction.info:
        await showMessageInfo(context, e);
      case MessageAction.moreReactions:
        openEmoji(e, at: from);
      case MessageAction.edit:
        _composer.edit(e);
      case MessageAction.delete:
        final net = networkOf(e.roomId);
        final ok = await context.confirm(
          title: "Delete this message?",
          action: "Delete",
          icon: Symbols.delete_rounded,
          subject: Align(
            alignment: own ? Alignment.centerRight : Alignment.centerLeft,
            child: PlainBubble(
              e.body,
              own: own,
              html: e.html,
              session: widget.chat.session,
            ),
          ),
          network: net,
          note: adapter.removalNotice(net),
        );
        if (!ok || !mounted) return;
        try {
          await adapter.remove(e);
        } on Object {
          if (mounted) _composer.report("Delete not confirmed.");
        }
      case ReactWith(:final key):
        await toggleTapback(e, key);
    }
  }

  /// Lightbox A over the chat's photos, oldest first (stock2, 8).
  Future<void> openLightbox(Event at) {
    final p = widget.chat.person;
    final photos = [
      for (final e in ref.read(_visibleTimeline))
        if (e.kind != "sticker" && _viewable(e.media)) e,
    ];
    // Groups name and show the actual sender, as their bubbles do.
    final rooms = ref
        .read(unifiedRoomsProvider(widget.chat.session))
        .value
        ?.unlock;
    final group = p.routes.any(
      (r) => rooms?.any((x) => x.id == r.roomId && !x.isDirect) ?? false,
    );
    return screens.openLightbox(
      context,
      session: widget.chat.session,
      items: photos.isEmpty ? [at] : photos,
      at: at,
      sender: (e) => e.delivery != Delivery.received
          ? "You"
          : group
          ? eventSenderLabel(e)
          : p.name,
      // Your own photos show your account photo.
      avatar: (e) => e.delivery == Delivery.received
          ? group
                ? SizedBox.square(
                    dimension: 32,
                    child: FittedBox(
                      child: SenderFace(
                        session: widget.chat.session,
                        name: eventSenderLabel(e),
                        avatar: e.senderAvatar,
                      ),
                    ),
                  )
                : Avatar(p, size: 32, badges: false)
          : AccountPhoto(session: widget.chat.session, size: 32),
      network: (e) => networkOf(e.roomId),
      reacts: _reacts,
      replies: _replies,
      onReply: (e) {
        if (!mounted) return;
        _composer.startReply(e);
      },
      onReact: (e) {
        if (!mounted) return;
        openEmoji(e);
      },
    );
  }

  @override
  Widget build(BuildContext c) {
    // Side effects live in initState, didChangeDependencies, the listeners
    // and the events that cause them; build only reads. These two watches
    // only rebuild: the listeners in initState already moved [_registry]
    // and [_shownRoom].
    ref
      ..watch(chatRouteProvider)
      ..watch(networkRegistryProvider(widget.chat.session))
      ..watch(controlProvider(widget.chat.session).select(combinedChat));
    final p = widget.chat.person;
    // Only whether the chat loaded: each new snapshot already rebuilds
    // through the timeline below when it changes what shows.
    final s = ref.watch(
      mergedConversationProvider(
        widget.chat.session,
        p.id,
      ).select((s) => (hasValue: s.hasValue, hasError: s.hasError)),
    );
    final list = ref.watch(_visibleTimeline).unlockView;
    final chips = ref
        .watch(chipOrderProvider(widget.chat.session, p.id))
        .unlockView;
    final rooms = ref.watch(
      chatRoomsProvider.select(
        (r) => (local: r.local, group: r.group, unread: r.unread),
      ),
    );
    final local = rooms.local;
    final group = rooms.group;
    final reads = ref.watch(
      roomReadsProvider(widget.chat.session).select(
        (read) => ISet({...chips.map((r) => r.roomId).where(read.containsKey)}),
      ),
    );
    final names = ref.watch(networkNamesProvider).unlockView;
    final inlineTray =
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android &&
        !c.isWide &&
        ref.watch(composerProvider.select((s) => s.attaching));
    return Scaffold(
      key: _controls.page,
      // The inline tray already occupies the keyboard's space. Android can
      // still report the old inset for several frames after unfocus().
      resizeToAvoidBottomInset: !inlineTray,
      appBar: const ChatHeader(),
      body: SafeArea(
        top: false,
        child: Column(
          key: _body,
          children: [
            if (widget.chat.matches.isNotEmpty)
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    tooltip: "Older match",
                    onPressed: _match + 1 < widget.chat.matches.length
                        ? () => _jumpToMatch(_match + 1)
                        : null,
                    icon: const Icon(Symbols.keyboard_arrow_up_rounded),
                  ),
                  Text("${_match + 1} of ${widget.chat.matches.length}"),
                  IconButton(
                    tooltip: "Newer match",
                    onPressed: _match > 0
                        ? () => _jumpToMatch(_match - 1)
                        : null,
                    icon: const Icon(Symbols.keyboard_arrow_down_rounded),
                  ),
                ],
              ),
            for (final r in p.routes)
              if (_visibleRoom == null || _visibleRoom == r.roomId)
                ?_chat(r.roomId).visibility(r.roomId),
            if (p.routes.length > 1)
              // Typing marks a chip; watched here so it rebuilds the chips,
              // not the chat.
              Consumer(
                builder: (c, ref, _) => NetworkChips(
                  names: names,
                  routes: chips,
                  typing: watchTyping(
                    ref,
                    widget.chat.session,
                    p.routes,
                    chips,
                    _shownRoom,
                  ).routes,
                  unread: {
                    for (final r in chips)
                      if (!reads.contains(r.roomId) &&
                          rooms.unread.contains(r.roomId))
                        r.roomId,
                  },
                  current: route,
                  onPick: _composer.pickRoute,
                ),
              )
            else
              const SizedBox(height: 4),
            Expanded(
              // The controls below grow and shrink (reply bar, drafts, a
              // multi-line draft); each change re-measures what's under them.
              child: NotificationListener<SizeChangedLayoutNotification>(
                onNotification: (_) {
                  WidgetsBinding.instance.addPostFrameCallback(
                    (_) => _measureUnder(),
                  );
                  return true;
                },
                child: SizeChangedLayoutNotifier(
                  child: UnfadedScrollbar(
                    controller: scroll,
                    overhang: _under,
                    child: Stack(
                      key: _timelineArea,
                      // History paints on under the controls, which paint after it.
                      clipBehavior: Clip.none,
                      children: [
                        Positioned(
                          left: 0,
                          top: 0,
                          right: 0,
                          bottom: -_under,
                          child: Builder(
                            builder: (c) {
                              if (!s.hasValue || s.hasError) {
                                // Errors are red, in the error colour (stock3, 11).
                                return s.hasError
                                    ? const EmptyState(
                                        Symbols.error_rounded,
                                        "Can't load this chat",
                                        "Loom will retry when the connection is back.",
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
                                    mark: Mark(_bridgeNetwork(local), size: 48),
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
                              final split = _splitAt(list);
                              final start = local != null
                                  ? (text: onAnotherDevice(local), short: null)
                                  : atStart
                                  ? conversationStart
                                  : null;
                              // The oldest row's divider says where history
                              // starts; only an empty chat says it alone.
                              final alone = list.isEmpty ? start : null;
                              @Dependencies([chatOffline])
                              Widget row(BuildContext c, int i) {
                                final e = list[i];
                                final key = (e.roomId, e.id);
                                // The same widget as last build, so a chat
                                // rebuild skips the row (see [_rowWidgets]).
                                return _rowWidgets[(
                                  key,
                                  _shownRoom,
                                )] ??= ProviderScope(
                                  key: ValueKey(key),
                                  overrides: [
                                    currentRowKeyProvider.overrideWithValue(
                                      key,
                                    ),
                                  ],
                                  child: MessageArrival(
                                    arrival: _arrivals[key],
                                    child: _TimelineRow(room: _shownRoom),
                                  ),
                                );
                              }

                              const edge = EdgeInsets.symmetric(horizontal: 16);
                              return RepaintBoundary(
                                child: NotificationListener<ScrollMetricsNotification>(
                                  onNotification: (_) {
                                    _holdBottom();
                                    return false;
                                  },
                                  // Bubbles size to the pane, not the window.
                                  child: LayoutBuilder(
                                    builder: (_, box) {
                                      return _Screen(
                                        state: this,
                                        pane: box.maxWidth,
                                        start: start,
                                        // Formatted on two lines to keep this change small beside others.
                                        child: TimeReveal(
                                          onHeld: _touch,
                                          child: CustomScrollView(
                                            controller: scroll,
                                            scrollBehavior:
                                                UnfadedScrollbar.none(
                                                  c,
                                                ),
                                            reverse: true,
                                            physics:
                                                const BouncingScrollPhysics(),
                                            center: _center,
                                            slivers: [
                                              // The newest message sits clear of the controls and
                                              // of the eased edge above them.
                                              SliverToBoxAdapter(
                                                child: SizedBox(
                                                  height: _under + _edge,
                                                ),
                                              ),
                                              // Typing is watched here, so it
                                              // rebuilds this sliver alone.
                                              Consumer(
                                                builder: (_, ref, _) {
                                                  final typers = watchTyping(
                                                    ref,
                                                    widget.chat.session,
                                                    p.routes,
                                                    chips,
                                                    _shownRoom,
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
                                                                          session: widget
                                                                              .chat
                                                                              .session,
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
                                                      row(c, split + 1 + k),
                                                ),
                                              ),
                                              SliverPadding(
                                                key: _center,
                                                padding: edge,
                                                // The oldest slot (top) shows history
                                                // loading.
                                                sliver: SliverList.builder(
                                                  itemCount:
                                                      split +
                                                      1 +
                                                      (paging || alone != null
                                                          ? 1
                                                          : 0),
                                                  itemBuilder: (c, k) =>
                                                      k <= split
                                                      ? row(c, split - k)
                                                      : alone != null && !paging
                                                      ? TimelineDivider(
                                                          start: alone,
                                                        )
                                                      : const Padding(
                                                          padding:
                                                              EdgeInsets.all(
                                                                12,
                                                              ),
                                                          child: SizedBox.square(
                                                            dimension: 32,
                                                            child: FittedBox(
                                                              child:
                                                                  KnotLoader(),
                                                            ),
                                                          ),
                                                        ),
                                                ),
                                              ),
                                              const SliverToBoxAdapter(
                                                child: SizedBox(height: 8),
                                              ),
                                            ],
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
                          const ScrollEdgeFade(extent: 20),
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
                            extent: _under + (_barOnTop ? 0 : _edge),
                            clearance: math.max(
                              0,
                              _under - (_barOnTop ? barFadeDepth : 12),
                            ),
                            overhang: _under,
                            bottom: true,
                          ),
                        ],
                        // Jump up (jumpdown2, P2): a tonal pill under the header that
                        // jumps to the first unread from when the chat was opened.
                        if (firstUnreadIndex(list, unreadAtOpen) case final i?)
                          Positioned(
                            top: 8,
                            left: 0,
                            right: 0,
                            child: Center(
                              child: JumpPill(
                                "$unreadAtOpen unread since ${clock(list[i].time)}",
                                down: unreadBelow,
                                onTap: () =>
                                    unawaited(jumpToUnread(list.length)),
                              ),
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
                            session: widget.chat.session,
                            personId: widget.chat.person.id,
                            onTap: jumpDown,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            ComposerBar(
              padding: MediaQuery.paddingOf(c).bottom,
              keyboard: MediaQuery.viewInsetsOf(c).bottom,
              onReact: (e, k) => unawaited(toggleTapback(e, k)),
            ),
          ],
        ),
      ),
    );
  }

  /// The divider above [r], if it gets one (see [gapAbove]).
  Widget? _divider(BuildContext c, TimelineRow r, HistoryStart? start) {
    final e = r.event;
    final gap = gapAbove(r.prev, e, merged: r.merged, start: start);
    if (gap == null) return null;
    final controls = currentControls(c);
    return TimelineDivider(
      start: gap.start,
      network: gap.network
          ? (
              mark: roomMark(controls, e.roomId, r.network, 16),
              label:
                  controls?.label(e.roomId, r.network.label) ?? r.network.label,
            )
          : null,
      day: gap.day ? dayLabel(e.time, DateTime.now()) : null,
    );
  }

  /// A quiet line of text for what isn't a message: a room change (#241),
  /// a call (#254), or a message that can't be read here.
  Widget _notice(BuildContext c, Event e, Widget? divider) {
    final text = Text(
      e.body,
      textAlign: TextAlign.center,
      style: type(13, FontWeight.w400, c.muted),
    );
    final icon = switch (e.kind) {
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
      ],
    );
  }

  /// One message row (#291), drawn from its [TimelineRow]: the row
  /// rebuilds only when that changes, not with the rest of the chat.
  Widget _row(
    BuildContext c,
    TimelineRow r, {
    required bool offline,
    HistoryStart? start,
  }) {
    final e = r.event;
    final prev = r.prev;
    final divider = _divider(c, r, start);
    if (e.delivery == Delivery.system) return _notice(c, e, divider);
    final next = r.next;
    final own = e.delivery != Delivery.received;
    final key = (e.roomId, e.id);
    // An earlier photo of a stack: the stack's last row draws it (#399).
    if (r.folded) return SizedBox.shrink(key: _rows[key]);
    final stack = r.stack;
    // What acts on the whole row goes to the photo the pointer means.
    final aim = stack == null ? null : _aims[key] ??= StackAim();
    // Who wrote what (stock2 5-7, Beeper): the name above the first bubble
    // of a run, the face beside its last.
    final face = !own && r.groupRoom;
    final firstInRun = !_sameRun(prev, e);
    final joinsNext = _sameRun(e, next);
    final taps = tapbacksOf(e);
    final below = r.below;
    // Identity still groups names and faces across a footer; only the two
    // edges on either side of it untuck.
    final above = firstInRun ? null : r.above;
    final names = {for (final x in r.readers) x.receipt.userId: x};
    // Sent, delivered or read, shown with the time (#400). A stack with a
    // photo still on its way, or one that failed, says that under it instead.
    final status =
        stack != null &&
            stack.any(
              (m) =>
                  m.delivery == Delivery.queued ||
                  m.delivery == Delivery.failed,
            )
        ? null
        : sentStatus(e, r.read);
    final corners = bubbleCorners(
      own: own,
      first:
          above == null ||
          above.delivery ||
          above.retry != null ||
          (prev != null && prev.reactions.isNotEmpty),
      last:
          !joinsNext ||
          below.delivery ||
          below.retry != null ||
          taps.isNotEmpty,
    );
    return Padding(
      key: _rows[key],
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
            ? _pillFaces[key] ??= GlobalKey()
            : null,
        x: 14,
        reach: 16,
        gap: prev == null
            ? 0
            : firstInRun || divider != null
            ? 8
            : 2,
        buildRow: (bubbleKey) => AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          decoration: BoxDecoration(
            color: r.flash
                ? Theme.of(c).colorScheme.primary.withValues(alpha: .16)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: own
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.start,
            children: [
              ?divider,
              // A preview repeats the target only when it isn't right above.
              if (e.reply case final q? when !r.originalAbove)
                _quotePill(
                  c,
                  q,
                  r,
                  face: r.groupRoom ? _pillFaces[key] ??= GlobalKey() : null,
                ),
              // A 1:1 header already says who it is.
              if (face && firstInRun) SenderName(e),
              // Its time waits past the edge for a sideways swipe (#400).
              withFace(
                time: writtenClock(e),
                status: status,
                own: own,
                session: widget.chat.session,
                face: face,
                shown: !joinsNext,
                e: e,
                child: SwipeToReply(
                  own: own,
                  onReply: _carries(e.roomId, (r) => r.replies)
                      ? () => _composer.startReply(aim?.photo ?? e)
                      : null,
                  child: Builder(
                    builder: (bubble) => HoverActions(
                      own: own,
                      time: status == null
                          ? writtenClock(e)
                          : "${writtenClock(e)} · $status",
                      onReact: r.reactions == false
                          ? null
                          : (at) => openEmoji(aim?.photo ?? e, at: at),
                      onReply: _carries(e.roomId, (r) => r.replies)
                          ? () => _composer.startReply(aim?.photo ?? e)
                          : null,
                      onMore: (at) => react(
                        aim?.photo ?? e,
                        aim?.cell ?? bubble,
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
                        onLongPress: () => react(e, bubble),
                        child: GestureDetector(
                          onTap: () => _tapBubble(e),
                          // Loom's menu, not the browser's too.
                          onSecondaryTapDown: (_) => skipBrowserMenu(),
                          onSecondaryTapUp: (d) => react(
                            e,
                            bubble,
                            at: d.globalPosition & Size.zero,
                          ),
                          child: messageBubble(
                            c,
                            key: bubbleKey,
                            corners: corners,
                            maxWidth: _bubbleMax(c),
                            own: own,
                            tile: _isTile(e),
                            flush: _links(e).isNotEmpty,
                            failed: e.delivery == Delivery.failed,
                            child: stack == null
                                ? _linked(
                                    c,
                                    e,
                                    own,
                                    _content(
                                      c,
                                      e,
                                      own,
                                      onMenu: (p) =>
                                          react(e, bubble, at: p & Size.zero),
                                    ),
                                  )
                                : PhotoStack(
                                    session: widget.chat.session,
                                    photos: stack.unlockView,
                                    arrival: _joins[key],
                                    aim: aim,
                                    onOpen: (photo) =>
                                        unawaited(openLightbox(photo)),
                                    onMenu: (photo, cell, pointer) => unawaited(
                                      react(
                                        photo,
                                        cell,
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
                      session: widget.chat.session,
                      roomId: m.roomId,
                      personId: widget.chat.person.id,
                      loadMembers: _chat(m.roomId).members,
                      entries: pills,
                      own: own,
                      onInspect: (k) => unawaited(_whoReacted(c, m, k)),
                      onToggle: _reacts(m)
                          ? (k) => unawaited(toggleTapback(m, k))
                          : null,
                    ),
                  ),
              if (below.retry case final bad?)
                TapbackRetry(
                  bad: bad,
                  onRetry: (k) => unawaited(retryTapback(e, k)),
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
                          final ts =>
                            "Read ${clock(DateTime.fromMillisecondsSinceEpoch(ts.toInt()))}",
                        },
                        session: widget.chat.session,
                        room: _chat(e.roomId).members ? e.roomId : null,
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

  /// The links a text message previews: the first five, each once.
  List<({Uri uri, bool whole, String? shown})> _links(Event e) {
    if (e.media != null ||
        e.geo != null ||
        e.delivery == Delivery.failed ||
        !_chat(e.roomId).linkPreviews) {
      return const [];
    }
    final seen = <Uri>{};
    return [
      for (final l in webLinks(e.body))
        if (seen.add(l.uri)) l,
    ].take(5).toList();
  }

  /// A text message with web links gets their previews under it (#172).
  Widget _linked(BuildContext c, Event e, bool own, Widget text) {
    final links = _links(e);
    if (links.isEmpty) return text;
    final scheme = Theme.of(c).colorScheme;
    return LinkCard(
      session: widget.chat.session,
      links: links,
      ink: own ? scheme.onPrimaryContainer : scheme.onSurface,
      text: text,
    );
  }

  /// Bubble body: the quoted reply, then media or text. A failed message is
  /// an outline, so its text takes the error colour.
  /// The original a reply answers, above it on the original's side: yours
  /// at the end, theirs at the start beside the face column, as wide as a
  /// bubble may be. Tapping it jumps to the original when it is loaded.
  Widget _quotePill(
    BuildContext c,
    ReplyQuote q,
    TimelineRow r, {
    GlobalKey? face,
  }) {
    final original = r.original;
    final me = widget.chat.session.userId();
    final mine = q.sender == me || (q.sender == null && original?.sender == me);
    final name = replyQuoteSenderName(
      q,
      me: me,
      groupRoom: r.groupRoom,
      original: original,
      peerName: widget.chat.person.name,
    );
    final pill = Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: _bubbleMax(c)),
        child: ReplyQuoteView(
          quote: q,
          name: mine ? null : name,
          hue: nameHue(q.sender ?? original?.sender ?? name ?? ""),
          session: widget.chat.session,
          onTap: original == null
              ? null
              : () => unawaited(jumpToEvent(original, older: r.originalOlder)),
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
                session: widget.chat.session,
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

  /// A photo, video or sticker: a bare tile, no bubble (#119, #238). A
  /// reply's original sits above it as a pill, so a reply can be a tile too.
  bool _isTile(Event e) =>
      e.delivery != Delivery.failed &&
      e.media != null &&
      (_isSticker(e) || MediaView.isTile(e.media!));

  /// An `m.sticker` with its image; without one it stays its alt text.
  bool _isSticker(Event e) => e.kind == "sticker" && e.media != null;

  /// Plays in its bubble, so its file is saved from the menu.
  bool _isAudio(Event e) =>
      e.media != null &&
      (e.kind == "audio" ||
          (e.media!.mimetype ?? "").startsWith("audio/") && !_isTile(e));

  Widget _content(
    BuildContext c,
    Event e,
    bool own, {
    required ValueChanged<Offset> onMenu,
  }) {
    final scheme = Theme.of(c).colorScheme;
    Widget selectable(Widget text) =>
        MessageText(onTap: () => _tapBubble(e), onMenu: onMenu, child: text);
    final ink = e.delivery == Delivery.failed
        ? scheme.error
        : own
        ? scheme.onPrimaryContainer
        : scheme.onSurface;
    // An emote is an action, in italics; a notice is a bot talking, quieter
    // than a person (#233).
    final bodyStyle = switch (e.kind) {
      "emote" => bubbleText(ink).copyWith(fontStyle: FontStyle.italic),
      "notice" when e.delivery != Delivery.failed => bubbleText(
        own ? ink.withValues(alpha: .72) : scheme.onSurfaceVariant,
      ),
      _ => bubbleText(ink),
    };
    final media = e.media;
    // A long caption is cut off like a long message (#31).
    Widget caption(String cap) => selectable(
      ExpandableBody(
        [BodyBlock(TextSpan(text: cap, style: bodyStyle))],
        actionColor: own ? ink : scheme.primary,
        key: ValueKey((e.roomId, e.id, "caption")),
      ),
    );
    return Column(
      crossAxisAlignment: own && _isTile(e)
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (media != null && _isSticker(e) && _isTile(e))
          MediaView(
            session: widget.chat.session,
            media: media,
            sticker: true,
            label: e.body,
          )
        else if (media != null && _isTile(e)) ...[
          MediaView(
            session: widget.chat.session,
            media: media,
            radius: 20,
            onOpen: _viewable(media) ? () => unawaited(openLightbox(e)) : null,
          ),
          // The caption is its own ordinary bubble under the tile.
          if (media.caption case final cap? when cap.trim().isNotEmpty) ...[
            const SizedBox(height: 2),
            TileSizeBuilder(
              session: widget.chat.session,
              media: media,
              builder: (c, tile, child) => Container(
                constraints: BoxConstraints(
                  maxWidth: math.max(220, tile.width),
                ),
                padding: bubblePadding,
                decoration: BoxDecoration(
                  color: own ? sentFill(c) : receivedFill(c),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: child,
              ),
              child: caption(cap),
            ),
          ],
        ] else if (media != null) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: MediaView(
              session: widget.chat.session,
              media: media,
              audio: e.kind == "audio",
              sticker: _isSticker(e),
              label: _isSticker(e) ? e.body : null,
              own: own,
              onOpen: _viewable(media)
                  ? () => unawaited(openLightbox(e))
                  : MediaView.isTile(media)
                  ? null
                  : () => unawaited(download(media)),
            ),
          ),
          if (media.caption case final cap? when cap.trim().isNotEmpty) ...[
            const SizedBox(height: 6),
            caption(cap),
          ],
        ] else if (parseGeo(e.geo) case final point?)
          LocationCard(point, ink: ink)
        else
          selectable(
            HookBuilder(
              builder: (_) => ExpandableBody(
                useLinkedBody(
                  e.body,
                  bodyStyle,
                  link: own ? ink : scheme.primary,
                  html: e.html,
                  session: widget.chat.session,
                ),
                actionColor: own ? ink : scheme.primary,
                key: ValueKey((e.roomId, e.id)),
              ),
            ),
          ),
      ],
    );
  }

  final _favoritesPending = <(String, String, String)>{};
  (String, String)? _tapTarget;
  Timer? _tapTimeout;

  Future<void> _favoriteReaction(Event e) async {
    if (!_reacts(e) ||
        e.delivery == Delivery.queued ||
        e.delivery == Delivery.system) {
      return;
    }
    final emoji = reactionsFor(
      ref,
      widget.chat.session,
      roomScope(e.roomId),
    ).favorite;
    if (emoji.isEmpty) return;
    final mine = {
      ...e.myReactions.keys,
      ...e.tapbacks.keys,
      for (final entry in e.reactions.entries)
        if (entry.value.contains(widget.chat.session.userId())) entry.key,
    };
    final token = (e.roomId, e.id, emoji);
    if (mine.any((key) => (tapbacks[key] ?? key) == emoji) ||
        _favoritesPending.contains(token)) {
      return;
    }
    final service = networkOf(e.roomId);
    final adapter = _chat(e.roomId);
    if (!(adapter.reactions(service)?.contains(emoji) ?? true) ||
        (!adapter.multipleReactions(service) && mine.isNotEmpty)) {
      openEmoji(e);
      return;
    }
    _favoritesPending.add(token);
    await toggleTapback(e, emoji);
  }

  /// A click on a bubble retries a failed send, and a second one in quick
  /// succession sends your favorite reaction. One click alone changes
  /// nothing on screen (#400): times come from a sideways swipe.
  void _tapBubble(Event e) {
    if (e.delivery == Delivery.failed && e.rejected == null) {
      unawaited(retry(e));
      return;
    }
    final key = (e.roomId, e.id);
    // Only clicks which already won the tap gesture compete for a favorite.
    // Keep the original single-tap behavior, link handling and desktop selection.
    _tapTimeout?.cancel();
    if (_tapTarget == key) {
      _tapTarget = null;
      unawaited(_favoriteReaction(e));
    } else {
      _tapTarget = key;
      _tapTimeout = Timer(kDoubleTapTimeout, () => _tapTarget = null);
    }
  }

  Future<void> _whoReacted(BuildContext c, Event e, String key) {
    final ids = {for (final v in e.reactions.values) ...v};
    final list = ref.read(
      timelineListProvider(widget.chat.session, widget.chat.person.id),
    );
    return showReactionPeople(
      c,
      reactions: e.reactions,
      labelOf: (k) => tapbacks[k] ?? k,
      initialKey: key,
      session: widget.chat.session,
      room: _chat(e.roomId).members ? e.roomId : null,
      known: {
        for (final row in list)
          if (row.roomId == e.roomId &&
              ids.contains(row.sender) &&
              row.senderName != null)
            row.sender!: (name: row.senderName!, avatar: row.senderAvatar),
      },
    );
  }

  Future<void> toggleTapback(Event e, String key) async {
    widget.chat.tick();
    try {
      await _chat(e.roomId).react(e, key);
    } on Object {
      _favoritesPending.remove((e.roomId, e.id, key));
      if (mounted) _composer.report("Reaction not confirmed.");
    }
  }

  Future<void> retryTapback(Event e, String key) async {
    if (!_chat(e.roomId).canRetry) return;
    widget.chat.tick();
    try {
      await _chat(e.roomId).retry(e, reaction: key);
    } on Object {
      if (mounted) _composer.report("Retry failed.");
    }
  }

  Future<void> retry(Event e) async {
    if (!_chat(e.roomId).canRetry) return;
    widget.chat.tick();
    try {
      await _chat(e.roomId).retry(e);
    } on Object {
      if (mounted) _composer.report("Retry failed.");
    }
  }

  /// A new timeline snapshot: counts what arrived below while scrolled up,
  /// marks it read, and checks the unread pill once the rows are laid out.
  void _onTimeline(List<Event> list) {
    if (_favoritesPending.isNotEmpty) {
      for (final e in list) {
        for (final key in e.myReactions.keys) {
          _favoritesPending.remove((e.roomId, e.id, key));
        }
      }
    }
    final newest = list.lastOrNull?.id;
    if (newest != seen) {
      if (seen != null &&
          ref
              .read(
                timelineViewProvider(
                  widget.chat.session,
                  widget.chat.person.id,
                ),
              )
              .jump
              .up) {
        final from = list.lastIndexWhere((e) => e.id == seen);
        final more = from < 0
            ? 1
            : list
                  .skip(from + 1)
                  .where((e) => e.delivery == Delivery.received)
                  .length;
        _view.received(more);
      }
      seen = newest;
    }
    _scheduleRead();
    if (unreadAtOpen > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _checkUnread());
    }
  }

  bool _wasCurrent = false;
  bool _readScheduled = false;
  final _reading = <String>{};
  final _retryReads = <String, int>{};
  Timer? _readTimer;

  /// Rooms looked at while Ghost Mode covered them, with the newest incoming
  /// message then. Turning Ghost Mode off never reads them retroactively;
  /// a new incoming message, or opening the chat again, does.
  final _peeked = <String, String?>{};

  // The initial snapshot can be a disk cache. Wait for the frame so that
  // background tabs, covered routes and history readers never send a receipt.
  void _scheduleRead() {
    if (!mounted || _readScheduled) return;
    _readScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _readScheduled = false;
      if (!mounted || !_wasCurrent || !_pinned || tabInBackground) return;
      final state = WidgetsBinding.instance.lifecycleState;
      if (state != null && state != AppLifecycleState.resumed) return;
      final list = ref.read(_visibleTimeline);
      final policy = ref.read(controlProvider(widget.chat.session));
      final ghost = ref.read(ghostProvider(widget.chat.session));
      final incoming = <String, String>{};
      final newest = <String, String>{};
      final routes = widget.chat.person.routes;
      final watch =
          _peeked.isNotEmpty ||
          routes.any((r) => ghost.isRoomProtected(r.roomId));
      for (final e in list.unlockView.reversed) {
        newest.putIfAbsent(e.roomId, () => e.eventId ?? e.id);
        if (e.delivery == Delivery.received) {
          incoming.putIfAbsent(e.roomId, () => e.eventId ?? e.id);
        }
        if (newest.length == routes.length &&
            (!watch || incoming.length == routes.length)) {
          break;
        }
      }
      for (final route in routes) {
        final room = route.roomId;
        if (_shownRoom != null && room != _shownRoom) continue;
        if (ghost.isRoomProtected(room)) {
          _peeked[room] = incoming[room];
          policy.record(room, "Skipped · Ghost Mode");
          continue;
        }
        if (_peeked.containsKey(room)) {
          final fresh = incoming[room];
          if (fresh == null || fresh == _peeked[room]) {
            policy.record(room, "Waiting for a new incoming message");
            continue;
          }
          _peeked.remove(room);
        }
        final id = newest[room];
        if (id == null || id == _readUpTo[room] || !_reading.add(room)) {
          continue;
        }
        unawaited(_acknowledge(room, id));
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _acknowledge(String room, String id) async {
    try {
      await markRoomRead(ref, widget.chat.session, room);
      if (!mounted) return;
      _readUpTo[room] = id;
      _retryReads.remove(room);
      // A second message may have arrived while the first was in flight.
      _scheduleRead();
    } on Object {
      if (!mounted) return;
      final tries = _retryReads.update(room, (n) => n + 1, ifAbsent: () => 1);
      if (tries <= 3 && !(_readTimer?.isActive ?? false)) {
        _readTimer = Timer(Duration(seconds: 1 << (tries - 1)), _scheduleRead);
      }
    } finally {
      _reading.remove(room);
    }
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<Endpoint>("route", route))
      ..add(DiagnosticsProperty<EventAnnotations?>("annotations", annotations))
      ..add(DiagnosticsProperty<ScrollController>("scroll", scroll))
      ..add(IntProperty("unreadAtOpen", unreadAtOpen))
      ..add(
        FlagProperty("unreadBelow", value: unreadBelow, ifTrue: "unread below"),
      )
      ..add(DiagnosticsProperty<GlobalKey>("firstUnread", firstUnread))
      ..add(StringProperty("seen", seen))
      ..add(DiagnosticsProperty<bool>("paging", paging))
      ..add(DiagnosticsProperty<bool>("atStart", atStart));
  }
}

/// The index in [list] (oldest first) of the first of the [unread] newest
/// messages from others: the SDK counts only those, not your own messages
/// or room events, so they are skipped when counting back. Null when there
/// is none or the list doesn't reach back that far yet.
int? firstUnreadIndex(List<Event> list, int unread) {
  if (unread <= 0) return null;
  var left = unread;
  for (var i = list.length - 1; i >= 0; i--) {
    if (list[i].delivery == Delivery.received && --left == 0) return i;
  }
  return null;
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

/// Photos and videos open in the lightbox; other files do not.
bool _viewable(MediaInfo? m) =>
    (m?.mimetype ?? "").startsWith("image/") ||
    (m?.mimetype ?? "").startsWith("video/");

/// The chat a timeline row belongs to, and the pane width its bubbles size
/// to: a row rebuilds with its data or a new width, not with the screen.
class _Screen extends InheritedWidget {
  const new({
    required this.state,
    required this.pane,
    required this.start,
    required super.child,
  });
  final _ConversationState state;
  final double pane;

  /// Where history stops, for the oldest row's divider, once that's known.
  final HistoryStart? start;

  static _ConversationState of(BuildContext c) =>
      c.dependOnInheritedWidgetOfExactType<_Screen>()!.state;

  /// The pane width bubbles size to, for a row under the timeline.
  static double paneOf(BuildContext c) =>
      c.dependOnInheritedWidgetOfExactType<_Screen>()?.pane ?? 0;

  static HistoryStart? startOf(BuildContext c) =>
      c.dependOnInheritedWidgetOfExactType<_Screen>()?.start;

  @override
  bool updateShouldNotify(_Screen old) =>
      pane != old.pane || start != old.start;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<_ConversationState>("state", state))
      ..add(DoubleProperty("pane", pane))
      ..add(StringProperty("start", start?.text));
  }
}

/// One message row under its own [ProviderScope] (#291), watching only its
/// [TimelineRow].
@Dependencies([currentRowKey, chatOffline])
class _TimelineRow extends ConsumerWidget {
  const new({required this.room});
  final String? room;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(StringProperty("room", room));
  }

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final screen = _Screen.of(c);
    final start = _Screen.startOf(c);
    final key = ref.watch(currentRowKeyProvider);
    final row = ref.watch(
      timelineRowsProvider(
        screen.widget.chat.session,
        screen.widget.chat.person.id,
        room: room,
      ).select((rows) => rows[key]),
    );
    // Only a message on its way says it is waiting for a connection (#458).
    final offline =
        (row?.below.delivery ?? false) && ref.watch(chatOfflineProvider);
    if (row == null) return const SizedBox.shrink();
    // Slides with every other row when times are swiped into view (#400).
    return TimeShift(
      child: screen._row(
        c,
        row,
        offline: offline,
        start: start,
      ),
    );
  }
}
