// TextBubble, MessageHolder, TimestampSeparator, DeliveredIndicator, Reaction and
// ConversationTextField adapted from OpenBubbles / BlueBubbles (Apache-2.0).
// Loom supplies projected Matrix events and composer routes; see third_party/openbubbles/NOTICE.
import "dart:async";
import "dart:math" as math;

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:file_selector/file_selector.dart" show openFiles;
import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        DoubleProperty,
        FlagProperty,
        IntProperty,
        IterableProperty,
        ObjectFlagProperty,
        StringProperty,
        defaultTargetPlatform,
        kIsWeb;
import "package:flutter/gestures.dart"
    show PointerDeviceKind, kDoubleTapTimeout;
import "package:flutter/services.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:geolocator/geolocator.dart" show Geolocator;
import "package:go_router/go_router.dart";
import "package:hooks_riverpod/experimental/mutation.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:image_picker/image_picker.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";
import "package:riverpod_annotation/experimental/scope.dart";
import "package:url_launcher/url_launcher.dart";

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
import "../../../components/preview_label.dart";
import "../../../components/rounded_menu_item.dart";
import "../../../components/scroll_edge_fade.dart";
import "../../../components/section.dart";
import "../../../shared/browser_menu.dart";
import "../../../shared/storage.dart";
import "../../composer/application/room_drafts.dart";
import "../../composer/application/send.dart";
import "../../composer/data/attachment_input.dart"
    if (dart.library.js_interop) "../../composer/data/attachment_input_web.dart";
import "../../composer/data/location.dart";
import "../../composer/presentation/attach_panel.dart";
import "../../composer/presentation/emoji_panel.dart";
import "../../composer/presentation/mentions.dart";
import "../../ghost/ghost_ui.dart";
import "../../inbox/application/room_reads.dart";
import "../../media/application/source_resolver.dart";
import "../../media/data/save_attachment.dart";
import "../../media/data/staged_drafts.dart";
import "../../media/data/video_source.dart";
import "../../media/data/voice_recorder.dart";
import "../../media/presentation/audio_player.dart";
import "../../media/presentation/link_card.dart";
import "../../media/presentation/review.dart";
import "../../media/presentation/shared_media.dart";
import "../../networks/chat_adapter.dart";
import "../../networks/reaction_catalog.dart" show tapbacks;
import "../../networks/registry.dart";
import "../../people/application/address_book.dart";
import "../../people/application/ignored.dart";
import "../../people/application/people.dart";
import "../../people/domain/app_profile.dart";
import "../../people/presentation/contact_profile.dart";
import "../../push/data/web_notify.dart";
import "../../session/data/saved_identity.dart"
    if (dart.library.js_interop) "../../session/data/saved_identity_web.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";
import "../../settings/presentation/chat_preferences.dart";
import "../../settings/presentation/route_settings_page.dart";
import "../application/derived.dart";
import "../application/members.dart";
import "../application/outgoing_typing.dart";
import "../application/timeline.dart";
import "../application/timeline_row.dart";
import "../domain/photo_stack.dart";
import "../domain/sender_label.dart";
import "bar_glass.dart";
import "body_text.dart";
import "bubble_style.dart";
import "chat_visuals.dart";
import "expandable_body.dart";
import "jump_controls.dart";
import "location_card.dart";
import "message_arrival.dart";
import "message_menu.dart";
import "message_parts.dart";
import "message_text.dart";
import "photo_stack.dart";
import "reaction_people.dart";
import "select_text.dart";
import "tapback.dart";
import "time_reveal.dart";
import "timeline_divider.dart";

// Bubbles use M3 roles, per the mocks: yours primaryContainer, theirs
// surfaceContainerHigh.
Color _sent(BuildContext c) => Theme.of(c).colorScheme.primaryContainer;
Color _received(BuildContext c) => Theme.of(c).colorScheme.surfaceContainerHigh;

class Conversation extends ConsumerStatefulWidget {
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
  ConsumerState<Conversation> createState() => _ConversationState();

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

class _ConversationState extends ConsumerState<Conversation> {
  late Endpoint route = widget.person.routes.firstWhere(
    (r) => r.roomId == widget.initialRoom,
    orElse: () => widget.person.routes.first,
  );
  String? get _visibleRoom =>
      widget.person.routes.length > 1 &&
          !combinedChat(ref.read(controlProvider(widget.session)))
      ? route.roomId
      : null;

  // All per-row derivations, unread boundaries, pagination triggers and
  // automatic receipts must agree on which messages are actually visible.
  TimelineListProvider get _visibleTimeline => timelineListProvider(
    widget.session,
    widget.person.id,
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

  EventAnnotations? get annotations => widget.session is EventAnnotations
      ? widget.session as EventAnnotations
      : null;
  late final draft = MentionController(
    pill: (m) => _MentionPill(session: widget.session, mention: m),
  );
  final _typing = OutgoingTyping();
  late final AppLifecycleListener _typingLifecycle;

  int _composerEpoch = 0;

  // Probe existing route-scoped drafts only on first opening a combined
  // contact. A user interaction always wins over a delayed storage read.
  Future<void> _preferDraft() async {
    if (_visibleRoom != null ||
        widget.person.routes.length < 2 ||
        replyTo != null ||
        draft.text.isNotEmpty) {
      return;
    }
    final epoch = _composerEpoch;
    bool untouched() =>
        mounted &&
        epoch == _composerEpoch &&
        _visibleRoom == null &&
        !field.hasFocus &&
        editing == null &&
        draft.text.isEmpty &&
        replyTo == null &&
        !_hasMedia &&
        !recording &&
        !capturing &&
        !uploading &&
        !attaching &&
        !panel;
    for (final candidate in [
      route,
      ...widget.person.routes.where((r) => r.roomId != route.roomId),
    ]) {
      if (!untouched()) return;
      final room = candidate.roomId;
      final adapter = _chat(room);
      if (adapter.readOnly) continue;
      try {
        final saved = await adapter.load(_drafts, room);
        if (!untouched()) return;
        if (saved.text.isEmpty &&
            saved.reply == null &&
            (!_persistMedia ||
                (await StagedDrafts.load(
                  adapter.draftOwner,
                  room,
                )).items.isEmpty)) {
          continue;
        }
        if (untouched() &&
            room != route.roomId &&
            widget.person.routes.any((r) => r.roomId == room)) {
          setState(() => _activate(candidate));
        }
        return;
      } on Object {
        // Never replace an unreadable draft. A manual switch can retry it.
        return;
      }
    }
  }

  /// Ghost Mode and the typing setting (device-wide or this room's) allow
  /// sending typing notices here.
  bool _typingAllowed(Control policy) =>
      !ref.read(ghostProvider(widget.session)).isRoomProtected(route.roomId) &&
      policy.value(
        "typing",
        ref.read(typingPreferenceProvider),
        scope: roomScope(route.roomId),
      );

  void _userChangedText(String value) {
    _composerEpoch++;
    if (_chat(route.roomId).readOnly) return;
    if (editing != null ||
        recording ||
        uploading ||
        value.trim().isEmpty ||
        !_typingAllowed(ref.read(controlProvider(widget.session)))) {
      _typing.stop();
      return;
    }
    _typing.input(_registry.forRoom(route.roomId), route.roomId);
  }

  final _inputState = ValueNotifier<(bool, String?)>((false, null));
  void _updateInputState() {
    _inputState.value = (draft.text.trim().isNotEmpty, shortcode(draft.value));
    final q = _chat(route.roomId).members && _caretOk(draft.value)
        ? mentionQuery(draft.text, draft.selection.start)
        : null;
    if (q != _mentionQuery.value) _mentionPick.value = 0;
    _mentionQuery.value = q;
  }

  /// The "@name" being typed (#140), the highlighted row of its picker, and
  /// the room's people once loaded.
  final _mentionQuery = ValueNotifier<String?>(null);
  final _mentionPick = ValueNotifier<int>(0);

  /// The picker's people for the query being typed, if it shows.
  List<Typer> get _mentionRows => !_chat(route.roomId).members
      ? const []
      : switch (_mentionQuery.value) {
          final q? => mentionMatches(
            ref
                    .read(roomMembersProvider(widget.session, route.roomId))
                    .value
                    ?.unlockView ??
                const [],
            q,
            ref.read(profilesProvider(widget.session)),
          ),
          null => const [],
        };

  /// Arrows move the picker's highlight and Tab picks, while it shows;
  /// Enter and Esc are in the composer's shortcuts.
  KeyEventResult _mentionKeys(FocusNode _, KeyEvent k) {
    final rows = _mentionRows;
    if (rows.isEmpty || k is KeyUpEvent) return KeyEventResult.ignored;
    final at = _mentionPick.value;
    switch (k.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        _mentionPick.value = (at + 1) % rows.length;
      case LogicalKeyboardKey.arrowUp:
        _mentionPick.value = (at - 1) % rows.length;
      case LogicalKeyboardKey.tab:
        completeMention(
          _mentionQuery.value!,
          rows[at.clamp(0, rows.length - 1)],
        );
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  /// Up to five people whose name, a word of it, or user ID starts with [q].
  List<Typer> mentionMatches(List<Typer> people, String q, Profiles profiles) {
    final l = q.toLowerCase();
    bool hit(Typer p) =>
        p.name
            .toLowerCase()
            .split(RegExp(r"\s+"))
            .any((w) => w.startsWith(l)) ||
        p.name.toLowerCase().startsWith(l) ||
        p.userId.toLowerCase().startsWith("@$l");
    return people
        .where((p) => hit(p) || hit(profiles.typer(p)))
        .take(5)
        .toList();
  }

  void completeMention(String query, Typer person) {
    final end = draft.selection.start;
    final start = end - query.length - 1;
    final pill = draft.add((
      userId: person.userId,
      label: mentionLabel(person.name, person.userId),
      avatar: person.avatar,
    ));
    draft.value = TextEditingValue(
      text: draft.text.replaceRange(start, end, "$pill "),
      selection: TextSelection.collapsed(offset: start + pill.length + 1),
    );
    field.requestFocus();
  }

  /// Trackers stripped from links as they were typed or pasted (#172):
  /// each cleaned link with the original it came from and the names
  /// removed, for the helper line and its Undo. [_keepTracked] holds the
  /// originals Undo put back, which stay as they are.
  final _stripped = <({String clean, String original, int count})>[];
  final _keepTracked = <String>{};
  bool _stripping = false;
  void _stripTrackers() {
    if (_stripping) return;
    final text = draft.text;
    final found = trackedLinks(text, keep: _keepTracked);
    _stripped.removeWhere((s) => !text.contains(s.clean));
    if (found.isEmpty) return;
    var out = text;
    var sel = draft.selection;
    // Right to left, so earlier offsets stay valid; a caret after a link
    // moves left by what was cut from it.
    for (final f in found.reversed) {
      final cut = (f.end - f.start) - f.clean.length;
      out = out.replaceRange(f.start, f.end, f.clean);
      int moved(int o) => o >= f.end
          ? o - cut
          : o > f.start + f.clean.length
          ? f.start + f.clean.length
          : o;
      if (sel.isValid) {
        sel = sel.copyWith(
          baseOffset: moved(sel.baseOffset),
          extentOffset: moved(sel.extentOffset),
        );
      }
      _stripped.add((
        clean: f.clean,
        original: text.substring(f.start, f.end),
        count: f.removed.length,
      ));
    }
    _stripping = true;
    draft.value = draft.value.copyWith(
      text: out,
      selection: sel,
      composing: TextRange.empty,
    );
    _stripping = false;
  }

  /// Puts the stripped links back as they were, and leaves them alone.
  void _undoStrip() {
    var out = draft.text;
    for (final s in _stripped) {
      final i = out.indexOf(s.clean);
      if (i < 0) continue;
      out = out.replaceRange(i, i + s.clean.length, s.original);
      _keepTracked.add(s.original);
    }
    _stripped.clear();
    _stripping = true;
    draft.value = TextEditingValue(
      text: out,
      selection: TextSelection.collapsed(offset: out.length),
    );
    _stripping = false;
    setState(() {});
  }

  final scroll = ScrollController();
  late final _drafts = RoomDrafts(
    ref.read(deviceSettingsProvider),
    widget.session.userId(),
  );
  Timer? _draftTimer;
  // Rooms whose saved draft has yet to go to the account. It follows a pause
  // in typing rather than every save, and goes at once on leaving the chat.
  final _unsynced = <String>{};
  Timer? _syncTimer;
  late final void Function() _stopPageListener;
  late final void Function() _stopAttachments;
  late NetworkRegistry _registry;
  ChatAdapter _chat(String room) => _registry.forRoom(room).chat;
  final _draftTickets = <String, Object>{};
  bool _loadingDraft = false;

  void saveDraft() {
    _draftTimer?.cancel();
    if (editing != null || uploading) return;
    final room = route.roomId;
    if (_chat(room).readOnly) return;
    if (!_loadingDraft || draft.text.isNotEmpty || replyTo != null) {
      _loadingDraft = false;
      unawaited(_saveText(room, _hasMedia ? "" : draft.text, replyTo));
      _unsynced.add(room);
      _syncTimer?.cancel();
      _syncTimer = Timer(const Duration(seconds: 2), syncDrafts);
    }
    unawaited(_storeMedia());
  }

  void syncDrafts() {
    _syncTimer?.cancel();
    for (final room in _unsynced) {
      // A draft that can't sync now stays on this device and is retried.
      unawaited(
        _chat(room).syncDraft(_drafts, room).catchError((Object _) {}),
      );
    }
    _unsynced.clear();
  }

  void queueDraft() {
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(milliseconds: 300), saveDraft);
  }

  Future<void> _saveText(String room, String text, Event? reply) async {
    try {
      await _chat(room).save(_drafts, room, (text: text, reply: reply));
    } on Object {
      if (mounted && route.roomId == room) {
        setState(() => error = "Could not save this draft.");
      }
    }
  }

  Future<void> _finishRestore(
    String room,
    Future<ChatDraft> loading,
    Object ticket,
  ) async {
    try {
      final saved = await loading;
      if (!mounted ||
          route.roomId != room ||
          _draftTickets[room] != ticket ||
          !_loadingDraft ||
          draft.text.isNotEmpty ||
          editing != null ||
          _hasMedia) {
        return;
      }
      setState(() {
        draft.text = saved.text;
        _reply ??= saved.reply;
      });
    } on Object {
      if (mounted && route.roomId == room) {
        setState(() => error = "Could not restore this draft.");
      }
    } finally {
      if (mounted && route.roomId == room && _draftTickets[room] == ticket) {
        _loadingDraft = false;
      }
    }
  }

  void restoreDraft() {
    final room = route.roomId;
    _loadingDraft = false;
    _reply = ref.read(pendingRepliesProvider).remove(room);
    final adapter = _chat(room);
    if (adapter.readOnly) {
      draft.clear();
      return;
    }
    final saved = adapter.load(_drafts, room);
    if (saved is Future<ChatDraft>) {
      draft.clear();
      _loadingDraft = true;
      final ticket = _draftTickets[room] = Object();
      unawaited(_finishRestore(room, saved, ticket));
    } else {
      draft.text = saved.text;
      _reply ??= saved.reply;
      final ticket = _draftTickets[room] = Object();
      unawaited(_takeNewer(room, adapter, saved.text, _reply, ticket));
    }
  }

  /// Swaps in a newer draft from beyond this device, unless the composer has
  /// been touched since it opened on [text] and [reply].
  Future<void> _takeNewer(
    String room,
    ChatAdapter adapter,
    String text,
    Event? reply,
    Object ticket,
  ) async {
    final ChatDraft? newer;
    try {
      newer = await adapter.newerDraft(_drafts, room);
    } on Object {
      return;
    }
    if (newer == null ||
        !mounted ||
        route.roomId != room ||
        _draftTickets[room] != ticket ||
        draft.text != text ||
        !identical(_reply, reply) ||
        editing != null ||
        uploading ||
        _hasMedia) {
      return;
    }
    setState(() {
      draft.text = newer!.text;
      _reply = newer.reply;
    });
  }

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

  /// The message bar, and how far its top is below the controls' top (a send
  /// label or an error row can sit above it). Null where there is no bar.
  final GlobalKey _bar = GlobalKey();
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
    final bar = _bar.currentContext?.findRenderObject() as RenderBox?;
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

  /// The header says "Offline · reconnecting" only once sync has failed
  /// twice in a row or for 10 s straight, and stops on its first success.
  /// A single failed request, such as one cut off by the app pausing,
  /// recovers on the next and shouldn't flash it.
  bool offline = false;
  int _syncFailures = 0;
  Timer? _offlineSoon;

  VoidCallback? _disconnectStatus;

  void _observeConnection() {
    _disconnectStatus?.call();
    _offlineSoon?.cancel();
    _offlineSoon = null;
    offline = false;
    _syncFailures = 0;
    _disconnectStatus = _chat(route.roomId)
        .listenConnection(ref, _onConnection);
  }

  void _onConnection(bool connected) {
    if (!mounted) return;
    if (connected) {
      if (_syncFailures > 0 || _retryReads.isNotEmpty) _scheduleRead();
      _syncFailures = 0;
      _offlineSoon?.cancel();
      _offlineSoon = null;
      if (offline) setState(() => offline = false);
      return;
    }
    _syncFailures++;
    if (_syncFailures >= 2) {
      _offlineSoon?.cancel();
      if (!offline) setState(() => offline = true);
      return;
    }
    _offlineSoon ??= Timer(const Duration(seconds: 10), () {
      if (mounted && _syncFailures > 0) setState(() => offline = true);
    });
  }

  @override
  void initState() {
    super.initState();
    _registry = ref.read(networkRegistryProvider(widget.session));
    // A new registry can change what every adapter allows (link previews,
    // members), so the kept row widgets are dropped with the old one. The
    // watch in build rebuilds; these listeners only keep state in step and
    // never call setState, which a provider flush during a build forbids.
    ref.listenManual(networkRegistryProvider(widget.session), (_, next) {
      _registry = next;
      _rowWidgets.clear();
    });
    // Ghost Mode or the typing setting turning off stops a typing notice
    // already sent, without rebuilding the chat for every Control change.
    ref
      ..listenManual(controlProvider(widget.session), (_, policy) {
        if (!_typingAllowed(policy)) _typing.stop();
      })
      ..listenManual(ghostProvider(widget.session), (_, ghost) {
        if (ghost.isRoomProtected(route.roomId)) _typing.stop();
      });
    // The combined-chat setting decides whether one room or all show.
    ref.listenManual(
      controlProvider(widget.session).select(combinedChat),
      (_, _) => _syncVisibleRoom(),
    );
    _persistMedia =
        widget.session.storesOnDevice &&
        (kIsWeb || defaultTargetPlatform == TargetPlatform.android);
    restoreDraft();
    unawaited(_restoreMedia());
    unawaited(_preferDraft());
    _updateInputState();
    draft.addListener(_stripTrackers);
    draft.addListener(_updateInputState);
    draft.addListener(queueDraft);
    _typingLifecycle = AppLifecycleListener(
      onInactive: _typing.stop,
      onHide: () {
        _typing.stop();
        if (_draftTimer?.isActive ?? false) saveDraft();
        syncDrafts();
      },
      onResume: _scheduleRead,
    );
    ref.listenManual(typingPreferenceProvider, (_, enabled) {
      if (!enabled) _typing.stop();
    });
    field.addListener(() {
      if (!field.hasFocus) _typing.stop();
    });
    _stopPageListener = onPageExit(() {
      _typing.stop();
      saveDraft();
    });
    _stopAttachments = listenForAttachments(
      accepts: (point) {
        if (_chat(route.roomId).readOnly ||
            uploading ||
            voice != null ||
            capturing ||
            recording ||
            editing != null ||
            ModalRoute.of(context)?.isCurrent != true) {
          return false;
        }
        if (point == null) return field.hasFocus;
        final box = context.findRenderObject() as RenderBox?;
        return box != null && box.size.contains(box.globalToLocal(point));
      },
      onFiles: addPhotos,
    );
    _observeConnection();
    final rooms = ref.read(unifiedRoomsProvider(widget.session)).value;
    _shownRoom = _visibleRoom;
    final ids = {
      for (final r in widget.person.routes)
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
    // A wide window shows the attach panel as a popover; a narrow one in
    // the keyboard's place.
    if (attaching && context.isWide != attachMenu.isOpen) _syncAttachMenu();
  }

  /// v3 sync hands the timeline only what arrived live, so history comes
  /// from back-pagination: on open, then whenever the top is near.
  bool paging = false;
  bool atStart = false;
  int _pageGeneration = 0;

  Iterable<Endpoint> get _visibleRoutes => widget.person.routes.where(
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
    if (!scroll.hasClients) return;
    final bottom = scroll.position.minScrollExtent;
    if (MediaQuery.disableAnimationsOf(context)) return scroll.jumpTo(bottom);
    scroll.animateTo(
      bottom,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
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
    final key = widget.matches[index];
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
  TimelineView get _view =>
      ref.read(timelineViewProvider(widget.session, widget.person.id).notifier);

  String? error;
  final recorder = VoiceRecorder();
  bool recording = false;
  bool capturing = false;

  /// Picked photos waiting in the composer for a caption, in pick order.
  final picks = <XFile>[];

  /// Web and desktop: photos browsed in this chat, newest first.
  final library = <XFile>[];

  /// The attach panel (stock2b, 5) in the keyboard's place.
  bool get attaching => _attaching;
  set attaching(bool open) {
    if (open == _attaching) return;
    _attaching = open;
    _syncAttachMenu();
  }

  bool _attaching = false;
  bool _attachMenuSync = false;

  /// The attach popover follows [attaching] on wide layouts. MenuController
  /// opens and closes outside build, so this runs after the frame, once
  /// [attaching] or the layout width changed.
  void _syncAttachMenu() {
    if (_attachMenuSync) return;
    _attachMenuSync = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _attachMenuSync = false;
      if (!mounted) return;
      final open = context.isWide && attaching;
      if (open == attachMenu.isOpen) return;
      if (open) {
        attachMenu.open();
      } else {
        attachMenu.close();
      }
    });
  }

  bool get _inlineAndroidTray =>
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android &&
      !context.isWide;
  Timer? _keyboardHandoff;
  VoiceDraft? voice;
  final _captions = Map<XFile, String>.identity();
  int _processed = 0;
  int _total = 0;
  bool _retry = false;
  bool _storedMedia = false;
  late final bool _persistMedia;
  String get _draftUser => _chat(route.roomId).draftOwner;
  int _generation = 0;
  bool get _hasMedia => voice != null || picks.isNotEmpty;
  List<ReviewPick> get _items => [
    if (voice case final v?) (file: v.file, caption: draft.text),
    for (final (i, file) in picks.indexed)
      (file: file, caption: i == 0 ? draft.text : _captions[file] ?? ""),
  ];

  Future<void> _restoreMedia() async {
    if (!_persistMedia || _chat(route.roomId).readOnly) return;
    final version = ++_generation;
    final room = route.roomId;
    final text = draft.text;
    try {
      final saved = await StagedDrafts.load(_draftUser, room);
      if (!mounted ||
          version != _generation ||
          saved.items.isEmpty ||
          _hasMedia ||
          editing != null ||
          recording ||
          capturing ||
          draft.text != text) {
        return;
      }
      setState(() {
        _storedMedia = true;
        if (saved.voiceMs case final ms?) {
          voice = VoiceDraft(file: saved.items.single.file, durationMs: ms);
          draft.text = saved.items.single.caption;
        } else {
          _replacePicks(saved.items);
        }
      });
    } on Object {
      if (mounted && version == _generation) {
        setState(() => error = "Could not restore attachments.");
      }
    }
  }

  Future<void> _storeMedia() async {
    if (!_persistMedia || (!_storedMedia && !_hasMedia)) return;
    final version = ++_generation;
    _storedMedia = _hasMedia;
    try {
      await StagedDrafts.save(
        _draftUser,
        route.roomId,
        _items,
        voice?.durationMs,
      );
    } on Object {
      if (mounted && version == _generation) {
        _storedMedia = true;
        setState(
          () => error = "Could not save this draft. Keep the chat open. The limit is 32 MB.",
        );
      }
    }
  }

  void _replacePicks(List<ReviewPick> items) {
    picks
      ..clear()
      ..addAll(items.map((item) => item.file));
    _captions
      ..clear()
      ..addEntries(items.map((item) => MapEntry(item.file, item.caption)));
    draft.text = items.firstOrNull?.caption ?? "";
  }

  Future<void> _review() async {
    if (uploading) return;
    final result = await reviewMedia(context, _items);
    if (mounted && result != null && !uploading) {
      setState(() => _replacePicks(result));
      saveDraft();
    }
  }

  bool uploading = false;

  /// The message the composer replies to (reply bar A1).
  Event? _reply;
  Event? get replyTo => _reply;
  set replyTo(Event? target) {
    _reply = target;
    queueDraft();
  }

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
        widget.matches.isNotEmpty &&
        _rows.containsKey(widget.matches.first)) {
      _openedMatch = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _jumpToMatch(0);
      });
    }
  }

  double _bubbleMax(BuildContext c) => bubbleMax(c, _Screen.paneOf(c));

  /// Newest event per room this device sent a read receipt for.
  final _readUpTo = <String, String>{};

  void insert(String value) {
    if (_chat(route.roomId).readOnly) return;
    final selection = draft.selection;
    final start = selection.isValid ? selection.start : draft.text.length;
    draft.value = TextEditingValue(
      text: draft.text.replaceRange(
        start,
        selection.isValid ? selection.end : start,
        value,
      ),
      selection: TextSelection.collapsed(offset: start + value.length),
    );
  }

  /// Emoji panel in the keyboard's place (stock1, 3). When [reactTo] is set,
  /// the panel picks a reaction for that message instead of typing.
  bool panel = false;
  Event? reactTo;
  final field = FocusNode();
  final emojiMenu = MenuController();
  final GlobalKey _emojiButton = GlobalKey();

  /// The emoji popover's focus while open, so Esc reaches it first.
  final _emojiFocus = FocusNode(debugLabel: "emoji popover");

  /// Wide layouts: the attach panel as a popover, open while [attaching].
  final attachMenu = MenuController();

  static final _shortcode = RegExp(
    r"(?:^|\s):([a-z0-9_+\-]+)$",
    caseSensitive: false,
  );
  bool _caretOk(TextEditingValue v) =>
      field.hasFocus &&
      v.selection.isValid &&
      v.selection.isCollapsed &&
      v.composing.isCollapsed;

  String? shortcode(TextEditingValue v) {
    if (!_caretOk(v)) return null;
    return _shortcode
        .firstMatch(v.text.substring(0, v.selection.start))
        ?.group(1);
  }

  void completeEmoji(String prefix, String emoji) {
    final end = draft.selection.start;
    final start = end - prefix.length - 1;
    draft.value = TextEditingValue(
      text: draft.text.replaceRange(start, end, emoji),
      selection: TextSelection.collapsed(offset: start + emoji.length),
    );
    field.requestFocus();
  }

  void emoji() {
    widget.tick();
    if (emojiMenu.isOpen) {
      emojiMenu.close();
      field.requestFocus();
    } else if (panel) {
      setState(() => panel = false);
      field.requestFocus();
    } else {
      openEmoji(null);
    }
  }

  Future<void> pickEmoji(String e) async {
    final target = reactTo;
    if (emojiMenu.isOpen) {
      emojiMenu.close();
      if (target == null) field.requestFocus();
    }
    if (target == null) return insert(e);
    setState(() {
      panel = false;
      reactTo = null;
    });
    await toggleTapback(target, e);
  }

  /// The add button opens the attach panel; with the panel open it is the
  /// keyboard button that closes it (stock2b, 5). Wide layouts show the
  /// panel as a popover over the add button.
  void attach() {
    if (_chat(route.roomId).readOnly) return;
    widget.tick();
    _keyboardHandoff?.cancel();
    if (attaching) {
      // A second tap should still hit the toggle before Android delivers
      // its first IME inset. Release the space even without a soft keyboard.
      if (_inlineAndroidTray) {
        _keyboardHandoff = Timer(kDoubleTapTimeout, () {
          setState(() => _keyboardHandoff = null);
        });
      }
      setState(() => attaching = false);
      field.requestFocus();
    } else {
      field.unfocus();
      setState(() {
        attaching = true;
        panel = false;
        error = null;
      });
    }
  }

  void togglePick(XFile x) {
    if (_chat(route.roomId).readOnly) return;
    if (uploading || recording || voice != null) return;
    setState(() {
      final i = picks.contains(x)
          ? picks.indexOf(x)
          : picks.indexWhere((p) => p.path == x.path);
      if (i >= 0) {
        _replacePicks(_items..removeAt(i));
        if (picks.isEmpty) _retry = false;
      } else {
        picks.add(x);
      }
    });
    saveDraft();
  }

  void addPhotos(List<XFile> files) {
    if (_chat(route.roomId).readOnly) return;
    if (uploading || recording || voice != null || editing != null) return;
    setState(() {
      library.insertAll(0, files);
      picks.addAll(files);
    });
    saveDraft();
  }

  Future<void> browse() async {
    if (_chat(route.roomId).readOnly) return;
    try {
      final files = await ImagePicker().pickMultipleMedia();
      if (mounted && files.isNotEmpty) addPhotos(files);
    } on Object {
      if (mounted) setState(() => error = "Could not open these photos.");
    }
  }

  Future<void> attachAction(String action) async {
    if (_chat(route.roomId).readOnly) return;
    switch (action) {
      case "Camera":
        try {
          final f = await ImagePicker().pickImage(source: ImageSource.camera);
          if (mounted && f != null) addPhotos([f]);
        } on Object {
          if (mounted) setState(() => error = "Could not open the camera.");
        }
      case "File":
        try {
          final picked = await openFiles();
          if (mounted &&
              picked.isNotEmpty &&
              !uploading &&
              !recording &&
              voice == null) {
            setState(() {
              picks.addAll(picked);
              attaching = false;
            });
            saveDraft();
          }
        } on Object {
          if (mounted) setState(() => error = "Could not open this file.");
        }
      case "Location":
        await shareLocation();
      case "Contact":
        final people = ref
            .read(contactsProvider(widget.session))
            .where((p) => p.kind == Kind.chats && p.routes.isNotEmpty);
        final handle = await showDialog<String>(
          context: context,
          builder: (c) => Dialog(
            child: ListView(
              shrinkWrap: true,
              children: [
                const Section("Share a contact"),
                for (final p in people)
                  ListTile(
                    title: Text(p.name),
                    subtitle: Text(p.routes.first.handle),
                    leading: Avatar(p, size: 40),
                    onTap: () =>
                        Navigator.pop(c, "${p.name}: ${p.routes.first.handle}"),
                  ),
              ],
            ),
          ),
        );
        if (mounted && handle != null) insert(handle);
    }
  }

  /// Location from the attach panel: the browser or Android asks for
  /// permission on this tap, then Loom shows exactly what it will send.
  Future<void> shareLocation() async {
    if (_chat(route.roomId).readOnly) return;
    if (capturing) return;
    setState(() {
      capturing = true;
      error = null;
    });
    try {
      final point = await currentLocation();
      if (!mounted) return;
      final net = route.network;
      final ok = await context.confirm(
        title: "Send your location?",
        action: "Send",
        icon: Symbols.location_on_rounded,
        subject: Text(
          [
            coords(point),
            if (point.accuracy case final a?) "±${a.round()} m",
          ].join(" · "),
          style: type(
            15,
            FontWeight.w400,
            Theme.of(context).colorScheme.onSurface,
          ),
        ),
        network: net,
        destructive: false,
        note: "Sent once to ${widget.person.name} via ${net.label}",
      );
      if (!ok || !mounted) return;
      final issue = await _chat(route.roomId)
          .location(route.roomId, "Location: ${coords(point)}", geoUri(point));
      if (mounted && issue != null) setState(() => error = issue);
      if (mounted) setState(() => attaching = false);
    } on LocationUnavailable catch (e) {
      if (mounted) setState(() => error = e.reason);
    } on Object {
      if (mounted) setState(() => error = "Could not get your location.");
    } finally {
      if (mounted) setState(() => capturing = false);
    }
  }

  Future<void> _record({bool discard = false}) async {
    if (_chat(route.roomId).readOnly) return;
    if (capturing || uploading || editing != null || picks.isNotEmpty) return;
    _typing.stop();
    setState(() {
      capturing = true;
      error = null;
      attaching = false;
    });
    try {
      if (discard) {
        if (recording) await recorder.cancel();
        if (!mounted) return;
        voice = null;
        recording = false;
        draft.clear();
      } else if (recording) {
        final result = await recorder.stop();
        if (!mounted) return;
        voice = result;
        recording = false;
      } else if (await recorder.start()) {
        recording = true;
      } else {
        error = "Microphone permission is needed to record.";
      }
      if (mounted) saveDraft();
    } on Object {
      recording = false;
      error = "Could not capture this attachment.";
    } finally {
      if (mounted) setState(() => capturing = false);
    }
  }

  @override
  void dispose() {
    _typing.stop();
    _disconnectStatus?.call();
    _typingLifecycle.dispose();
    _flashTimer?.cancel();
    _readTimer?.cancel();
    _offlineSoon?.cancel();
    _keyboardHandoff?.cancel();
    saveDraft();
    syncDrafts();
    _stopPageListener();
    _stopAttachments();
    unawaited(recorder.dispose());
    draft.dispose();
    field.dispose();
    _tapTimeout?.cancel();
    _emojiFocus.dispose();
    _inputState.dispose();
    _mentionQuery.dispose();
    _mentionPick.dispose();
    scroll.dispose();
    super.dispose();
  }

  Future<void> send() async {
    if (_chat(route.roomId).readOnly) return;
    if (recording || capturing || uploading) return;
    final raw = draft.text.trim();
    if (raw.isEmpty) return;
    widget.tick();
    setState(() => error = null);
    final target = route;
    final quoted = replyTo;
    final text = draft.toMarkdown(raw);
    if (editing case final e?) {
      if (raw == e.body) return cancelEdit();
      if (await _chat(e.roomId).edit(ref, e, raw, text)) {
        if (mounted) cancelEdit();
      } else if (mounted) {
        setState(() => error = "Edit not confirmed.");
      }
      return;
    }
    if (quoted != null && quoted.roomId != target.roomId) {
      setState(() => error = "Choose the original network to reply.");
      return;
    }
    // The field stays editable during a send (#120): clear it now, so text
    // typed meanwhile starts the next message, and put it back on failure.
    setState(() => replyTo = null);
    _typing.stop();
    draft.clear();
    saveDraft();
    final issue = await _chat(target.roomId)
        .send(ref, target.roomId, raw, text, quoted);
    if (issue != null) {
      putBack(target, raw, quoted);
      if (mounted && route == target) setState(() => error = issue);
      return;
    }
    if (mounted && route == target) {
      if (scroll.hasClients) {
        final bottom = scroll.position.minScrollExtent;
        if (MediaQuery.disableAnimationsOf(context)) {
          scroll.jumpTo(bottom);
        } else {
          scroll.animateTo(
            bottom,
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOut,
          );
        }
      }
    }
  }

  /// Restores an unsent draft to [target], unless something new was typed
  /// there since.
  void putBack(Endpoint target, String text, Event? reply) {
    if (mounted && route == target) {
      if (draft.text.trim().isNotEmpty) return;
      draft.text = text;
      setState(() => replyTo = reply);
      saveDraft();
    } else {
      unawaited(_restoreFailed(target.roomId, text, reply));
    }
  }

  Future<void> _restoreFailed(String room, String text, Event? reply) async {
    try {
      final existing = await _chat(room).load(_drafts, room);
      if (existing.text.trim().isEmpty && existing.reply == null) {
        await _saveText(room, text, reply);
      }
    } on Object {
      if (mounted) {
        setState(() => error = "Could not recover the failed draft.");
      }
    }
  }

  /// Saves a file attachment's original bytes where the user picks (#92).
  Future<void> download(MediaInfo media) async {
    setState(() => error = null);
    // Only the name: a bridged file name may carry a path.
    final name = media.filename
        .split(RegExp(r"[/\\]"))
        .last
        .replaceAll(RegExp(r"[\x00-\x1f\x7f]"), "")
        .trim();
    try {
      await saveAttachment(
        bytes: Uint8List.fromList(
          await widget.session.resolveMediaBytes(source: media.source),
        ),
        filename: switch (name) {
          "" || "." || ".." => "attachment",
          _ => name,
        },
        mimeType: media.mimetype ?? "application/octet-stream",
      );
    } on Object {
      if (mounted) setState(() => error = "File not downloaded.");
    }
  }

  Network networkOf(String roomId) => widget.person.routes
      .firstWhere((r) => r.roomId == roomId, orElse: () => route)
      .network;

  @override
  void didUpdateWidget(Conversation oldWidget) {
    super.didUpdateWidget(oldWidget);
    _followRoutes(oldWidget);
    // One route left or a second arrived: the chat may now show one room
    // or all of them.
    _syncVisibleRoom();
    if (widget.person.id != oldWidget.person.id) _listenTimeline();
  }

  void _followRoutes(Conversation oldWidget) {
    final routes = widget.person.routes;
    final current = routes.where((r) => r.roomId == route.roomId).firstOrNull;
    final target = widget.initialRoom;
    final next = target == oldWidget.initialRoom
        ? current
        : routes.where((r) => r.roomId == target).firstOrNull ?? current;
    if (next?.roomId == route.roomId) {
      route = next!;
      return;
    }
    if (routes.isEmpty || uploading || recording || capturing) return;
    if (editing != null) cancelEdit();
    _typing.stop();
    _activate(next ?? routes.first);
  }

  void pickRoute(Endpoint r) {
    _composerEpoch++;
    if (r == route || editing != null || uploading || recording || capturing) {
      return;
    }
    _typing.stop();
    widget.tick();
    setState(() => _activate(r));
    if (GoRouter.maybeOf(context) case final router?) {
      router.go(Uri(pathSegments: ["", "room", r.roomId]).toString());
    }
  }

  void _activate(Endpoint next) {
    _composerEpoch++;
    saveDraft();
    _generation++;
    route = next;
    _syncVisibleRoom();
    _observeConnection();
    error = null;
    voice = null;
    _storedMedia = false;
    _replacePicks([]);
    restoreDraft();
    unawaited(_restoreMedia());
  }

  void startReply(Event e) {
    if (!_chat(e.roomId).canReply(e)) {
      setState(() => error = "This message can no longer receive replies.");
      return;
    }
    if (_hasMedia || uploading || recording || capturing) return;
    if (route.roomId != e.roomId) _typing.stop();
    if (editing != null) cancelEdit();
    if (route.roomId != e.roomId) {
      ref.read(pendingRepliesProvider)[e.roomId] = e;
      pickRoute(widget.person.routes.firstWhere((r) => r.roomId == e.roomId));
      return;
    }
    setState(() {
      replyTo = e;
    });
    field.requestFocus();
  }

  /// Opens the emoji picker: typing when [e] is null, else reacting to [e].
  /// On wide layouts the picker is a popover, beside [at] (a message's React
  /// button, in global coordinates) when given, else above the composer's
  /// emoji button.
  void openEmoji(Event? e, {Rect? at}) {
    final choices = e == null
        ? null
        : _chat(e.roomId).reactions(networkOf(e.roomId));
    if (e != null && choices != null) {
      if (_reacts(e)) unawaited(_reactionPicker(e, choices));
      return;
    }
    field.unfocus();
    final popover = context.isWide;
    setState(() {
      panel = !popover;
      attaching = false;
      reactTo = e;
    });
    if (popover) emojiMenu.open(position: at == null ? null : _besides(at));
    // The composer gives up focus, so the picker takes it and Esc reaches
    // the picker before the composer's own Esc.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_emojiFocus.context != null) _emojiFocus.requestFocus();
    });
  }

  /// Where the emoji popover goes beside [at], relative to the composer's
  /// emoji button that anchors it: the side of [at] with room, top-aligned
  /// with it, or bottom-aligned when that would run off the bottom.
  Offset? _besides(Rect at) {
    final anchor = _emojiButton.currentContext?.findRenderObject();
    final screen = Overlay.of(context).context.findRenderObject();
    if (anchor is! RenderBox || screen is! RenderBox) return null;
    const edge = 12.0;
    const gap = 4.0;
    const s = emojiPopoverSize;
    final area = (Offset.zero & screen.size).deflate(edge);
    final rect = Rect.fromPoints(
      screen.globalToLocal(at.topLeft),
      screen.globalToLocal(at.bottomRight),
    );
    var x = rect.right + gap;
    if (x + s.width > area.right) x = rect.left - gap - s.width;
    var y = rect.top;
    if (y + s.height > area.bottom) y = rect.bottom - s.height;
    final topLeft = Offset(
      x.clamp(area.left, math.max(area.left, area.right - s.width)),
      y.clamp(area.top, math.max(area.top, area.bottom - s.height)),
    );
    return topLeft - screen.globalToLocal(anchor.localToGlobal(Offset.zero));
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

  bool _reacts(Event e) =>
      _chat(e.roomId).canReact(e) &&
      (ref
              .read(unifiedRoomsProvider(widget.session))
              .value
              ?.where((r) => r.id == e.roomId)
              .firstOrNull
              ?.reactions ??
          true);

  /// Long-press on a bubble: the locked menu (longpress3). A mouse gets a
  /// context menu beside [at]. Delete asks first with the locked confirm
  /// dialog (confirm2, L1).
  Future<void> react(Event e, BuildContext bubble, {Rect? at}) async {
    widget.tick();
    final box = bubble.findRenderObject()! as RenderBox;
    final own = e.delivery != Delivery.received;
    final from = box.localToGlobal(Offset.zero) & box.size;
    final adapter = _chat(e.roomId);
    final choices = adapter.reactions(networkOf(e.roomId));
    final quick = reactionsFor(ref, widget.session, roomScope(e.roomId)).quick;
    final picked = await showMessageMenu(
      context,
      event: e,
      session: widget.session,
      own: own,
      from: from,
      at: at,
      reactions: _reacts(e),
      reply: adapter.canReply(e),
      // An edit would send its "* Name" line back as ordinary text.
      edit: e.kind != "emote" && adapter.canChange(e, unsend: false),
      delete: adapter.canChange(e, unsend: true),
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
        startReply(e);
      case MessageAction.hide:
        _view.hide((e.roomId, e.id));
        try {
          await adapter.hide(ref.read(controlProvider(widget.session)), e);
        } on Object {
          if (mounted) {
            _view.hide((e.roomId, e.id), hidden: false);
            setState(() => error = "Could not delete this message for you.");
          }
        }
      case MessageAction.ignore:
        if (!await context.confirmIgnore(_senderLabel(e))) return;
        try {
          await adapter.ignore(e);
        } on Object {
          if (mounted) setState(() => error = "Could not ignore this person.");
        }
      case MessageAction.save:
        await download(e.media!);
      case MessageAction.selectLong:
        await context.openPage<void>(
          SelectTextPage(
            body: e.body,
            sender: own ? "You" : widget.person.name,
            time: e.time,
          ),
        );
      case MessageAction.moreReactions:
        openEmoji(e, at: from);
      case MessageAction.edit:
        edit(e);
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
              session: widget.session,
            ),
          ),
          network: net,
          note: adapter.removalNotice(net),
        );
        if (!ok || !mounted) return;
        try {
          await adapter.remove(e);
        } on Object {
          if (mounted) setState(() => error = "Delete not confirmed.");
        }
      case ReactWith(:final key):
        await toggleTapback(e, key);
    }
  }

  /// Lightbox A over the chat's photos, oldest first (stock2, 8).
  Future<void> openLightbox(Event at) {
    final p = widget.person;
    final photos = [
      for (final e in ref.read(_visibleTimeline))
        if (e.kind != "sticker" && _viewable(e.media)) e,
    ];
    // Groups name and show the actual sender, as their bubbles do.
    final rooms = ref.read(unifiedRoomsProvider(widget.session)).value?.unlock;
    final group = p.routes.any(
      (r) => rooms?.any((x) => x.id == r.roomId && !x.isDirect) ?? false,
    );
    return screens.openLightbox(
      context,
      session: widget.session,
      items: photos.isEmpty ? [at] : photos,
      at: at,
      sender: (e) => e.delivery != Delivery.received
          ? "You"
          : group
          ? _senderLabel(e)
          : p.name,
      // Your own photos show your account photo.
      avatar: (e) => e.delivery == Delivery.received
          ? group
                ? SizedBox.square(
                    dimension: 32,
                    child: FittedBox(
                      child: _SenderFace(
                        session: widget.session,
                        name: _senderLabel(e),
                        avatar: e.senderAvatar,
                      ),
                    ),
                  )
                : Avatar(p, size: 32, badges: false)
          : AccountPhoto(session: widget.session, size: 32),
      network: (e) => networkOf(e.roomId),
      reacts: _reacts,
      onReply: (e) {
        if (!mounted) return;
        startReply(e);
      },
      onReact: (e) {
        if (!mounted) return;
        openEmoji(e);
      },
    );
  }

  /// Edit happens in the composer: the bar above the field says what is
  /// being edited, the draft holds its text, and send saves it.
  Event? editing;
  (TextEditingValue, Event?)? _beforeEdit;

  void edit(Event e) {
    if (_hasMedia ||
        uploading ||
        recording ||
        capturing ||
        _chat(e.roomId).readOnly) {
      return;
    }
    if (route.roomId != e.roomId) {
      final next = widget.person.routes
          .where((r) => r.roomId == e.roomId)
          .firstOrNull;
      if (next == null) return;
      if (editing != null) cancelEdit();
      pickRoute(next);
    }
    _typing.stop();
    if (editing == null) {
      saveDraft();
      _beforeEdit = (draft.value, replyTo);
    }
    setState(() {
      editing = e;
      replyTo = null;
      panel = false;
      attaching = false;
      picks.clear();
      draft.value = TextEditingValue(
        text: e.body,
        selection: TextSelection.collapsed(offset: e.body.length),
      );
    });
    field.requestFocus();
  }

  void cancelEdit() => setState(() {
    editing = null;
    draft.value = _beforeEdit?.$1 ?? TextEditingValue.empty;
    replyTo = _beforeEdit?.$2;
    _beforeEdit = null;
  });

  @override
  Widget build(BuildContext c) {
    // Side effects live in initState, didChangeDependencies, the listeners
    // and the events that cause them; build only reads. These two watches
    // only rebuild: the listeners in initState already moved [_registry]
    // and [_shownRoom].
    ref
      ..watch(networkRegistryProvider(widget.session))
      ..watch(controlProvider(widget.session).select(combinedChat));
    final p = widget.person;
    final widePicker = c.isWide;
    final attachPanel = AttachPanel(
      picks: picks,
      library: library,
      onToggle: togglePick,
      onBrowse: () => unawaited(browse()),
      onAction: (a) => unawaited(attachAction(a)),
    );
    // Only whether the chat loaded: each new snapshot already rebuilds
    // through the timeline below when it changes what shows.
    final s = ref.watch(
      mergedConversationProvider(
        widget.session,
        p.id,
      ).select((s) => (hasValue: s.hasValue, hasError: s.hasError)),
    );
    final list = ref.watch(_visibleTimeline).unlockView;
    final command = ref.watch(sendMessage((widget.session, route.roomId)));
    final sending = command is MutationPending || uploading;
    final busy = sending || capturing || recording || voice != null;
    // The gap under the composer matches the 12 dp at its sides (#393). A
    // system inset below the chat already supplies part of it.
    final composerGap = math.max<double>(
      4,
      12 - MediaQuery.paddingOf(c).bottom,
    );
    final chips = ref.watch(chipOrderProvider(widget.session, p.id)).unlockView;
    // Only what this chat reads from its own rooms, so another room's
    // update (a message elsewhere, its unread count) leaves it alone.
    final rooms = ref.watch(
      roomMapProvider(widget.session).select((all) {
        final mine = {
          for (final r in [...p.routes, ...chips]) r.roomId,
        };
        return (
          local: all[route.roomId]?.localBridge,
          // Faces only make sense with more than one other reader possible.
          group: p.routes.any((r) => all[r.roomId]?.isDirect == false),
          direct: p.routes.every((r) => all[r.roomId]?.isDirect == true),
          inGroup: all[route.roomId]?.isDirect == false,
          unread: ISet({
            for (final id in mine)
              if (all[id] case final room?
                  when room.markedUnread || room.unread > BigInt.zero)
                id,
          }),
        );
      }),
    );
    final local = rooms.local;
    final group = rooms.group;
    final direct = rooms.direct;
    final reads = ref.watch(
      roomReadsProvider(widget.session).select(
        (read) => ISet({...chips.map((r) => r.roomId).where(read.contains)}),
      ),
    );
    // Header per the mocks: 64 dp, 40 dp avatar with its badge, name, and a
    // status line ("Active on X · 2m", from their latest message here).
    final heard = list.where((e) => e.delivery == Delivery.received).lastOrNull;
    final heardOn = heard == null
        ? null
        : p.routes.where((r) => r.roomId == heard.roomId).firstOrNull?.network;
    // Only the Control values this chat shows (#291's audit): network
    // names and the header's labels. Ghost Mode draws its own pill.
    final policy = ref.watch(
      controlProvider(widget.session).select(
        (policy) => (
          names: IMap(
            senderLabels(
              policy,
              chips,
              senderLabel: (room) => _registry.forRoom(room).senderLabel(room),
            ),
          ),
          heardLabel: heard == null || heardOn == null
              ? null
              : policy.label(heard.roomId, heardOn.label),
          routeLabel: policy.label(route.roomId, route.network.label),
        ),
      ),
    );
    final names = policy.names.unlockView;
    final shownRooms = [for (final r in _visibleRoutes) r.roomId];
    return Scaffold(
      // The inline tray already occupies the keyboard's space. Android can
      // still report the old inset for several frames after unfocus().
      resizeToAvoidBottomInset: !(attaching && _inlineAndroidTray),
      appBar: AppBar(
        toolbarHeight: 64,
        flexibleSpace: GhostHeaderTint(
          session: widget.session,
          target: p.id,
          rooms: shownRooms,
        ),
        actions: [
          GhostHeaderPill(
            session: widget.session,
            target: p.id,
            rooms: shownRooms,
          ),
          if (direct) _HeaderCallButton(session: widget.session, person: p),
          PopupMenuButton<_HeaderMenuAction>(
            tooltip: "More options",
            icon: const Icon(Symbols.more_vert_rounded),
            onSelected: (action) {
              switch (action) {
                case _HeaderMenuAction.media:
                  unawaited(
                    c.openPage<void>(SharedMediaPage(p, widget.session)),
                  );
                case _HeaderMenuAction.ghost:
                  widget.tick();
                  final ghost = ref.read(ghostProvider(widget.session));
                  final chatOn = contactGhosted(ghost, p);
                  unawaited(
                    ghost
                        .setChat(
                          p.id,
                          chatOn ? null : ghostForever,
                          rooms: [for (final r in p.routes) r.roomId],
                        )
                        .catchError((Object _) {}),
                  );
                case _HeaderMenuAction.settings:
                  unawaited(
                    c.openPage<void>(
                      RouteSettingsPage(
                        session: widget.session,
                        person: p,
                        selected: route.roomId,
                      ),
                    ),
                  );
              }
            },
            itemBuilder: (menuCtx) {
              final cs = Theme.of(menuCtx).colorScheme;
              final ghost = ref.read(ghostProvider(widget.session));
              final chatOn = contactGhosted(ghost, p);
              final globalOn = ghost.isGlobalActive;
              final active = chatOn || globalOn;
              return [
                RoundedMenuItem.icon(
                  Symbols.photo_library_rounded,
                  "Shared media",
                  value: _HeaderMenuAction.media,
                  first: true,
                ),
                RoundedMenuItem(
                  value: _HeaderMenuAction.ghost,
                  child: Row(
                    spacing: 8,
                    children: [
                      Icon(
                        Symbols.visibility_off_rounded,
                        size: 20,
                        fill: active ? 1 : 0,
                        color: active ? cs.primary : null,
                      ),
                      const Expanded(child: Text("Ghost Mode")),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: active
                              ? cs.secondaryContainer
                              : cs.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Text(
                          chatOn
                              ? "On"
                              : globalOn
                              ? "Global"
                              : "Off",
                          style: type(
                            11.5,
                            FontWeight.w600,
                            active
                                ? cs.onSecondaryContainer
                                : cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                RoundedMenuItem.icon(
                  Symbols.tune_rounded,
                  "Chat settings",
                  value: _HeaderMenuAction.settings,
                  last: true,
                ),
              ];
            },
          ),
          const SizedBox(width: 4),
        ],
        titleSpacing: 0,
        title: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => unawaited(openContactProfile(c, widget.session, p)),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
            child: Row(
              children: [
                Hero(
                  tag: p.id,
                  // Drop overlapping badges on the header avatar when the
                  // multi-network switcher chip bar is shown below.
                  child: Avatar(
                    p,
                    size: 44,
                    active: route.roomId,
                    // Rooms often lack an avatar while the partner has one.
                    photoSource: direct ? heard?.senderAvatar : null,
                    badges:
                        p.routes.length == 1 &&
                        !(direct &&
                            !_chat(route.roomId).showBadge(route.network)),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        !_chat(route.roomId).members
                            ? p.name
                            : ref.watch(
                                    roomNameProvider(
                                      widget.session,
                                      route.roomId,
                                    ),
                                  ) ??
                                  p.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: type(20),
                      ),
                      _HeaderStatus(
                        session: widget.session,
                        person: p,
                        chips: chips,
                        shownRoom: _shownRoom,
                        names: names,
                        offline: offline,
                        direct: direct,
                        inGroup: rooms.inGroup,
                        membersRoom: _chat(route.roomId).members
                            ? route.roomId
                            : null,
                        heard: heard,
                        heardLabel: policy.heardLabel,
                        routeLabel: policy.routeLabel,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        child: Column(
          key: _body,
          children: [
            if (widget.matches.isNotEmpty)
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    tooltip: "Older match",
                    onPressed: _match + 1 < widget.matches.length
                        ? () => _jumpToMatch(_match + 1)
                        : null,
                    icon: const Icon(Symbols.keyboard_arrow_up_rounded),
                  ),
                  Text("${_match + 1} of ${widget.matches.length}"),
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
                builder: (c, ref, _) => _NetworkChips(
                  names: names,
                  routes: chips,
                  typing: _watchTyping(
                    ref,
                    widget.session,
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
                  onPick: pickRoute,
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
                                                  final typers = _watchTyping(
                                                    ref,
                                                    widget.session,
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
                                                                child: _TypingBubble(
                                                                  face: group
                                                                      ? _TypingFaces(
                                                                          session:
                                                                              widget.session,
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
                              child: _JumpPill(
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
                            session: widget.session,
                            personId: widget.person.id,
                            onTap: jumpDown,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (_chat(route.roomId).readOnly)
              const ListTile(
                leading: Icon(Symbols.lock_rounded),
                title: Text("Read-only history"),
              )
            else ...[
              if (error != null || command is MutationError)
                // Composer errors take stock3's red failed treatment: the
                // error icon and colour. A blocked location opens the app's
                // settings on Android.
                GestureDetector(
                  onTap:
                      error == LocationUnavailable.blocked &&
                          !kIsWeb &&
                          defaultTargetPlatform == TargetPlatform.android
                      ? () => unawaited(Geolocator.openAppSettings())
                      : null,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      spacing: 6,
                      children: [
                        Icon(
                          Symbols.error_rounded,
                          size: 16,
                          color: Theme.of(context).colorScheme.error,
                        ),
                        Flexible(
                          child: Text(
                            error ?? "Send not confirmed. Check the conversation before trying again.",
                            style: type(
                              13,
                              FontWeight.w500,
                              Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              if (uploading) ...[
                LinearProgressIndicator(value: _processed / _total),
                Text("Queueing attachment ${_processed + 1} of $_total"),
              ] else if (_retry && _hasMedia)
                TextButton(
                  onPressed: sendDraft,
                  child: const Text("Retry failed attachments"),
                ),
              if (recording || voice != null)
                Row(
                  children: [
                    if (voice case final v?)
                      Expanded(
                        child: AudioPlayerTile(
                          key: ObjectKey(v),
                          load: v.file.readAsBytes,
                          mime: v.file.mimeType ?? "audio/mp4",
                          durationMs: v.durationMs,
                        ),
                      )
                    else
                      const Expanded(child: Center(child: Text("Recording…"))),
                    IconButton(
                      tooltip: "Discard draft",
                      onPressed: capturing || uploading
                          ? null
                          : () => _record(discard: true),
                      icon: const Icon(Symbols.close_rounded),
                    ),
                  ],
                ),
              ValueListenableBuilder(
                valueListenable: _inputState,
                builder: (c, state, _) {
                  final prefix = state.$2;
                  if (prefix == null) return const SizedBox.shrink();
                  final matches = shortcodeMatches(prefix.toLowerCase())
                      .take(5);
                  if (matches.isEmpty) return const SizedBox.shrink();
                  return SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final alias in matches)
                          TextButton(
                            onPressed: () => completeEmoji(prefix, alias.value),
                            child: Text("${alias.value} :${alias.key}:"),
                          ),
                      ],
                    ),
                  );
                },
              ),
              // The @ picker (M3 menu, no mock): above the composer at the
              // field's start, a row per person with their face, name and
              // handle; arrows move the highlight, Enter or Tab picks, Esc
              // closes it.
              ValueListenableBuilder(
                valueListenable: _mentionQuery,
                builder: (c, query, _) {
                  if (query == null || !_chat(route.roomId).members) {
                    return const SizedBox.shrink();
                  }
                  return Consumer(
                    builder: (c, ref, _) {
                      final matches = mentionMatches(
                        ref
                                .watch(
                                  roomMembersProvider(
                                    widget.session,
                                    route.roomId,
                                  ),
                                )
                                .value
                                ?.unlockView ??
                            const [],
                        query,
                        ref.watch(profilesProvider(widget.session)),
                      );
                      if (matches.isEmpty) return const SizedBox.shrink();
                      return Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Padding(
                          padding: const EdgeInsetsDirectional.fromSTEB(
                            60,
                            0,
                            12,
                            6,
                          ),
                          child: ValueListenableBuilder(
                            valueListenable: _mentionPick,
                            builder: (c, pick, _) => _MentionMenu(
                              session: widget.session,
                              people: matches,
                              highlight: pick.clamp(0, matches.length - 1),
                              onPick: (p) => completeMention(query, p),
                            ),
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
              // Keep the sender visible when the selected chip scrolls off
              // screen. The picker grows from this label (hold3).
              if (p.routes.length > 1)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    // Each room's newest message, watched here: the label
                    // rebuilds when one changes, not with every snapshot.
                    child: Consumer(
                      builder: (_, ref, _) => _SendLabel(
                        names: names,
                        routes: chips,
                        current: route,
                        last: ref
                            .watch(
                              mergedConversationProvider(
                                widget.session,
                                p.id,
                              ).select(
                                (s) => IMap({
                                  for (final e
                                      in s.value ?? const IListConst<Event>([]))
                                    if (e.delivery != Delivery.system)
                                      e.roomId: e.time,
                                }),
                              ),
                            )
                            .unlockView,
                        onPick: pickRoute,
                      ),
                    ),
                  ),
                ),
              // One 48 dp surfaceContainer field holding every control:
              // add_circle first, then after the text the emoji button
              // (camera on phones) and a primaryContainer circle (mic when
              // empty, otherwise send). It spans the timeline column, like
              // the message list above it (Eli 12-05).
              SizedBox(
                key: _bar,
                width: double.infinity,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(12, 0, 12, composerGap),
                  child: composerSurface(
                    c,
                    // With a hardware keyboard, Enter sends and Shift+Enter
                    // adds a line.
                    child: CallbackShortcuts(
                      bindings: {
                        if (kIsWeb ||
                            defaultTargetPlatform == TargetPlatform.linux ||
                            defaultTargetPlatform == TargetPlatform.macOS ||
                            defaultTargetPlatform == TargetPlatform.windows)
                          const SingleActivator(LogicalKeyboardKey.enter): () {
                            if (_mentionQuery.value case final q?) {
                              final rows = _mentionRows;
                              if (rows.isNotEmpty) {
                                completeMention(
                                  q,
                                  rows[_mentionPick.value.clamp(
                                    0,
                                    rows.length - 1,
                                  )],
                                );
                                return;
                              }
                            }
                            final prefix = shortcode(draft.value);
                            if (prefix != null) {
                              final alias = shortcodeMatches(
                                prefix.toLowerCase(),
                              ).firstOrNull;
                              if (alias != null) {
                                completeEmoji(prefix, alias.value);
                                return;
                              }
                            }
                            unawaited(
                              picks.isNotEmpty || voice != null
                                  ? sendDraft()
                                  : send(),
                            );
                          },
                        const SingleActivator(LogicalKeyboardKey.escape): () {
                          // Esc closes the topmost thing first: a popover
                          // or panel, then an edit, then the reply. The
                          // draft and focus stay (Eli 12-05).
                          if (_mentionRows.isNotEmpty) {
                            _mentionQuery.value = null;
                          } else if (emojiMenu.isOpen) {
                            emojiMenu.close();
                          } else if (panel || attaching) {
                            setState(() {
                              panel = false;
                              attaching = false;
                            });
                          } else if (editing != null) {
                            cancelEdit();
                          } else if (replyTo != null) {
                            setState(() => replyTo = null);
                          }
                        },
                      },
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (picks.isNotEmpty)
                            StagedPicks(
                              picks: picks,
                              onRemove: togglePick,
                              onReview: uploading ? null : _review,
                            ),
                          if (editing ?? replyTo case final r?)
                            Builder(
                              builder: (c) {
                                final preview = eventPreview(r, previewOf);
                                final thumb =
                                    r.media != null &&
                                    QuoteThumb.shows(r.media!);
                                return Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    8,
                                    4,
                                    0,
                                  ),
                                  child: Row(
                                    spacing: 6,
                                    children: [
                                      Icon(
                                        editing != null
                                            ? Symbols.edit_rounded
                                            : Symbols.reply_rounded,
                                        size: 16,
                                        color: c.muted,
                                      ),
                                      // A1: who wrote the message, in their
                                      // hue, never the chat's name; without
                                      // a sender, only the preview (Eli 12-05).
                                      if (editing != null
                                              ? "Editing"
                                              : replyBarSenderName(
                                                  r,
                                                  groupRoom: group,
                                                  peerName: p.name,
                                                )
                                          case final who?)
                                        Text(
                                          who,
                                          style: type(
                                            13,
                                            FontWeight.w600,
                                            editing == null &&
                                                    r.delivery ==
                                                        Delivery.received
                                                ? nameHue(r.sender ?? who)
                                                : Theme.of(c)
                                                      .colorScheme
                                                      .primary,
                                          ),
                                        ),
                                      if (thumb)
                                        QuoteThumb(
                                          session: widget.session,
                                          media: r.media!,
                                          size: 28,
                                          fallback: Container(
                                            width: 28,
                                            height: 28,
                                            decoration: BoxDecoration(
                                              color: Theme.of(c)
                                                  .colorScheme
                                                  .surfaceContainerHighest,
                                              borderRadius:
                                                  BorderRadius.circular(6),
                                            ),
                                            child: Icon(
                                              QuoteThumb.icon(r.media!),
                                              size: 16,
                                              color: c.muted,
                                            ),
                                          ),
                                        )
                                      else if (preview.icon case final icon?)
                                        Icon(icon, size: 16, color: c.muted),
                                      Expanded(
                                        child: Text(
                                          preview.text,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: type(
                                            13,
                                            FontWeight.w400,
                                            c.muted,
                                          ),
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: editing != null
                                            ? "Cancel edit"
                                            : "Cancel reply",
                                        visualDensity: VisualDensity.compact,
                                        iconSize: 18,
                                        onPressed: editing != null
                                            ? cancelEdit
                                            : () => setState(
                                                () => replyTo = null,
                                              ),
                                        icon: const Icon(Symbols.close_rounded),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                          Focus(
                            canRequestFocus: false,
                            skipTraversal: true,
                            onKeyEvent: _mentionKeys,
                            child: composerField(
                              c,
                              hint: picks.isNotEmpty
                                  ? "Add a caption"
                                  : "Message",
                              controller: draft,
                              readOnly: uploading || recording || capturing,
                              onChanged: _userChangedText,
                              focusNode: field,
                              onTap: () => setState(() {
                                panel = false;
                                attaching = false;
                              }),
                              // Enter presses the focused button here,
                              // where the composer's own Enter sends.
                              leading: Shortcuts(
                                shortcuts: const {
                                  SingleActivator(LogicalKeyboardKey.enter):
                                      ActivateIntent(),
                                },
                                child: MenuAnchor(
                                  controller: attachMenu,
                                  onClose: () {
                                    if (attaching) {
                                      setState(() => attaching = false);
                                    }
                                  },
                                  // Above the composer, which grows by the
                                  // staged row.
                                  alignmentOffset: Offset(
                                    0,
                                    -panelHeight -
                                        56 -
                                        (picks.isEmpty ? 0 : stagedHeight),
                                  ),
                                  reservedPadding: const EdgeInsets.all(12),
                                  clipBehavior: Clip.antiAlias,
                                  style: const MenuStyle(
                                    shape: WidgetStatePropertyAll(
                                      RoundedRectangleBorder(
                                        borderRadius: BorderRadius.all(
                                          Radius.circular(16),
                                        ),
                                      ),
                                    ),
                                    padding: WidgetStatePropertyAll(
                                      EdgeInsets.zero,
                                    ),
                                  ),
                                  menuChildren: [
                                    if (widePicker)
                                      SizedBox(width: 384, child: attachPanel),
                                  ],
                                  // A 48 dp target with the mocks' plain outlined
                                  // add_circle (stock2, threads4).
                                  child: SizedBox(
                                    height: 48,
                                    child: IconButton(
                                      style: IconButton.styleFrom(
                                        fixedSize: const Size.square(48),
                                      ),
                                      tooltip: attaching && !widePicker
                                          ? "Keyboard"
                                          : "Attachments",
                                      color: attaching
                                          ? Theme.of(c).colorScheme.primary
                                          : Theme.of(c)
                                                .colorScheme
                                                .onSurfaceVariant,
                                      onPressed: busy ? null : attach,
                                      icon: Badge.count(
                                        count: picks.length,
                                        isLabelVisible: picks.isNotEmpty,
                                        child: Icon(
                                          attaching && !widePicker
                                              ? Symbols.keyboard_rounded
                                              : Symbols.add_circle_rounded,
                                          size: 24,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              actions: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (c.canHover)
                                    MenuAnchor(
                                      controller: emojiMenu,
                                      alignmentOffset: Offset(
                                        -emojiPopoverSize.width,
                                        -emojiPopoverSize.height - 8,
                                      ),
                                      reservedPadding: const EdgeInsets.all(12),
                                      clipBehavior: Clip.antiAlias,
                                      style: const MenuStyle(
                                        alignment: AlignmentDirectional.topEnd,
                                        shape: WidgetStatePropertyAll(
                                          RoundedRectangleBorder(
                                            borderRadius: BorderRadius.all(
                                              Radius.circular(16),
                                            ),
                                          ),
                                        ),
                                        padding: WidgetStatePropertyAll(
                                          EdgeInsets.zero,
                                        ),
                                      ),
                                      menuChildren: [
                                        // Esc closes the picker first; see
                                        // openEmoji.
                                        CallbackShortcuts(
                                          bindings: {
                                            const SingleActivator(
                                              LogicalKeyboardKey.escape,
                                            ): emoji,
                                          },
                                          child: Focus(
                                            focusNode: _emojiFocus,
                                            child: SizedBox(
                                              width: emojiPopoverSize.width,
                                              child: EmojiPanel(
                                                popover: true,
                                                onPick: (e) =>
                                                    unawaited(pickEmoji(e)),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                      child: IconButton(
                                        key: _emojiButton,
                                        tooltip: panel && !widePicker
                                            ? "Keyboard"
                                            : "Emoji",
                                        color: c.muted,
                                        onPressed: sending ? null : emoji,
                                        icon: Icon(
                                          panel && !widePicker
                                              ? Symbols.keyboard_rounded
                                              : Symbols.mood_rounded,
                                          size: 22,
                                        ),
                                      ),
                                    )
                                  else
                                    IconButton(
                                      tooltip: "Camera",
                                      color: c.muted,
                                      // An edit takes no attachments.
                                      onPressed: busy || editing != null
                                          ? null
                                          : () {
                                              widget.tick();
                                              unawaited(attachAction("Camera"));
                                            },
                                      icon: const Icon(
                                        Symbols.photo_camera_rounded,
                                        size: 22,
                                      ),
                                    ),
                                  ValueListenableBuilder(
                                    valueListenable: _inputState,
                                    builder: (c, state, _) {
                                      final typed = state.$1;
                                      final (tip, icon, action) = recording
                                          ? (
                                              "Stop recording",
                                              Symbols.stop_rounded,
                                              capturing ? null : _record,
                                            )
                                          : typed ||
                                                picks.isNotEmpty ||
                                                voice != null
                                          ? (
                                              "Send message",
                                              Symbols.arrow_upward_rounded,
                                              sending
                                                  ? null
                                                  : picks.isNotEmpty ||
                                                        voice != null
                                                  ? sendDraft
                                                  : typed
                                                  ? send
                                                  : null,
                                            )
                                          : (
                                              "Record voice",
                                              Symbols.mic_rounded,
                                              capturing || sending
                                                  ? null
                                                  : _record,
                                            );
                                      return composerButton(
                                        c,
                                        tip: tip,
                                        icon: icon,
                                        action: action,
                                      );
                                    },
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              ListenableBuilder(
                listenable: draft,
                builder: (c, _) {
                  final n = _stripped.fold(0, (a, s) => a + s.count);
                  if (n == 0) return const SizedBox.shrink();
                  final cs = Theme.of(c).colorScheme;
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(28, 0, 16, 4),
                    child: Row(
                      spacing: 6,
                      children: [
                        Icon(
                          Symbols.verified_user_rounded,
                          size: 16,
                          fill: 1,
                          color: cs.primary,
                        ),
                        Text(
                          "$n tracker${n == 1 ? "" : "s"} removed",
                          style: type(12, FontWeight.w500, c.muted),
                        ),
                        TextButton(
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: _undoStrip,
                          child: const Text("Undo"),
                        ),
                      ],
                    ),
                  );
                },
              ),
              if (panel && !widePicker)
                CallbackShortcuts(
                  bindings: {
                    const SingleActivator(LogicalKeyboardKey.escape): emoji,
                  },
                  child: Focus(
                    focusNode: _emojiFocus,
                    child: EmojiPanel(onPick: (e) => unawaited(pickEmoji(e))),
                  ),
                ),
              if (attaching && !widePicker)
                attachPanel
              else if (!widePicker &&
                  !panel &&
                  _keyboardHandoff?.isActive == true)
                SizedBox(
                  height: math.max(
                    0,
                    panelHeight - MediaQuery.viewInsetsOf(c).bottom,
                  ),
                ),
            ],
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
              mark: customMark(controls?.mark(e.roomId) ?? "", r.network, 16),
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
  Widget _row(BuildContext c, TimelineRow r, {HistoryStart? start}) {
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
    // Sent, delivered or read, shown with the time (#400).
    final status = sentStatus(e, r.read);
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
              if (face && firstInRun) _SenderName(e),
              // Its time waits past the edge for a sideways swipe (#400).
              _withFace(
                time: clock(e.time),
                status: status,
                own: own,
                session: widget.session,
                face: face,
                shown: !joinsNext,
                e: e,
                child: SwipeToReply(
                  own: own,
                  onReply: () => startReply(aim?.photo ?? e),
                  child: Builder(
                    builder: (bubble) => _HoverActions(
                      own: own,
                      time: status == null
                          ? clock(e.time)
                          : "${clock(e.time)} · $status",
                      onReact: r.reactions == false
                          ? null
                          : (at) => openEmoji(aim?.photo ?? e, at: at),
                      onReply: () => startReply(aim?.photo ?? e),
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
                                    session: widget.session,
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
                    child: _ReactionPills(
                      session: widget.session,
                      roomId: m.roomId,
                      personId: widget.person.id,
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
                    onSeenBy: () => unawaited(
                      showSeenBy(
                        c,
                        readers: [for (final x in r.readers) x.receipt.userId],
                        readAt: (id) => switch (names[id]?.receipt.ts) {
                          null => null,
                          final ts =>
                            "Read ${clock(DateTime.fromMillisecondsSinceEpoch(ts.toInt()))}",
                        },
                        session: widget.session,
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
      session: widget.session,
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
    final me = widget.session.userId();
    final mine = q.sender == me || (q.sender == null && original?.sender == me);
    final name = replyQuoteSenderName(
      q,
      me: me,
      groupRoom: r.groupRoom,
      original: original,
      peerName: widget.person.name,
    );
    final pill = Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: _bubbleMax(c)),
        child: ReplyQuoteView(
          quote: q,
          name: mine ? null : name,
          hue: nameHue(q.sender ?? original?.sender ?? name ?? ""),
          session: widget.session,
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
              child: _SenderFace(
                key: face,
                session: widget.session,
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
    return Column(
      crossAxisAlignment: own && _isTile(e)
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (media != null && _isSticker(e) && _isTile(e))
          MediaView(
            session: widget.session,
            media: media,
            sticker: true,
            label: e.body,
          )
        else if (media != null && _isTile(e)) ...[
          MediaView(
            session: widget.session,
            media: media,
            radius: 20,
            onOpen: _viewable(media) ? () => unawaited(openLightbox(e)) : null,
          ),
          // The caption is its own ordinary bubble under the tile.
          if (media.caption case final cap? when cap.trim().isNotEmpty) ...[
            const SizedBox(height: 2),
            TileSizeBuilder(
              session: widget.session,
              media: media,
              builder: (c, tile, child) => Container(
                constraints: BoxConstraints(
                  maxWidth: math.max(220, tile.width),
                ),
                padding: bubblePadding,
                decoration: BoxDecoration(
                  color: own ? _sent(c) : _received(c),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: child,
              ),
              child: selectable(Text(cap, style: bodyStyle)),
            ),
          ],
        ] else if (media != null) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: MediaView(
              session: widget.session,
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
            selectable(Text(cap, style: bodyStyle)),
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
                  session: widget.session,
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
      widget.session,
      roomScope(e.roomId),
    ).favorite;
    if (emoji.isEmpty) return;
    final mine = {
      ...e.myReactions.keys,
      ...e.tapbacks.keys,
      for (final entry in e.reactions.entries)
        if (entry.value.contains(widget.session.userId())) entry.key,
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
      timelineListProvider(widget.session, widget.person.id),
    );
    return showReactionPeople(
      c,
      reactions: e.reactions,
      labelOf: (k) => tapbacks[k] ?? k,
      initialKey: key,
      session: widget.session,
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
    widget.tick();
    try {
      await _chat(e.roomId).react(e, key);
    } on Object {
      _favoritesPending.remove((e.roomId, e.id, key));
      if (mounted) setState(() => error = "Reaction not confirmed.");
    }
  }

  Future<void> retryTapback(Event e, String key) async {
    if (!_chat(e.roomId).canRetry) return;
    widget.tick();
    try {
      await _chat(e.roomId).retry(e, reaction: key);
    } on Object {
      if (mounted) setState(() => error = "Retry failed.");
    }
  }

  Future<void> retry(Event e) async {
    if (!_chat(e.roomId).canRetry) return;
    widget.tick();
    try {
      await _chat(e.roomId).retry(e);
    } on Object {
      if (mounted) setState(() => error = "Retry failed.");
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
              .read(timelineViewProvider(widget.session, widget.person.id))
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
      final policy = ref.read(controlProvider(widget.session));
      final ghost = ref.read(ghostProvider(widget.session));
      final incoming = <String, String>{};
      final newest = <String, String>{};
      final routes = widget.person.routes;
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
      await markRoomRead(ref, widget.session, room);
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

  /// Sends the picked photos (the caption rides on the first), or the file
  /// or voice draft, through the core's send queue. Bytes come from the
  /// XFile so this works with the web's blob URLs too.
  Future<void> sendDraft() async {
    if (_chat(route.roomId).readOnly) return;
    if (!_hasMedia || uploading || capturing || recording) return;
    final target = route;
    final audio = voice;
    final adapter = _chat(target.roomId);
    final issue = adapter.mediaIssue(target.roomId, replyTo);
    if (issue != null) {
      setState(() => error = issue);
      return;
    }
    final native = adapter.nativeVoice(target.network);
    if (audio != null && !native) {
      final ok = await context.confirm(
        title: "Send as audio?",
        action: "Send audio",
        network: target.network,
        note: "This bridge may not support native voice notes. Send a playable audio file instead?",
        destructive: false,
      );
      if (!ok || !mounted || target != route || voice != audio || uploading) {
        return;
      }
    }
    widget.tick();
    _typing.stop();
    final batch = _items;
    final remaining = [...batch];
    saveDraft();
    setState(() {
      uploading = true;
      attaching = false;
      error = null;
      _total = batch.length;
      _processed = 0;
      _retry = false;
    });
    for (final item in batch) {
      final x = item.file;
      final caption = item.caption.trim();
      var reading = true;
      try {
        final bytes = await x.readAsBytes();
        final name = x.name.isNotEmpty ? x.name : x.path.split("/").last;
        final ext = name.split(".").last.toLowerCase();
        final mime =
            x.mimeType ??
            switch (ext) {
              "jpg" || "jpeg" => "image/jpeg",
              "png" => "image/png",
              "gif" => "image/gif",
              "webp" => "image/webp",
              "heic" => "image/heic",
              "m4a" => "audio/mp4",
              "mp4" || "m4v" => "video/mp4",
              "mov" => "video/quicktime",
              "webm" => "video/webm",
              "pdf" => "application/pdf",
              _ => "application/octet-stream",
            };
        int? w;
        int? h;
        int? ms;
        if (mime.startsWith("video/")) {
          // The player reads the length and frame size from the file's
          // metadata (the browser's video element on web).
          (w, h, ms) = await videoInfo(bytes, mime, name);
        } else if (mime.startsWith("image/")) {
          try {
            final img = await decodeImageFromList(bytes);
            (w, h) = (img.width, img.height);
            img.dispose();
          } on Object {
            // Size is optional metadata.
          }
        }
        reading = false;
        final problem = await adapter.media(target.roomId, (
          bytes: bytes,
          name: name,
          mime: mime,
          caption: caption,
          width: w,
          height: h,
          durationMs: native && audio != null ? audio.durationMs : ms,
          voice: native && audio != null,
        ));
        if (problem != null) {
          if (mounted) error = problem;
          break;
        }
        remaining.remove(item);
        if (_persistMedia) {
          try {
            await StagedDrafts.save(_draftUser, target.roomId, remaining, null);
          } on Object {
            if (mounted) error = "Could not update saved attachments.";
          }
        }
      } on Object catch (e, stack) {
        if (reading) adapter.reportReadError(x.name, x.mimeType, e, stack);
      }
      if (mounted && _processed + 1 < _total) setState(() => _processed++);
    }
    if (!mounted) return;
    setState(() {
      uploading = false;
      _retry = remaining.isNotEmpty && error == null;
      if (_retry) error = "Attachment not sent.";
      if (audio == null || remaining.isEmpty) {
        voice = null;
        _replacePicks(remaining);
      }
      _storedMedia = remaining.isNotEmpty;
    });
    saveDraft();
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<Endpoint>("route", route))
      ..add(DiagnosticsProperty<EventAnnotations?>("annotations", annotations))
      ..add(DiagnosticsProperty<TextEditingController>("draft", draft))
      ..add(DiagnosticsProperty<MenuController>("emojiMenu", emojiMenu))
      ..add(DiagnosticsProperty<MenuController>("attachMenu", attachMenu))
      ..add(DiagnosticsProperty<ScrollController>("scroll", scroll))
      ..add(StringProperty("error", error))
      ..add(DiagnosticsProperty<VoiceRecorder>("recorder", recorder))
      ..add(DiagnosticsProperty<bool>("recording", recording))
      ..add(DiagnosticsProperty<bool>("capturing", capturing))
      ..add(IterableProperty<XFile>("picks", picks))
      ..add(IterableProperty<XFile>("library", library))
      ..add(DiagnosticsProperty<bool>("attaching", attaching))
      ..add(DiagnosticsProperty<VoiceDraft?>("voice", voice))
      ..add(DiagnosticsProperty<bool>("panel", panel))
      ..add(DiagnosticsProperty<Event?>("reactTo", reactTo))
      ..add(DiagnosticsProperty<FocusNode>("field", field))
      ..add(IntProperty("unreadAtOpen", unreadAtOpen))
      ..add(
        FlagProperty("unreadBelow", value: unreadBelow, ifTrue: "unread below"),
      )
      ..add(DiagnosticsProperty<GlobalKey>("firstUnread", firstUnread))
      ..add(FlagProperty("offline", value: offline, ifTrue: "offline"))
      ..add(StringProperty("seen", seen))
      ..add(DiagnosticsProperty<bool>("uploading", uploading))
      ..add(DiagnosticsProperty<Event?>("replyTo", replyTo))
      ..add(DiagnosticsProperty<Event?>("editing", editing))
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

/// Combined timeline: where one network's stretch starts, its logo, name and
/// a hairline (Parker 23:58, bookend A).
class _JumpPill extends StatelessWidget {
  const new(this.label, {required this.onTap, this.down = false});
  final String label;
  final VoidCallback onTap;

  /// The unread is below the view, not up in history.
  final bool down;

  @override
  Widget build(BuildContext c) {
    final s = Theme.of(c).colorScheme;
    return Material(
      color: s.surfaceContainerHigh,
      shape: const StadiumBorder(),
      elevation: 1,
      shadowColor: Colors.black,
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 16, 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              Icon(
                down
                    ? Symbols.arrow_downward_rounded
                    : Symbols.arrow_upward_rounded,
                size: 18,
                color: s.onSurface,
              ),
              Text(label, style: type(13, FontWeight.w500, s.onSurface)),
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
      ..add(StringProperty("label", label))
      ..add(ObjectFlagProperty<VoidCallback>.has("onTap", onTap))
      ..add(FlagProperty("down", value: down, ifTrue: "down"));
  }
}

/// D4 network chip row: shown only with more than one network, in the bottom
/// bar's pill style; the selected chip is where sends go. No "All".
class _NetworkChips extends HookWidget {
  const new({
    required this.names,
    required this.routes,
    required this.current,
    required this.typing,
    required this.unread,
    required this.onPick,
  });
  final Map<String, String> names;
  final List<Endpoint> routes;
  final Endpoint current;
  final List<Endpoint> typing;
  final Set<String> unread;
  final ValueChanged<Endpoint> onPick;

  @override
  Widget build(BuildContext c) {
    final scroll = useScrollController();
    final viewport = useMemoized(GlobalKey.new);
    final keys = useMemoized(
      () => {for (final r in routes) r.roomId: GlobalKey()},
      [routes],
    );
    final peek = useState<(Endpoint, bool)?>(null);
    void measure() {
      if (!c.mounted) return;
      final box = viewport.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) return;
      for (final r in typing) {
        final chip =
            keys[r.roomId]?.currentContext?.findRenderObject() as RenderBox?;
        if (chip == null || !chip.hasSize) continue;
        final x = chip.localToGlobal(Offset.zero, ancestor: box).dx;
        if (x < -1 || x + chip.size.width > box.size.width + 1) {
          peek.value = (r, x < 0);
          return;
        }
      }
      peek.value = null;
    }

    useEffect(() {
      scroll.addListener(measure);
      return () => scroll.removeListener(measure);
    });
    final colors = Theme.of(c).colorScheme;
    final tint = colors.surfaceContainerHigh;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Material(
        color: tint,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: LayoutBuilder(
          builder: (context, constraints) {
            WidgetsBinding.instance.addPostFrameCallback((_) => measure());
            return Stack(
              key: viewport,
              children: [
                SingleChildScrollView(
                  controller: scroll,
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.all(4),
                  child: Row(
                    children: [
                      for (final r in routes)
                        Semantics(
                          key: keys[r.roomId],
                          button: true,
                          selected: current.roomId == r.roomId,
                          label: names[r.roomId] ?? routeName(c, r),
                          value: unread.contains(r.roomId) ? "Unread" : null,
                          excludeSemantics: true,
                          onTap: () => onPick(r),
                          child: Material(
                            color: current.roomId == r.roomId
                                ? colors.secondaryContainer
                                : tint,
                            shape: const StadiumBorder(),
                            child: InkWell(
                              customBorder: const StadiumBorder(),
                              onTap: () => onPick(r),
                              child: Container(
                                constraints: const BoxConstraints(
                                  minHeight: 40,
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                child: Row(
                                  children: [
                                    routeMark(c, r, 20),
                                    const SizedBox(width: 6),
                                    ConstrainedBox(
                                      constraints: BoxConstraints(
                                        maxWidth: constraints.maxWidth * .55,
                                      ),
                                      child: Text(
                                        names[r.roomId] ?? routeName(c, r),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: type(
                                          14,
                                          FontWeight.w600,
                                          current.roomId == r.roomId
                                              ? colors.onSecondaryContainer
                                              : colors.onSurfaceVariant,
                                        ),
                                      ),
                                    ),
                                    if (unread.contains(r.roomId))
                                      const Padding(
                                        padding: EdgeInsetsDirectional.only(
                                          start: 6,
                                        ),
                                        child: Badge(),
                                      ),
                                    if (typing.contains(r)) const Text(" •••"),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (peek.value case (final r, final left)
                    when typing.contains(r))
                  Positioned(
                    top: 0,
                    bottom: 0,
                    left: left ? 0 : null,
                    right: left ? null : 0,
                    child: IgnorePointer(
                      child: Container(
                        width: 52,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: left
                                ? Alignment.centerLeft
                                : Alignment.centerRight,
                            end: left
                                ? Alignment.centerRight
                                : Alignment.centerLeft,
                            colors: [tint, tint, tint.withValues(alpha: 0)],
                          ),
                        ),
                        alignment: Alignment.center,
                        child: Badge(
                          label: const Text("•••"),
                          backgroundColor: colors.surfaceContainerHighest,
                          textColor: colors.onSurface,
                          alignment: Alignment.bottomRight,
                          child: routeMark(c, r, 18),
                        ),
                      ),
                    ),
                  ),
              ],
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
      ..add(DiagnosticsProperty<Map<String, String>>("names", names))
      ..add(IterableProperty<Endpoint>("routes", routes))
      ..add(IterableProperty<String>("unread", unread))
      ..add(IterableProperty<Endpoint>("typing", typing))
      ..add(DiagnosticsProperty<Endpoint>("current", current))
      ..add(ObjectFlagProperty<ValueChanged<Endpoint>>.has("onPick", onPick));
  }
}

/// Inline network choice. Press, hold and slide up picks from a list that grows out of the
/// label (hold3, locked 22:14, "YES THAT"), with the current network under
/// the thumb; releasing off the list cancels. A tap opens the same list and
/// leaves it open to click, which is the Send via sheet on desktop and web;
/// a horizontal swipe steps through the chips.
class _SendLabel extends HookWidget {
  const new({
    required this.names,
    required this.routes,
    required this.current,
    required this.last,
    required this.onPick,
  });
  final Map<String, String> names;
  final List<Endpoint> routes;
  final Endpoint current;

  /// Newest message time per room, for each row's second line.
  final Map<String, DateTime> last;
  final ValueChanged<Endpoint> onPick;

  static const _row = 52.0;
  static const _width = 230.0;

  @override
  Widget build(BuildContext c) {
    final portal = useMemoized(OverlayPortalController.new);
    final link = useMemoized(LayerLink.new);
    final hover = useState<int?>(null);
    final drag = useState<double>(0);
    // Opened by a tap: stays until a row is picked or a tap outside.
    final sticky = useState(false);
    // The picker must not move under a held finger on live delivery.
    final frozen = useRef<List<Endpoint>?>(null);
    void close() {
      frozen.value = null;
      portal.hide();
      hover.value = null;
      sticky.value = false;
    }

    final s = Theme.of(c).colorScheme;
    // Most recent nearest the thumb: the list reads upward from the label.
    final stack = frozen.value ?? routes;
    void select(Endpoint target) {
      final route = routes.where((r) => r.roomId == target.roomId).firstOrNull;
      if (route != null && route.roomId != current.roomId) onPick(route);
    }

    void step(int by) {
      final i = routes.indexWhere((r) => r.roomId == current.roomId);
      if (i < 0) return;
      final next = routes[(i + by).clamp(0, routes.length - 1)];
      if (next != current) onPick(next);
    }

    final label = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        routeMark(c, current, 16),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            names[current.roomId] ?? routeName(c, current),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: type(13, FontWeight.w600, ink(current.network)),
          ),
        ),
        if (routes.length > 1)
          Icon(Symbols.unfold_more_rounded, size: 16, color: c.muted),
      ],
    );
    return CompositedTransformTarget(
      link: link,
      child: OverlayPortal(
        controller: portal,
        overlayChildBuilder: (_) => Stack(
          children: [
            if (sticky.value)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: close,
                ),
              ),
            CompositedTransformFollower(
              link: link,
              targetAnchor: Alignment.bottomLeft,
              followerAnchor: Alignment.bottomLeft,
              offset: const Offset(-12, 4),
              child: Align(
                alignment: Alignment.bottomLeft,
                child: Material(
                  color: s.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(20),
                  elevation: 3,
                  shadowColor: Colors.black,
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: SizedBox(
                      width: _width,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final (i, r) in stack.indexed.toList().reversed)
                            _SendRow(
                              name: names[r.roomId] ?? routeName(c, r),
                              route: r,
                              last: last[r.roomId],
                              current: r.roomId == current.roomId,
                              lit: hover.value == i,
                              onTap: sticky.value
                                  ? () {
                                      close();
                                      select(r);
                                    }
                                  : null,
                              onHover: sticky.value
                                  ? (on) => hover.value = on ? i : null
                                  : null,
                            ),
                          // The label stays visible under the list.
                          SizedBox(
                            height: 28,
                            child: Padding(
                              padding: const EdgeInsets.only(left: 8),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: label,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        child: Tooltip(
          message: "Send via ${names[current.roomId] ?? routeName(c, current)}",
          child: MouseRegion(
            cursor: routes.length < 2
                ? MouseCursor.defer
                : SystemMouseCursors.click,
            // A finger slides or holds to switch; a mouse clicks for the
            // list, so a stray drag never changes where a message goes.
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              supportedDevices: const {
                PointerDeviceKind.touch,
                PointerDeviceKind.stylus,
                PointerDeviceKind.invertedStylus,
              },
              onHorizontalDragStart: (_) => drag.value = 0,
              onHorizontalDragUpdate: (d) => drag.value += d.delta.dx,
              onHorizontalDragEnd: (_) {
                if (drag.value.abs() > 24) step(drag.value < 0 ? 1 : -1);
              },
              onLongPressStart: (_) {
                if (routes.length < 2) return;
                frozen.value = stack;
                sticky.value = false;
                hover.value = null;
                portal.show();
                unawaited(HapticFeedback.selectionClick());
              },
              onLongPressMoveUpdate: (d) {
                if (!portal.isShowing) return;
                // The label row sits under the list, so rows start above it.
                final up = -d.localOffsetFromOrigin.dy - 14;
                final i = (up / _row).floor();
                final next =
                    d.localOffsetFromOrigin.dx.abs() > _width ||
                        i < 0 ||
                        i >= stack.length
                    ? null
                    : i;
                if (next != hover.value) {
                  hover.value = next;
                  if (next != null) {
                    unawaited(HapticFeedback.selectionClick());
                  }
                }
              },
              onLongPressCancel: close,
              onLongPressEnd: (_) {
                if (!portal.isShowing) return;
                final chosen = hover.value;
                close();
                if (chosen != null) select(stack[chosen]);
              },
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: routes.length < 2
                    ? null
                    : () {
                        frozen.value = stack;
                        sticky.value = true;
                        hover.value = null;
                        portal.show();
                      },
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 28),
                  child: label,
                ),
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
      ..add(DiagnosticsProperty<Map<String, String>>("names", names))
      ..add(IterableProperty<Endpoint>("routes", routes))
      ..add(DiagnosticsProperty<Endpoint>("current", current))
      ..add(DiagnosticsProperty<Map<String, DateTime>>("last", last))
      ..add(ObjectFlagProperty<ValueChanged<Endpoint>>.has("onPick", onPick));
  }
}

/// One network in the Send via list (hold3): the mark, the network name and
/// when its last message was, lit under the thumb or pointer.
class _SendRow extends StatelessWidget {
  const new({
    required this.name,
    required this.route,
    required this.last,
    required this.current,
    required this.lit,
    required this.onTap,
    required this.onHover,
  });
  final String name;
  final Endpoint route;
  final DateTime? last;
  final bool current;
  final bool lit;
  final VoidCallback? onTap;
  final ValueChanged<bool>? onHover;

  @override
  Widget build(BuildContext c) {
    final s = Theme.of(c).colorScheme;
    return Material(
      color: lit ? s.secondaryContainer : Colors.transparent,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onHover: onHover,
        child: SizedBox(
          height: _SendLabel._row,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              spacing: 12,
              children: [
                routeMark(c, route, 26),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: type(
                          15,
                          lit ? FontWeight.w600 : FontWeight.w500,
                          lit ? s.onSecondaryContainer : s.onSurface,
                        ),
                      ),
                      if (last case final t?)
                        DefaultTextStyle.merge(
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          child: Ago(
                            t,
                            prefix: "Last message ",
                            style: type(12, FontWeight.w400, c.muted),
                          ),
                        ),
                    ],
                  ),
                ),
                if (current)
                  Icon(Symbols.check_rounded, size: 18, color: s.primary),
              ],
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
      ..add(StringProperty("name", name))
      ..add(DiagnosticsProperty<Endpoint>("route", route))
      ..add(DiagnosticsProperty<DateTime?>("last", last))
      ..add(DiagnosticsProperty<bool>("current", current))
      ..add(DiagnosticsProperty<bool>("lit", lit))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onTap", onTap))
      ..add(ObjectFlagProperty<ValueChanged<bool>?>.has("onHover", onHover));
  }
}

/// "Ava is typing…", "Ava and Eli are typing…", "3 people are typing…".
String _typingLine(List<String> names) => switch (names) {
  [final a] => "$a is typing…",
  [final a, final b] => "$a and $b are typing…",
  _ => "${names.length} people are typing…",
};

/// Who is typing in the person's rooms: the chips (in [chips] order) with
/// someone typing, and the typers in the shown room, or in all of them when
/// [shown] is null. Each caller watches typing itself (the header line, the
/// chips, the typing bubble), so a typing notice rebuilds only those.
({List<Endpoint> routes, List<Typer> typers}) _watchTyping(
  WidgetRef ref,
  LoomSession session,
  List<Endpoint> personRoutes,
  List<Endpoint> chips,
  String? shown,
) {
  final profiles = ref.watch(profilesProvider(session));
  final byRoom = {
    for (final r in personRoutes)
      r.roomId: ref.watch(typingProvider(session, r.roomId)).value,
  };
  final routes = chips
      .where((r) => byRoom[r.roomId]?.isNotEmpty ?? false)
      .toList();
  return (
    routes: routes,
    typers: {
      for (final r in routes)
        if (shown == null || shown == r.roomId)
          ...?byRoom[r.roomId]?.map(profiles.typer),
    }.toList(),
  );
}

/// The header's second line: connection trouble, who is typing, a group's
/// members, or where and when the person was last active. Typing and the
/// members are watched here, so they rebuild this line, not the chat.
class _HeaderStatus extends ConsumerWidget {
  const new({
    required this.session,
    required this.person,
    required this.chips,
    required this.shownRoom,
    required this.names,
    required this.offline,
    required this.direct,
    required this.inGroup,
    required this.membersRoom,
    required this.heard,
    required this.heardLabel,
    required this.routeLabel,
  });
  final LoomSession session;
  final Contact person;
  final List<Endpoint> chips;
  final String? shownRoom;
  final Map<String, String> names;
  final bool offline;
  final bool direct;
  final bool inGroup;

  /// The room whose members the line may list, when its network has them.
  final String? membersRoom;

  /// Their latest message here, and the label of the network it came on.
  final Event? heard;
  final String? heardLabel;
  final String routeLabel;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final p = person;
    final typing = _watchTyping(ref, session, p.routes, chips, shownRoom);
    final typers = typing.typers;
    // The mocks' second line (stock2, msgstates2): who is in a group, else
    // where a DM lives, with when they were last active when known.
    final members = [
      if (membersRoom case final room?)
        for (final m
            in ref.watch(shownMembersProvider((session, room))) ??
                const IListConst<Typer>([]))
          if (m.userId != session.userId()) m.name,
    ];
    final style = type(12, FontWeight.w400, c.muted);
    // Connection trouble lives in the header, in the error colour (stock1,
    // 2), once it has lasted ([offline]).
    if (offline) {
      return Row(
        spacing: 4,
        children: [
          Icon(
            Symbols.cloud_off_rounded,
            size: 14,
            color: Theme.of(c).colorScheme.error,
          ),
          Text(
            "Offline · reconnecting",
            style: type(12, FontWeight.w400, Theme.of(c).colorScheme.error),
          ),
        ],
      );
    }
    if (typers.isNotEmpty) {
      return Text(
        direct && p.routes.length > 1 && shownRoom == null
            ? "Typing on ${names[typing.routes.first.roomId]}…"
            : _typingLine([for (final t in typers) t.name]),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style,
      );
    }
    // A two-person room flagged as a group would just repeat the name, so
    // it reads like a DM instead.
    if (inGroup && (members.length > 1 || members.any((m) => m != p.name))) {
      return Text(
        members.join(", "),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style,
      );
    }
    if (heard case final heard? when heardLabel != null) {
      return Ago(heard.time, prefix: "Active on $heardLabel · ", style: style);
    }
    return Text(routeLabel, style: style);
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(DiagnosticsProperty<Contact>("person", person))
      ..add(IterableProperty<Endpoint>("chips", chips))
      ..add(StringProperty("shownRoom", shownRoom))
      ..add(DiagnosticsProperty<Map<String, String>>("names", names))
      ..add(FlagProperty("offline", value: offline, ifTrue: "offline"))
      ..add(FlagProperty("direct", value: direct, ifTrue: "direct"))
      ..add(FlagProperty("inGroup", value: inGroup, ifTrue: "group"))
      ..add(StringProperty("membersRoom", membersRoom))
      ..add(DiagnosticsProperty<Event?>("heard", heard))
      ..add(StringProperty("heardLabel", heardLabel))
      ..add(StringProperty("routeLabel", routeLabel));
  }
}

/// stock2, 7: three dots in a received bubble, where their message lands.
/// The dots pulse in turn; with reduced motion they stay still.
class _TypingBubble extends HookWidget {
  const new({this.face});

  /// The typer's face in groups (stock2, 7); DMs have none.
  final Widget? face;

  @override
  Widget build(BuildContext c) {
    final still = MediaQuery.disableAnimationsOf(c);
    final t = useAnimationController(
      duration: const Duration(milliseconds: 1200),
    );
    useEffect(() {
      if (!still) t.repeat();
      return null;
    }, [still]);
    final v = useAnimation(t);
    final dot = Theme.of(c).colorScheme.onSurfaceVariant;
    return Semantics(
      label: "Typing",
      child: Align(
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: _faceRow(
            face,
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              decoration: BoxDecoration(
                color: _received(c),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 5,
                children: [
                  for (var i = 0; i < 3; i++)
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: dot.withValues(
                          alpha: still
                              ? .7
                              : .35 + .65 * _pulse((v - i / 6) % 1),
                        ),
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
}

/// Who is typing in a group: up to three faces, the first in front and
/// each next one tucked 12 dp behind it, each ringed in the background so
/// they read apart. An initial stands in for a missing photo.
class _TypingFaces extends StatelessWidget {
  const new({required this.session, required this.typers});
  final LoomSession session;
  final List<Typer> typers;

  @override
  Widget build(BuildContext c) {
    final shown = typers.take(3).toList();
    final ring = Theme.of(c).scaffoldBackgroundColor;
    return SizedBox(
      width: 28 + 16.0 * (shown.length - 1),
      height: 28,
      child: Stack(
        children: [
          for (final (i, t) in shown.indexed.toList().reversed)
            Positioned(
              left: 16.0 * i,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: shown.length > 1
                      ? Border.all(color: ring, width: 1.5)
                      : null,
                ),
                child: Tooltip(
                  message: t.name,
                  child: _SenderFace(
                    session: session,
                    name: t.name,
                    avatar: t.avatar,
                  ),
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
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(IterableProperty<Typer>("typers", typers));
  }
}

/// 0 to 1 and back over the first half of the cycle, then rest.
double _pulse(double x) => x < .5 ? 1 - (x * 4 - 1).abs() : 0;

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

/// A received group bubble with its 28 dp face slot; only the last bubble
/// of a run shows the face, the rest keep the slot so the run lines up.
/// Every bubble, with a face or not, gets its [TimeSlot] here.
Widget _withFace({
  required LoomSession session,
  required bool face,
  required bool shown,
  required Event e,
  required String time,
  required bool own,
  required Widget child,
  String? status,
}) => TimeSlot(
  time: time,
  status: status,
  own: own,
  child: face
      ? _faceRow(
          shown
              ? _SenderFace(
                  session: session,
                  name: _senderLabel(e),
                  avatar: e.senderAvatar,
                )
              : const SizedBox(width: 28),
          child,
        )
      : child,
);

/// Resolves reactor avatars lazily only for rows that actually have reactions.
class _ReactionPills extends ConsumerWidget {
  const new({
    required this.session,
    required this.roomId,
    required this.personId,
    required this.loadMembers,
    required this.entries,
    required this.own,
    required this.onInspect,
    required this.onToggle,
  });

  final LoomSession session;
  final String roomId;
  final String personId;
  final bool loadMembers;
  final List<TapbackEntry> entries;
  final bool own;
  final ValueChanged<String> onInspect;
  final ValueChanged<String>? onToggle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final members = loadMembers
        ? ref.watch(shownMembersProvider((session, roomId)))
        : null;
    final byId = <String, ({String name, String? avatar})>{
      if (members != null)
        for (final m in members)
          m.userId: (name: m.name.trim(), avatar: m.avatar),
    };
    final profiles = ref.watch(profilesProvider(session));
    final events = ref.read(timelineListProvider(session, personId));
    for (final row in events) {
      final sender = row.sender;
      if (row.roomId != roomId || sender == null) continue;
      final existing = byId[sender];
      if (existing == null ||
          existing.name.isEmpty ||
          (existing.avatar == null && row.senderAvatar != null)) {
        byId[sender] = (
          name: (existing != null && existing.name.isNotEmpty)
              ? existing.name
              : (row.senderName ?? formatSenderId(sender)),
          avatar: existing?.avatar ?? row.senderAvatar,
        );
      }
    }
    return Tapbacks(
      entries: entries,
      own: own,
      label: (k) => tapbacks[k] ?? k,
      onInspect: onInspect,
      onToggle: onToggle,
      avatar: (id, size) {
        final profile = profiles[id];
        final info =
            byId[id] ??
            (profile == null
                ? null
                : (name: profile.name, avatar: profile.avatar));
        final display = id == session.userId()
            ? (info?.name.isNotEmpty ?? false ? info!.name : "You")
            : (info?.name.isNotEmpty ?? false
                  ? info!.name
                  : formatSenderId(id));
        return _SenderFace(
          session: session,
          name: display,
          avatar: info?.avatar,
          size: size,
        );
      },
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(StringProperty("roomId", roomId))
      ..add(StringProperty("personId", personId))
      ..add(FlagProperty("loadMembers", value: loadMembers, ifTrue: "members"))
      ..add(IterableProperty<TapbackEntry>("entries", entries))
      ..add(FlagProperty("own", value: own, ifTrue: "own"))
      ..add(
        ObjectFlagProperty<ValueChanged<String>>.has("onInspect", onInspect),
      )
      ..add(
        ObjectFlagProperty<ValueChanged<String>?>.has("onToggle", onToggle),
      );
  }
}

Widget _faceRow(Widget? face, Widget child) => face == null
    ? child
    : Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        spacing: 8,
        children: [
          face,
          Flexible(child: child),
        ],
      );

String _senderLabel(Event e) => eventSenderLabel(e);

/// Sender names take one of a few stable hues, as in the mocks (Eli blue,
/// Ava orange), picked from the user ID so a person keeps theirs.
class _SenderName extends StatelessWidget {
  const new(this.e);
  final Event e;

  /// The name alone, for a row that places it.
  static Widget text(Event e) => Text(
    _senderLabel(e),
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: type(12.5, FontWeight.w500, nameHue(e.sender ?? _senderLabel(e))),
  );

  @override
  Widget build(BuildContext c) => Padding(
    padding: const EdgeInsets.fromLTRB(36 + 13, 6, 0, 3),
    child: text(e),
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(StringProperty("sender", e.sender));
  }
}

/// A 28 dp face: their Matrix avatar when they have one, else an initial.
class _SenderFace extends StatelessWidget {
  const new({
    required this.session,
    required this.name,
    this.avatar,
    this.size = 28,
    super.key,
  });
  final LoomSession session;
  final String name;
  final String? avatar;
  final double size;

  @override
  Widget build(BuildContext c) => SizedBox.square(
    dimension: size,
    child: ClipOval(
      child: MatrixPhoto(
        session: session,
        source: avatar,
        size: size,
        fallback: Face(name, size: size),
      ),
    ),
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(StringProperty("name", name))
      ..add(StringProperty("avatar", avatar))
      ..add(DoubleProperty("size", size));
  }
}

/// Photos and videos open in the lightbox; other files do not.
bool _viewable(MediaInfo? m) =>
    (m?.mimetype ?? "").startsWith("image/") ||
    (m?.mimetype ?? "").startsWith("video/");

/// Desktop: hovering a bubble shows React, Reply and More beside it, since
/// a mouse has no long-press. Touch never hovers, so phones are unchanged.
class _HoverActions extends HookWidget {
  const new({
    required this.own,
    required this.time,
    required this.onReact,
    required this.onReply,
    required this.onMore,
    required this.child,
    this.onLeave,
  });
  final bool own;

  /// The mouse left the row.
  final VoidCallback? onLeave;

  /// The message's clock time, shown past the actions: a mouse has no
  /// sideways swipe to bring the times in (#400).
  final String time;

  /// Gets the React button's global rect, for the picker to open beside.
  /// Null where the network takes no reactions (#35).
  final ValueChanged<Rect>? onReact;
  final VoidCallback onReply;

  /// Gets the More button's global rect, for the menu to open beside.
  final ValueChanged<Rect> onMore;
  final Widget child;

  @override
  Widget build(BuildContext c) {
    final hover = useState(false);
    final cs = Theme.of(c).colorScheme;
    // On a phone the bar never shows, and the room it keeps would narrow
    // every bubble (Parker 12-08).
    if (!c.canHover) return child;
    Widget action(IconData icon, String tip, ValueChanged<Rect> onTap) =>
        Builder(
          builder: (b) => IconButton(
            tooltip: tip,
            onPressed: () {
              final box = b.findRenderObject()! as RenderBox;
              onTap(box.localToGlobal(Offset.zero) & box.size);
            },
            iconSize: 18,
            visualDensity: VisualDensity.compact,
            style: IconButton.styleFrom(foregroundColor: cs.onSurfaceVariant),
            icon: Icon(icon),
          ),
        );
    final stamp = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Text(
        time,
        maxLines: 1,
        softWrap: false,
        style: type(12, FontWeight.w500, c.muted).merge(figures),
      ),
    );
    final bar = AnimatedOpacity(
      opacity: hover.value ? 1 : 0,
      duration: c.motion,
      child: IgnorePointer(
        ignoring: !hover.value,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (own) stamp,
            if (onReact case final react?)
              action(Symbols.add_reaction_rounded, "React", react),
            action(Symbols.reply_rounded, "Reply", (_) => onReply()),
            action(Symbols.more_vert_rounded, "More", onMore),
            if (!own) stamp,
          ],
        ),
      ),
    );
    return MouseRegion(
      onEnter: (_) => hover.value = true,
      onExit: (_) {
        hover.value = false;
        onLeave?.call();
      },
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (own) bar,
          Flexible(
            child: MouseRegion(cursor: SystemMouseCursors.click, child: child),
          ),
          if (!own) bar,
        ],
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<bool>("own", own))
      ..add(StringProperty("time", time))
      ..add(ObjectFlagProperty<ValueChanged<Rect>?>.has("onReact", onReact))
      ..add(ObjectFlagProperty<VoidCallback>.has("onReply", onReply))
      ..add(ObjectFlagProperty<ValueChanged<Rect>>.has("onMore", onMore))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onLeave", onLeave));
  }
}

/// A picked mention in the composer: an M3 input chip, face and short name,
/// that the caret steps over and backspace deletes whole.
class _MentionPill extends StatelessWidget {
  const new({required this.session, required this.mention});
  final LoomSession session;
  final Mention mention;

  @override
  Widget build(BuildContext c) {
    final s = Theme.of(c).colorScheme;
    return Container(
      height: 24,
      margin: const EdgeInsets.symmetric(horizontal: 1),
      padding: const EdgeInsetsDirectional.fromSTEB(2, 2, 8, 2),
      decoration: BoxDecoration(
        color: s.secondaryContainer,
        borderRadius: const BorderRadius.all(Radius.circular(12)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          _SenderFace(
            session: session,
            name: mention.label,
            avatar: mention.avatar,
            size: 20,
          ),
          Text(
            mention.label,
            style: type(14, FontWeight.w500, s.onSecondaryContainer),
          ),
        ],
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(DiagnosticsProperty<Mention>("mention", mention));
  }
}

/// The @ picker: an M3 menu surface with a row per person (face, short
/// name, handle) and the highlighted row tinted.
/// The picker for a mention being typed. Contacts show as themselves, but
/// [onPick] gets the room's own profile: its name is what the room is sent.
class _MentionMenu extends ConsumerWidget {
  const new({
    required this.session,
    required this.people,
    required this.highlight,
    required this.onPick,
  });
  final LoomSession session;
  final List<Typer> people;
  final int highlight;
  final ValueChanged<Typer> onPick;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final s = Theme.of(c).colorScheme;
    final profiles = ref.watch(profilesProvider(session));
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 240, maxWidth: 360),
      child: Material(
        color: s.surfaceContainer,
        elevation: 3,
        shadowColor: Colors.black,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(12)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (i, (p, raw)) in [
                for (final t in people) (profiles.typer(t), t),
              ].indexed)
                InkWell(
                  onTap: () => onPick(raw),
                  child: Container(
                    height: 48,
                    color: i == highlight
                        ? s.onSurface.withValues(alpha: .1)
                        : null,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      spacing: 12,
                      children: [
                        _SenderFace(
                          session: session,
                          name: p.name,
                          avatar: p.avatar,
                          size: 28,
                        ),
                        Flexible(
                          child: Text(
                            mentionLabel(p.name, p.userId),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: type(14, FontWeight.w500, s.onSurface),
                          ),
                        ),
                        Flexible(
                          child: Text(
                            p.userId,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: type(12, FontWeight.w400, c.muted),
                          ),
                        ),
                      ],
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
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(IterableProperty<Typer>("people", people))
      ..add(IntProperty("highlight", highlight))
      ..add(ObjectFlagProperty<ValueChanged<Typer>>.has("onPick", onPick));
  }
}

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
@Dependencies([currentRowKey])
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
        screen.widget.session,
        screen.widget.person.id,
        room: room,
      ).select((rows) => rows[key]),
    );
    if (row == null) return const SizedBox.shrink();
    // Slides with every other row when times are swiped into view (#400).
    return TimeShift(child: screen._row(c, row, start: start));
  }
}

enum _HeaderMenuAction { media, ghost, settings }

class _HeaderCallButton extends ConsumerWidget {
  const new({required this.session, required this.person});
  final LoomSession session;
  final Contact person;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final phone = ref.watch(
      addressBookProvider(session).select((book) {
        final id = book.store.root(person.id);
        return book
                .handles(id)
                .where((h) => h.startsWith("tel:"))
                .firstOrNull ??
            person.routes
                .map((r) => r.handle)
                .where((h) => h.startsWith("tel:"))
                .firstOrNull;
      }),
    );
    if (phone == null) return const SizedBox.shrink();
    return IconButton(
      tooltip: "Call",
      icon: const Icon(Symbols.call_rounded),
      onPressed: () => unawaited(launchUrl(Uri.parse(phone))),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(DiagnosticsProperty<Contact>("person", person));
  }
}
